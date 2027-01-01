"""One login of Nova on ci/soak/machine's computer, and what must hold for it."""
import collections
import fcntl
import glob
import json
import os
import pwd
import re
import shutil
import signal
import socket
import stat
import struct
import subprocess
import threading
import time

NAME = "ada"
PASSWORD = "soak"
PERSON = pwd.getpwnam(NAME)
RUNTIME = f"/run/user/{PERSON.pw_uid}"
HERE = os.path.dirname(os.path.abspath(__file__))
WORK = "/var/tmp/soak"
CORES = WORK + "/cores"
SHELL = "/usr/share/nova/shell"

# What this computer lacks, and says so: no fault of Nova's.
LACKS = [
    r"Detected locale",
    r"built against Qt|Failed to register with host portal|pids\.max|Network will not work|libostree HTTP error",
    r"RTKit|gnome-keyring|QWaylandTextInput",
    r"(UPower|upower|[Bb]lue[Zz]|ObjectManager).*(ServiceUnknown|not activatable|not work|DBusError)|Could not start UPower",
    r"rtkit|RTKit|realtime|real-time|ksecretd",
    r"llvmpipe|libEGL|MESA|Vulkan|vulkan",
    r"fprintd|Fprint",
    r"g_variant_get_uint32|Failed to start Multimedia Service Session Manager|nmcli",
    r"org\.freedesktop\.(UDisks2|ModemManager1|GeoClue2|Avahi|fwupd|hostname1|locale1|timedate1)",
]

# Crashes that are others' to mend, by where they are, and what they are. A
# scenario that meets one says KNOWN: that, and what follows from it, is not
# held against Nova.
KNOWN = {
    r"QWaylandWindow::setGeometry.*QWaylandXdgSurface::Toplevel::applyConfigure": "a crash of Qt's, resizing a plain window (Settings, Calendar) as the last screen goes",
    # Once in some 4,000 openings, and why is not known: the journal has what was opened.
    r"Cannot find member data": "Qt lost what a window's objects hold while it made or unmade them",
}
FOLLOWS = r"DropdownPopup\.qml.*of null|another process than before|does not answer with no screen|Deleted existing file|the last pulls cost"

# What Qt says of a panel closed while it was still being built: it gave up, as
# it was asked to. Its line "Cannot create delegate" comes just before, and is a
# fault with any other reason after it. So is a field without its caret, unless the
# line before says that its window was already on its way out.
LET_GO = "Object or context destroyed during incubation"
GOING = "Cannot create a component in an invalid context"


def let_go(before, line, after):
    return (LET_GO in line or GOING in line or line.endswith("Cannot create delegate") and LET_GO in after
            or line.endswith("Could not load cursor delegate") and GOING in before)


# What others start for the login and keep, whatever Nova does.
STAYS = r"systemd|\(sd-pam\)|dbus|pipewire|wireplumber|gnome-keyring|ksecretd|gvfs|dconf|at-spi|xdg-(document|permission)"
# What runs for a while after a login, and ends by itself.
ENDS = r"nova-update-check|fakeroot|faked|pacman -Sy"


class Broken(Exception):
    """The scenario cannot go on."""


def run(*args, timeout=30, **more):
    try:
        return subprocess.run([str(a) for a in args], capture_output=True, text=True, errors="replace", timeout=timeout, **more)
    except subprocess.TimeoutExpired as late:
        return subprocess.CompletedProcess(args, 124, str(late.stdout or ""), f"no end after {timeout} s")


def wait(test, seconds, every=0.05):
    """What <test> answers once that is something, or its last answer."""
    until = time.monotonic() + seconds
    while True:
        answer = test()
        if answer or time.monotonic() > until:
            return answer
        time.sleep(every)


def read(path):
    try:
        with open(path, errors="replace") as file:
            return file.read()
    except OSError:
        return ""


