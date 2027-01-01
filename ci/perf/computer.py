"""A computer with Nova on it, to measure: its own systemd, D-Bus and login, a
real Hyprland on a display the kernel makes up (vkms) and a keyboard it makes
up too (uinput). The runner has no GPU, so Mesa draws on the processor.
"""
import atexit
import collections
import fcntl
import json
import os
import pathlib
import pwd
import re
import shutil
import socket
import struct
import subprocess
import threading
import time

here = pathlib.Path(__file__).resolve().parent
USER = pwd.getpwnam("sam")

# What a person opens: how, and what Hyprland says once its first frame is there.
# Not Bluetooth: a runner has no adapter, and its key opens Settings there. ci/soak
# opens that panel, with a stand-in's.
PANEL = "^openlayer>>nova-keyboard-panel$"
WINDOWS = {
    "menu": ("super+space", "^openlayer>>nova-menu$"),
    "apps": ("super+alt+space", "^openlayer>>nova-menu$"),
    "system menu": ("super+escape", "^openlayer>>nova-menu$"),
    "emoji": ("super+ctrl+e", "^openlayer>>nova-emojis$"),
    "sound": ("super+ctrl+a", PANEL),
    "network": ("super+ctrl+w", PANEL),
    "power": ("super+ctrl+p", PANEL),
    "weather": ("super+ctrl+alt+w", PANEL),
    "calendar card": ("super+ctrl+alt+d", PANEL),
    "settings": ("nova-settings", "^openwindow>>.*,Settings$"),
}

KEYS = {"super": 125, "ctrl": 29, "alt": 56, "shift": 42, "space": 57, "escape": 1, "enter": 28,
        "a": 30, "b": 48, "d": 32, "e": 18, "p": 25, "w": 17}


def display(name, screens=1):
    """A graphics card of the kernel's own, as /dev/dri/cardN, with as many displays."""
    base = pathlib.Path("/sys/kernel/config/vkms") / name
    base.mkdir()
    for screen in map(str, range(screens)):
        for kind in ("planes/main", "planes/cursor", "crtcs/crtc", "encoders/encoder", "connectors/panel"):
            (base / (kind + screen)).mkdir()
        (base / f"planes/main{screen}/type").write_text("1")
        (base / f"planes/cursor{screen}/type").write_text("2")
        for part in ("planes/main", "planes/cursor", "encoders/encoder"):
            (base / (part + screen) / "possible_crtcs/crtc").symlink_to(base / f"crtcs/crtc{screen}")
        (base / f"connectors/panel{screen}/possible_encoders/encoder").symlink_to(base / f"encoders/encoder{screen}")
    before = set(pathlib.Path("/dev/dri").glob("card*"))
    (base / "enabled").write_text("1")
    for _ in range(50):
        new = set(pathlib.Path("/dev/dri").glob("card*")) - before
        if new:
            return str(new.pop())
        time.sleep(0.1)
    raise RuntimeError("no display came")


class Keyboard:
    """A keyboard of the kernel's own: what is pressed comes as from a real one."""

    def __init__(self, name):
        self.file = os.open("/dev/uinput", os.O_WRONLY)
        fcntl.ioctl(self.file, 0x40045564, 1)  # UI_SET_EVBIT, EV_KEY
        for key in range(1, 249):
            fcntl.ioctl(self.file, 0x40045565, key)  # UI_SET_KEYBIT
        fcntl.ioctl(self.file, 0x405C5503, struct.pack("4H80sI", 3, 1, 1, 1, f"{name} keyboard".encode(), 0))  # UI_DEV_SETUP
        fcntl.ioctl(self.file, 0x5501)  # UI_DEV_CREATE
        sysname = fcntl.ioctl(self.file, 0x8040552C, bytes(64)).rstrip(b"\0").decode()  # UI_GET_SYSNAME
        time.sleep(0.5)  # until the runner's udev knows it, which libinput asks
        self.node = "/dev/input/" + next(pathlib.Path(f"/sys/devices/virtual/input/{sysname}").glob("event*")).name

    def _send(self, key, down):
        for kind, code, value in ((1, key, down), (0, 0, 0)):
            os.write(self.file, struct.pack("qqHHi", 0, 0, kind, code, value))

    def press(self, chord):
        """Gives the moment the last key of the chord went down."""
        keys = [KEYS[name] for name in chord.split("+")]
        for key in keys[:-1]:
            self._send(key, 1)
        pressed = time.monotonic()
        self._send(keys[-1], 1)
        for key in reversed(keys):
            self._send(key, 0)
        return pressed