def processes():
    """The person's processes: {pid: command line}."""
    found = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if os.stat(f"/proc/{pid}").st_uid != PERSON.pw_uid:
                continue
            with open(f"/proc/{pid}/cmdline", "rb") as file:
                line = file.read().replace(b"\0", b" ").decode(errors="replace").strip()
            if line:
                found[int(pid)] = line
        except OSError:
            pass
    return found


def pss(pid):
    found = re.search(r"^Pss:\s+(\d+) kB", read(f"/proc/{pid}/smaps_rollup"), re.M)
    return int(found[1]) / 1024 if found else 0


def ticks(pid):
    """The processor time a process has used, in hundredths of a second."""
    fields = read(f"/proc/{pid}/stat").rpartition(")")[2].split()
    return int(fields[11]) + int(fields[12]) if len(fields) > 12 else 0


def gdb(*args):
    return run("gdb", "-batch", "-nx", *args, timeout=90, env={**os.environ, "DEBUGINFOD_URLS": ""}).stdout


def heap(pid, give_back=False):
    """What jemalloc says of the shell: the MB in use, and the MB held. What
    is held and not in use is given back first, if asked."""
    call = "call ((int (*)(const char *, void *, void *, void *, unsigned long)) mallctl)"
    steps = ["set $b = ((char *(*)(unsigned long)) malloc)(64)", "set *(unsigned long *)$b = 1", "set *(unsigned long *)($b + 8) = 8"]
    if give_back:
        steps.append(call + '("arena.4096.purge", 0, 0, 0, 0)')
    steps.append(call + '("epoch", 0, 0, $b, 8)')
    for name in ("allocated", "resident"):
        steps += [f'{call}("stats.{name}", $b + 16, $b + 8, 0, 0)', f'printf "soak {name} %lu\\n", *(unsigned long *)($b + 16)']
    said = gdb("-p", pid, *(word for step in steps for word in ("-ex", step)))
    return {name: int(size) / 2**20 for name, size in re.findall(r"^soak (\w+) (\d+)", said, re.M)}


def frames(said):
    """A stack as gdb tells it, without what nobody reads."""
    return [re.sub(r"0x[0-9a-f]{8,} in | \(\)", "", line)[:150] for line in said.splitlines() if re.match(r"#|Thread|Core was|Program term", line)]


def crash(core):
    """Where a program was as it crashed, as far as its libraries say."""
    # A core has the first 15 letters of a name alone.
    found = [path for folder in ("/usr/bin", "/usr/lib/nova/bin", "/usr/lib/nova", "/usr/lib") for path in glob.glob(f"{folder}/{core.rpartition('.')[0]}*")]
    said = gdb("-ex", "bt 24", found[0] if found else "/usr/bin/quickshell", f"{CORES}/{core}")
    return "\n  ".join([f"crashed: {core}", *(line for line in frames(said) if not line.startswith("Thread"))])


def made_of(pid):
    """The memory by what it is, in MB, for the log of one that grew."""
    parts = collections.Counter()
    for block in re.split(r"^(?=[0-9a-f]+-[0-9a-f]+ )", read(f"/proc/{pid}/smaps"), flags=re.M):
        fields = block.split("\n", 1)[0].split(maxsplit=5)
        if size := re.search(r"^Pss:\s+(\d+) kB", block, re.M):
            name = fields[5] if len(fields) > 5 else "anonymous"
            kind = "programs" if re.match(r"/(usr|opt|lib)", name) else re.sub(r"[-.:/]*\d+.*| \(deleted\)", "", name)
            parts[kind] += int(size[1]) / 1024
    threads = re.search(r"Threads:\s+(\d+)", read(f"/proc/{pid}/status"))
    return ", ".join(f"{kind} {size:.0f}" for kind, size in parts.most_common(6)) + f"; {threads[1] if threads else 0} threads"


def files_open(pid):
    try:
        return len(os.listdir(f"/proc/{pid}/fd"))
    except OSError:
        return 0


class Keyboard:
    """A keyboard of the kernel's own: what is typed comes as from a real one."""

    KEYS = {letter: 16 + n for n, letter in enumerate("qwertyuiop")} | {letter: 30 + n for n, letter in enumerate("asdfghjkl")} \
        | {letter: 44 + n for n, letter in enumerate("zxcvbnm")} | {digit: 2 + n for n, digit in enumerate("1234567890")} \
        | {" ": 57, "Escape": 1, "Return": 28, "Shift": 42}

    def __init__(self):
        self.file = os.open("/dev/uinput", os.O_WRONLY)
        fcntl.ioctl(self.file, 0x40045564, 1)  # UI_SET_EVBIT, EV_KEY
        for key in range(1, 249):
            fcntl.ioctl(self.file, 0x40045565, key)  # UI_SET_KEYBIT
        fcntl.ioctl(self.file, 0x405C5503, struct.pack("4H80sI", 3, 1, 1, 1, b"Soak keyboard", 0))  # UI_DEV_SETUP
        fcntl.ioctl(self.file, 0x5501)  # UI_DEV_CREATE
        name = fcntl.ioctl(self.file, 0x8040552C, bytes(64)).rstrip(b"\0").decode()  # UI_GET_SYSNAME
        # The container's /dev has only what was there as it started.
        event, = glob.glob(f"/sys/devices/virtual/input/{name}/event*")
        node, (major, minor) = "/dev/input/" + os.path.basename(event), map(int, read(event + "/dev").split(":"))
        os.makedirs("/dev/input", exist_ok=True)
        if not os.path.exists(node):
            os.mknod(node, stat.S_IFCHR | 0o660, os.makedev(major, minor))
        run("udevadm", "trigger", "--action=add", "--settle", event)

    def press(self, key):
        for down in (1, 0):
            for event in ((1, self.KEYS[key], down), (0, 0, 0)):
                os.write(self.file, struct.pack("qqHHi", 0, 0, *event))
            time.sleep(0.012)