def stat(pid):
    """A process's parent, the seconds of processor it has had, and when it started."""
    fields = pathlib.Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
    tick = os.sysconf("SC_CLK_TCK")
    return int(fields[1]), (int(fields[11]) + int(fields[12])) / tick, int(fields[19]) / tick


def connect(folder, name):
    """To a socket of Hyprland's, by a short name for its folder: a path of a socket's has 107 letters at most."""
    link, short = socket.socket(socket.AF_UNIX), os.open(folder, os.O_PATH)
    try:
        link.connect(f"/proc/self/fd/{short}/{name}")
    finally:
        os.close(short)
    return link


class Computer:
    inputs = ()  # what it has to press on, besides its keyboard
    screens = 1

    def __init__(self, name):
        self.name = name
        self.run_dir = pathlib.Path(f"/perf/{name}/run")
        self.cgroup = pathlib.Path(f"/proc/1/root/sys/fs/cgroup/perf-{name}")
        self.events = []  # (moment, event) from Hyprland
        self.heard = threading.Condition()
        self.hypr = None

    # Its start, and a hand in it

    def start(self):
        self.keyboard = Keyboard(self.name)
        log = open(f"/tmp/perf-{self.name}.log", "w")
        boot = subprocess.Popen([here / "boot", self.name, display(self.name, self.screens), self.keyboard.node, *self.inputs], stdout=log, stderr=log)
        atexit.register(boot.kill)
        self.started = time.monotonic()
        for _ in range(100):
            children = pathlib.Path(f"/proc/{boot.pid}/task/{boot.pid}/children").read_text().split()
            if children and "systemd" in os.readlink(f"/proc/{children[0]}/exe"):
                self.first = children[0]
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("systemd did not start:\n" + pathlib.Path(log.name).read_text())
        threading.Thread(target=self._listen, daemon=True).start()

    def _enter(self, *command):
        return ["nsenter", "-t", self.first, "-m", "-u", "-i", "-n", "-p", "-C", "--", *command]

    def _as_user(self, command):
        bus = f"/run/user/{USER.pw_uid}"
        session = [f"HYPRLAND_INSTANCE_SIGNATURE={self.hypr.name}"] if self.hypr else []
        return self._enter("setpriv", f"--reuid={USER.pw_uid}", f"--regid={USER.pw_gid}", "--init-groups", "--", "env", "-C", USER.pw_dir, "-i", f"HOME={USER.pw_dir}", "LANG=C.UTF-8",
                           "NOVA_PATH=/usr/share/nova", "PATH=/usr/lib/nova/bin:/usr/bin", f"XDG_RUNTIME_DIR={bus}",
                           f"DBUS_SESSION_BUS_ADDRESS=unix:path={bus}/bus", "WAYLAND_DISPLAY=wayland-1", *session, "sh", "-c", command)

    def _ask(self, command, check=True):
        done = subprocess.run(command, capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
        if check and done.returncode:
            raise RuntimeError(f"{command[-1]}: {done.returncode}\n{done.stdout}{done.stderr}")
        return done.stdout

    def root(self, *command, **options):
        return self._ask(self._enter(*command), **options)

    def user(self, command, **options):
        """A shell command as the person logged in."""
        return self._ask(self._as_user(command), **options)

    def run(self, command):
        """Starts a command as a key of Hyprland's would, and gives the moment."""
        link = connect(self.hypr, ".socket.sock")
        moment = time.monotonic()
        link.sendall(f"/dispatch hl.dsp.exec_cmd({json.dumps(command)})".encode())
        answer = link.recv(1000).decode()
        if answer != "ok":
            raise RuntimeError(f"{command}: {answer}")
        return moment

    # What Hyprland says

    def _listen(self):
        """Hyprland's events, each with the moment it came."""
        while not self.hypr:
            for file in self.run_dir.glob(f"user/{USER.pw_uid}/hypr/*/.socket2.sock"):
                try:
                    link = connect(file.parent, file.name)
                    self.hypr = file.parent
                except ConnectionRefusedError:
                    pass
            time.sleep(0.005)
        kept = b""
        while part := link.recv(1 << 16):
            now = time.monotonic()
            *lines, kept = (kept + part).split(b"\n")
            with self.heard:
                self.events += [(now, line.decode(errors="replace")) for line in lines]
                self.heard.notify_all()

    def wait(self, event, since=0.0, timeout=10):
        """The moment the first event that matches came, from <since> on."""
        end = time.monotonic() + timeout
        with self.heard:
            while True:
                for moment, text in self.events:
                    if moment >= since and re.search(event, text):
                        return moment
                if not self.heard.wait(max(0, end - time.monotonic())):
                    raise TimeoutError(f"no {event} within {timeout} s")

    def settle(self):
        """Until the session is up and what a login starts is done: five seconds on a fiftieth of a
        processor. Gives the seconds of processor all of it took."""
        self.wait("^openlayer>>nova-bar$", timeout=40)
        end, now = time.monotonic() + 90, 0
        while time.monotonic() < end:
            before, now = now, int(re.search(r"usage_usec (\d+)", (self.cgroup / "cpu.stat").read_text())[1]) / 1e6
            if now - before < 0.1:
                return now
            time.sleep(5)
        raise TimeoutError("never still")

    # Its processes

    def processes(self):
        """Its processes: {pid out here: (name, whether Nova's)}. Nova's are its own programs and
        scripts, the shell, and what any of them started and still has below it."""
        found = {}
        for file in self.cgroup.glob("**/cgroup.procs"):
            for pid in map(int, file.read_text().split()):
                try:
                    words = pathlib.Path(f"/proc/{pid}/cmdline").read_bytes().decode(errors="replace").split("\0")
                    found[pid] = (self._name(words), stat(pid)[0])
                except OSError:
                    continue

        def nova(pid):
            name, parent = found[pid]
            return name.startswith("nova") or name == "shell" or (parent in found and nova(parent))

        return {pid: (name, nova(pid)) for pid, (name, _) in found.items()}

    @staticmethod
    def _name(words):
        if os.path.basename(words[0]) in ("bash", "sh", "python3") and len(words) > 1 and words[1].startswith("/"):
            words = words[1:]
        if os.path.basename(words[0]) in ("quickshell", "qs") and "/usr/share/nova/shell" in words:
            return "shell"
        return os.path.basename(words[0].split(" ")[0]) or "gone"

    def names(self):
        """Its threads' processes: {thread: (name, whether Nova's)}."""
        found = {}
        for pid, whose in self.processes().items():
            for thread in pathlib.Path(f"/proc/{pid}/task").glob("*"):
                found[int(thread.name)] = whose
        return found

    def shell(self):
        return next(pid for pid, (name, _) in self.processes().items() if name == "shell")

    def shell_started(self):
        """The moment the shell's process was made, as time.monotonic() counts."""
        return stat(self.shell())[2] - time.clock_gettime(time.CLOCK_BOOTTIME) + time.monotonic()

    def processor_time(self):
        spent = {}
        for pid, (name, _) in self.processes().items():
            spent[name] = spent.get(name, 0) + stat(pid)[1]
        return spent

    def maps(self, pid):
        """A process's share of memory in MB (PSS), by the file each part of it is of."""
        held, file = collections.Counter(), ""
        for line in pathlib.Path(f"/proc/{pid}/smaps").read_text().splitlines():
            if line.startswith("Pss:"):
                held[file] += int(line.split()[1]) / 1024
            elif re.match(r"[0-9a-f]+-[0-9a-f]+ ", line):
                file = (line.split(maxsplit=5)[5:] or ["its own"])[0]
        return held

    def memory(self):
        """Each of the session's processes' share of memory in MB. What only drawing on the
        processor takes is counted apart: a computer with a GPU has none of it."""
        found = []
        for pid, (name, nova) in self.processes().items():
            try:
                held = self.maps(pid)
            except OSError:
                continue
            drawing = sum(mb for file, mb in held.items() if re.search(r"libLLVM|libgallium|swrast|memfd:mesa|/dev/dri|/dmabuf", file))
            if held.total():
                found.append({"process": name, "nova": nova, "mb": round(held.total() - drawing, 1), "drawing": round(drawing, 1)})
        return sorted(found, key=lambda row: -row["mb"])

    def missed(self, seconds=9):
        """Folders a program waits for that are not there, which GLib looks for every four seconds
        for ever: [(process, path)]."""
        who = self.processes()
        pids = [word for pid, (name, _) in who.items() if name != "systemd" for word in ("-p", str(pid))]
        said = subprocess.run(["timeout", "-s", "INT", str(seconds), "strace", "-f", "-e", "trace=inotify_add_watch", "-e", "status=failed", *pids],
                              capture_output=True, text=True, errors="replace").stderr
        threads = self.names()
        return sorted({(threads.get(int(pid), ("gone",))[0], path)
                       for pid, path in re.findall(r'pid +(\d+)\] inotify_add_watch\(\d+, "([^"]+)"', said)})

    # Its buses

    def bus(self, which):
        """Listens to a bus until the function it gives is called, which gives each message as
        (bus, sender's process, what)."""
        command = f"busctl --{which} --json=short"
        enter = self._as_user if which == "user" else lambda command: self._enter("sh", "-c", command)
        senders = {}

        def who():
            for row in json.loads(self._ask(enter(f"{command} list"))):
                senders[row["name"]] = row.get("process") or "gone"

        who()
        out = open(f"/tmp/perf-{self.name}-{which}", "w+")
        listener = subprocess.Popen(enter(f"exec {command} monitor"), stdout=out, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)

        def stop():
            listener.terminate()
            who()
            senders["org.freedesktop.DBus"] = "the bus"
            out.seek(0)
            found = []
            for line in out:
                try:
                    message = json.loads(line)
                except ValueError:
                    continue
                what = message.get("member") or message.get("type")
                found.append((which, senders.get(message.get("sender"), message.get("sender")), f"{message.get('interface', '')}.{what}"))
            return found

        return stop

    # What a person does

    def open(self, name):
        """Opens a window and closes it again; gives the milliseconds from the key to its first frame."""
        how, event = WINDOWS[name]
        since = self.keyboard.press(how) if "+" in how else self.run(how)
        took = self.wait(event, since) - since
        time.sleep(0.25)
        key, gone = ("super+w", "^closewindow>>") if name == "settings" else ("escape", event.replace("open", "close"))
        closing = self.keyboard.press(key)
        try:
            self.wait(gone, closing, 1)
        except TimeoutError:  # the first only put its field away (weather's, asking for a town)
            self.keyboard.press(key)
            self.wait(gone, closing)
        time.sleep(0.05)
        return took * 1000

    def theme(self, name):
        """Seconds until the theme is on and every app has been told, when the command is done."""
        since = time.monotonic()
        self.user(f"nova theme set {name}")
        return time.monotonic() - since

    def shot(self, file):
        self.user("timeout 5 grim shot.png", check=False)  # a dark screen gives no frame
        shutil.copy(f"/perf/{self.name}/changes/home/sam/shot.png", file)

    def save(self, out):
        """What a failure leaves to look at."""
        (out / f"{self.name}-journal.txt").write_text(self.root("journalctl", "--no-pager", "-o", "short-monotonic", check=False))
        shutil.copy(f"/tmp/perf-{self.name}.log", out / f"{self.name}-start.txt")
        (out / f"{self.name}-devices.txt").write_text(self.user("hyprctl devices; hyprctl configerrors", check=False))
        (out / f"{self.name}-events.txt").write_text("".join(f"{moment - self.started:.3f} {event}\n" for moment, event in self.events))
        try:
            self.shot(out / f"{self.name}.png")
        except OSError:
            pass