class Desktop:
    def __init__(self):
        self.environment = {}
        self.signature = ""
        self.keyboard = Keyboard()
        self.stand_ins = []  # services.py's
        self.late = []  # where the shell was as an answer was late

    # ------------------------------------------------------------ the login

    def fresh_home(self):
        shutil.rmtree(PERSON.pw_dir, ignore_errors=True)
        shutil.copytree("/etc/skel", PERSON.pw_dir, symlinks=True)
        # Nova's welcome, which would cover everything, has been seen.
        os.makedirs(PERSON.pw_dir + "/.local/state/nova")
        open(PERSON.pw_dir + "/.local/state/nova/welcomed", "w").close()
        run("chown", "-R", f"{NAME}:{NAME}", PERSON.pw_dir)
        os.chmod(PERSON.pw_dir, 0o700)

    def login(self, home=True, wait_for_shell=True, **environment):
        if home:
            self.fresh_home()
        with open("/run/soak.env", "w") as file:
            file.writelines(f"{name}={value}\n" for name, value in environment.items())
        self.mark = self.journal_end()
        run("faillock", "--user", NAME, "--reset")
        run("systemctl", "reset-failed", "soak-login.service")
        run("systemctl", "start", "soak-login.service")
        if not wait_for_shell:
            return
        if not wait(self.find, 40, 0.1):
            raise Broken("no desktop 40 s after the login")
        if not wait(lambda: self.ipc("shell", "ping") == "ok", 40, 0.1):
            raise Broken("no shell 40 s after the desktop")
        # An account's first theme, where nothing has picked one yet.
        if self.person("nova-theme", "current").returncode or not os.path.exists(PERSON.pw_dir + "/.local/state/nova/current/background"):
            self.person("nova-theme", "set", "catppuccin", timeout=60)
        self.settle()

    def logout(self):
        """Ends the session, and answers what of it still runs."""
        if self.environment:
            self.person("uwsm", "stop", timeout=20)
        if not wait(lambda: run("systemctl", "is-active", "soak-login.service").stdout.strip() != "active", 15, 0.1):
            run("systemctl", "kill", "-s", "KILL", "soak-login.service")
        run("systemctl", "stop", "soak-login.service")
        self.environment, self.signature = {}, ""

        def left():
            return {pid: line for pid, line in processes().items() if not re.search(STAYS, line)}

        wait(lambda: not left(), 12, 0.2)
        stay = left()
        run("loginctl", "terminate-user", NAME)
        wait(lambda: not processes(), 12, 0.2)
        for pid in processes():
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        return stay

    def find(self):
        """The session's environment, from the compositor it runs."""
        for pid, line in processes().items():
            if not re.match(r"(/usr/bin/)?Hyprland\b", line):
                continue
            folders = [f for f in os.listdir(RUNTIME + "/hypr") if os.path.exists(f"{RUNTIME}/hypr/{f}/.socket.sock")] if os.path.isdir(RUNTIME + "/hypr") else []
            screens = [f for f in os.listdir(RUNTIME) if re.fullmatch(r"wayland-\d+", f)]
            if not folders or not screens:
                return False
            self.hyprland = pid
            self.signature = max(folders, key=lambda f: os.stat(f"{RUNTIME}/hypr/{f}").st_mtime)
            own = dict(pair.split("=", 1) for pair in read(f"/proc/{pid}/environ").split("\0") if "=" in pair)
            own.update(WAYLAND_DISPLAY=screens[0], HYPRLAND_INSTANCE_SIGNATURE=self.signature)
            own.setdefault("NOVA_PATH", "/usr/share/nova")
            if "/usr/lib/nova/bin" not in own.get("PATH", ""):
                own["PATH"] = "/usr/lib/nova/bin:" + own.get("PATH", "/usr/bin")
            self.environment = own
            return True
        return False

    def person(self, *args, env=None, **more):
        """Runs a command as the person, in the session."""
        return run(*args, **self.identity(env), **more)

    def start(self, *args, env=None, **more):
        more.setdefault("stdout", subprocess.DEVNULL)
        more.setdefault("stderr", subprocess.DEVNULL)
        return subprocess.Popen([str(a) for a in args], start_new_session=True, **self.identity(env), **more)

    def app(self, *args):
        """Starts a program as the session does, in the person's systemd."""
        return self.start("systemd-run", "--user", "--quiet", "--wait", "--collect", "--", *args)

    def copy(self, words=b"", kind="text/plain", source=None):
        """Copies as an app does: wl-copy stays, to hand it out."""
        file = open(source, "rb") if source else subprocess.PIPE
        copier = self.start("wl-copy", "--type", kind, stdin=file)
        if source:
            file.close()
        else:
            copier.stdin.write(words)
            copier.stdin.close()
        try:
            return copier.wait(30) == 0
        except subprocess.TimeoutExpired:
            copier.kill()
            return False

    def identity(self, env=None):
        return {"user": PERSON.pw_uid, "group": PERSON.pw_gid, "extra_groups": [], "cwd": "/",
                "env": {**self.environment, **(env or {})}}

    # ------------------------------------------------------------ the shell

    def shell(self):
        """The shell's process, or 0."""
        for pid, line in processes().items():
            if re.match(r"(\S*/)?(quickshell|qs) ", line) and SHELL in line and " ipc " not in line:
                return pid
        return 0

    def ipc(self, *args, timeout=10):
        """The shell's answer, and in .took how long it took; None for none."""
        if args[:2] != ("lock", "status"):
            self.say("nova-shell " + " ".join(" ".join(args).split())[:200])
        began = time.monotonic()
        late = threading.Timer(1.7, self.look_why, args)
        late.start()
        done = self.person("nova-shell", *args, timeout=timeout, env={"NOVA_SHELL_IPC_TIMEOUT": f"{timeout}s"})
        self.took = time.monotonic() - began
        late.cancel()
        late.join()
        return done.stdout.strip() if done.returncode == 0 else None

    @staticmethod
    def say(words):
        """A line in the journal, among the shell's."""
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as line:
            line.sendto(f"PRIORITY=7\nSYSLOG_IDENTIFIER=soak\nMESSAGE={words}\n".encode(), "/run/systemd/journal/socket")

    def look_why(self, *args):
        """Where the shell and the compositor are while an answer is late, and
        how starved the computer is, in .late."""
        if len(self.late) > 3 or not self.shell():
            return
        pressure = "; ".join(f"{name} {read(f'/proc/pressure/{name}').partition(' total')[0]}" for name in ("cpu", "io"))
        shell = gdb("-p", self.shell(), "-ex", "thread apply all bt 24")
        # The thread that answers, and those that draw.
        threads = [thread for thread in re.split(r"\n(?=Thread )", shell) if re.match(r"Thread (1 |.*QSG)", thread)]
        self.late.append("\n  ".join([f"late: {' '.join(args)[:80]}, with {pressure}; the shell was in", *frames("\n".join(threads)),
                                      "and Hyprland in", *frames(gdb("-p", self.hyprland, "-ex", "bt 16"))]))

    def hypr(self, request):
        """What the compositor answers on its socket."""
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as line:
                line.settimeout(10)
                line.connect(f"{RUNTIME}/hypr/{self.signature}/.socket.sock")
                line.sendall(request.encode())
                answer = b""
                while part := line.recv(65536):
                    answer += part
                return answer.decode(errors="replace")
        except OSError as error:
            return f"error: {error}"

    def screens(self):
        try:
            return json.loads(self.hypr("j/monitors"))
        except ValueError:
            return []

    def lock_state(self):
        try:
            return json.loads(self.ipc("lock", "status") or "{}")
        except ValueError:
            return {}

    def settle(self, seconds=20):
        """Waits until the shell and its helpers have gone quiet."""
        def quiet():
            before = self.work()
            time.sleep(0.5)
            return self.work() - before < 5
        wait(quiet, seconds, 0.1)

    @staticmethod
    def work():
        """The processor time the person's processes have used."""
        return sum(map(ticks, processes()))

    def type(self, text, enter=True):
        for key in [*text, *(["Return"] if enter else [])]:
            self.keyboard.press(key)

    def key(self, name):
        self.keyboard.press(name)

    def picture(self, path):
        self.person("grim", "-t", "jpeg", path, timeout=20)

    # ------------------------------------------------------------ the journal

    @staticmethod
    def journal_end():
        out = run("journalctl", "-n", "1", "-o", "json", "--output-fields=MESSAGE").stdout
        return json.loads(out)["__CURSOR"] if out.strip() else ""

    def journal(self, mark):
        """The lines since <mark> that are the person's, as (who, priority, words)."""
        lines = []
        out = run("journalctl", "-q", "-o", "json", "--all", "--after-cursor", mark, timeout=60).stdout
        for line in out.splitlines():
            entry = json.loads(line)
            if entry.get("_UID") != str(PERSON.pw_uid) and "nova" not in str(entry.get("SYSLOG_IDENTIFIER")):
                continue
            words = entry.get("MESSAGE") or ""
            if isinstance(words, list):
                words = bytes(words).decode(errors="replace")
            lines.append((entry.get("SYSLOG_IDENTIFIER") or entry.get("_COMM") or "?", int(entry.get("PRIORITY", 6)), words))
        return lines


class Watch:
    """What must hold over a scenario: looked at before it, and after."""

    def __init__(self, desktop, allow=(), new_shell=False, grows=45):
        self.desktop, self.new_shell, self.grows = desktop, new_shell, grows
        self.allow = [re.compile(pattern) for pattern in (*LACKS, *allow)]
        self.mark = desktop.journal_end()
        self.before = self.look()
        self.parts = made_of(self.before["shell"])

    def look(self):
        shell = self.desktop.shell()
        return {"shell": shell, "hyprland": self.desktop.hyprland, "memory": pss(shell), "files": files_open(shell),
                "processes": collections.Counter(processes().values())}

    def end(self):
        """What does not hold, a line each, and the numbers."""
        desktop, wrong = self.desktop, []
        answers = []
        for _ in range(20):
            if desktop.ipc("shell", "ping", timeout=5) != "ok":
                wrong.append("the shell does not answer")
                break
            answers.append(desktop.took * 1000)
        slowest = sorted(answers)[-2] if len(answers) > 1 else 0
        if slowest > 200:
            wrong.append(f"the shell takes {slowest:.0f} ms to answer")
        if self.before["hyprland"] not in processes():
            wrong.append("Hyprland is gone")

        def settled():
            now = self.look()
            left = [line for line in now["processes"] - self.before["processes"] if not re.search(f"{STAYS}|{ENDS}", line)]
            grown = now["memory"] - self.before["memory"]
            return None if left or grown > self.grows else now
        now = wait(settled, 20, 1) or self.look()
        if now["shell"] != self.before["shell"] and not self.new_shell:
            wrong.append("the shell is another process than before")
        if not now["shell"]:
            wrong.append("no shell runs")
        for line, count in (now["processes"] - self.before["processes"]).items():
            if now["shell"] != self.before["shell"] and (SHELL in line or "wl-paste" in line):
                continue
            if re.search(f"{STAYS}|{ENDS}", line):  # started by the first that asks for it
                continue
            wrong.append(f"left running: {count} × {line[:160]}")
        grown = now["memory"] - self.before["memory"]
        if grown > self.grows and not self.new_shell:
            parts, used = made_of(now["shell"]), heap(now["shell"], give_back=True)
            wrong.append(f"the shell grew by {grown:.0f} MB, {self.before['memory']:.0f} to {now['memory']:.0f}, and is at {pss(now['shell']):.0f} once its allocator "
                         f"gives back what nothing uses ({used.get('allocated', 0):.0f} are in use). Before: {self.parts}. After: {parts}")
        files = now["files"] - self.before["files"]
        if files > 8 and not self.new_shell:
            wrong.append(f"the shell keeps {files} more files open than before")
        for core in sorted(os.listdir(CORES)):
            if not core.startswith("ksecretd"):  # KDE's
                wrong.append(crash(core))
        lines = [f"{who}: {words.strip()[:300]}" for who, priority, words in desktop.journal(self.mark)
                 if priority <= 4 and not any(pattern.search(f"{who}: {words}") for pattern in self.allow)]
        said = collections.Counter(line for before, line, after in zip(["", *lines], lines, [*lines[1:], ""])
                                   if not let_go(before, line, after))
        for words, count in said.most_common(25):
            wrong.append(f"in the log{f', {count} times' if count > 1 else ''}: {words}")
        numbers = f"shell {self.before['memory']:.0f} → {now['memory']:.0f} MB, {self.before['files']} → {now['files']} files, answers in {slowest:.0f} ms"
        return wrong, numbers


class Eye:
    """ci/soak/eye.py beside a scenario."""

    def __init__(self, desktop, folder):
        self.folder = folder
        shutil.rmtree(folder, ignore_errors=True)
        os.makedirs(folder)
        self.process = subprocess.Popen(["python3", HERE + "/eye.py", f"{RUNTIME}/{desktop.environment['WAYLAND_DISPLAY']}", folder])
        self.flag("keep", True)

    def flag(self, name, on):
        path = f"{self.folder}/{name}"
        if on:
            with open(path + ".new", "w") as file:
                file.write(str(time.monotonic()))
            os.replace(path + ".new", path)
        elif os.path.exists(path):
            os.remove(path)

    def forbid(self, on=True):
        """While on, no frame may show the desktop."""
        self.flag("forbid", on)

    def report(self):
        return json.loads(read(self.folder + "/eye.json") or '{"screens": {}, "seen": []}')

    def close(self):
        ended_itself = self.process.poll() is not None
        self.process.terminate()
        self.process.wait()
        for name in os.listdir(self.folder):
            if name.endswith(".ppm"):
                path = f"{self.folder}/{name}"
                run("magick", path, "-quality", "80", path[:-4] + ".jpg")
                os.remove(path)
        report = self.report()
        report["ended"] = ended_itself
        return report
