"""A CachyOS with a person at it: installing Nova, logging in and out, and
what must hold at each moment."""
import html
import json
import pathlib
import re
import shlex
import shutil
import sys
import time

from vm import VM, Failed, overlay, say

USER, PASSWORD = "sam", "lantern"
here = pathlib.Path(__file__).resolve().parent
root = here.parent.parent

# What runs because Nova runs. In another desktop's session there is none of it.
NOVA_RUNS = re.compile(r"nova|quickshell", re.I)

# Lines in the journal that say nothing about Nova: the virtual machine's own.
NOISE = re.compile("|".join([
    r"vm-agent", r"virtio", r"kauditd", r"audit:",
]))

# Files that change on a computer without Nova's doing, each with why.
LIVES = [(re.compile(pattern), why) for pattern, why in [
    (r"^/boot/(limine\.conf(\.old)?|[0-9a-f]{32}(/.*)?)$", "Limine's menu lists the snapshots made around every pacman run"),
    (r"^/etc/(ld\.so\.cache|\.updated|machine-info|resolv\.conf|adjtime)$", "the system's own"),
    (r"^/etc/(passwd|group|shadow|gshadow|subuid|subgid)-$", "the last copy the tools keep"),
    (r"^/var/\.updated$", "the system's own"),
    (r"^/var/lib/(logrotate|plymouth|man-db|PackageKit|fwupd|flatpak/.*lock|geoclue|rpcbind|bluetooth|alsa|cups|snapper|limine.*|private|machines|portables|lastlog|logind|dbus|plocate|pkgfile|cachyos.*|systemd-.*)(/|$)", "services' own"),
    (r"^/var/lib/(sddm|plasmalogin|greetd)(/|$)", "the login screens' memory of who came last"),
    (r"^/usr/(share|lib)/.*(\.cache|mimeinfo\.cache|gschemas\.compiled|loaders\.cache|mime/.*|info/dir|fonts\.(dir|scale))$", "made again from what is installed"),
    (r"^/usr/share/(vulkan|glib-2.0)$|__pycache__", "made again from what is installed"),
    (r"^/root/\.(gnupg|local|config|bash_history|lesshst)(/|$)", "root's own"),
]]

# The home's own life: what any session writes there.
HOME_LIVES = [(re.compile(rf"^/home/{USER}/" + pattern), why) for pattern, why in [
    (r"\.(bash|zsh|lesshst|local/share/fish|config/fish).*", "shells' histories"),
    (r"\.config/(pulse|dconf)(/|$)", "programs' own"),
    (r"\.local/(state|share)$|\.local$|\.config$", "the folders' own times"),
    (r"\.local/state/wireplumber(/|$)", "the sound server's memory"),
    (r"\.local/share/(keyrings|recently-used\.xbel|gvfs-metadata)(/|$)", "programs' own"),
]]


class Computer(VM):
    def __init__(self, test, base, out):
        self.test = test
        out = pathlib.Path(out).resolve()
        disk, firmware = overlay(base, out)
        super().__init__(disk, firmware, out)
        self.results, self.texts = [], out / "texts"
        self.texts.mkdir(exist_ok=True)
        for name in ("as", "state.py"):
            shutil.copy(here / name, self.share)
        if (root / "install.sh").exists():
            shutil.copy(root / "install.sh", self.share)
        self.since, self.keys = None, {}

    # What is found out

    def check(self, what, problem):
        """problem: nothing where it holds, else what is wrong with it."""
        problem = str(problem or "").strip()
        self.results.append((what, problem))
        if problem:
            say(f"NOT SO: {what}\n" + "\n".join("    " + line for line in problem.splitlines()[:60]))
            print(f"::error title={self.test}: not so::{what}: {problem.splitlines()[0][:200]}", flush=True)
        else:
            say(f"ok: {what}")

    def text(self, name, content):
        (self.texts / name).write_text(content)

    def me(self, command, **options):
        """As the person, in their session."""
        return self.run(f"/run/vm/as {shlex.quote(command)}", **options)

    def press(self, what, pause=0.05):
        """Nova's key for something, by what Super+K calls it."""
        if what not in self.keys:
            for bind in json.loads(self.me("hyprctl -j binds")):
                mods = [name for bit, name in ((64, "super"), (4, "ctrl"), (8, "alt"), (1, "shift")) if bind["modmask"] & bit]
                self.keys.setdefault(bind["description"], "+".join(mods + [bind["key"].lower()]))
        if what not in self.keys:
            raise Failed(f"no key for {what!r}")
        self.key(self.keys[what], pause)

    def state(self, what):
        text = self.run(f"python3 /run/vm/state.py {what} >/run/vm/state.json", timeout=180)
        assert not text, text
        return json.loads((self.share / "state.json").read_text())

    # At a console

    def console(self, command, number=4, picture=None, timeout=900):
        """Logs in on a text console and types a command there, as a person without a desktop does."""
        self.key(f"ctrl+alt+f{number}", 1)
        self.wait(f"systemctl is-active getty@tty{number}", 20)
        time.sleep(1)
        self.type(USER + "\n")
        time.sleep(1)
        self.type(PASSWORD + "\n")
        self.wait(f"pgrep -t tty{number} -u {USER}", 20, "a login on the console")
        self.run(f"rm -f /tmp/{number}.status", check=False)
        time.sleep(1)
        self.type("clear; " + command + f"; echo $? >/tmp/{number}.status\n")
        return f"/tmp/{number}.status"

    # Nova

    def install(self, picture=True, wait=True, packages=""):
        """The way a person does it: at a console, with install.sh."""
        files = f"/run/vm/packages/{packages}/*.zst".replace("//", "/")
        begun = time.time()
        if (self.share / "install.sh").exists():
            done = self.console(f"bash /run/vm/install.sh --yes --package {files}")
        else:
            done = self.console(f"sudo pacman -Sy; sudo pacman -U --noconfirm {files}")
        time.sleep(2)
        self.type(PASSWORD + "\n")
        if not wait:
            return done
        time.sleep(4)
        if picture:
            self.shot("installing", still=False)
        self.wait(f"test -s {done}", 600, "the installer's end")
        if picture:
            self.shot("installed")
        self.check("the installer ends well", "" if self.run(f"cat {done}").strip().strip("0") == "" else self.run(f"cat {done}; tail -50 /var/log/pacman.log"))
        say(f"installed in {time.time() - begun:.0f} s")
        self.check("nova is installed", "" if self.ok("pacman -Q nova") else "pacman does not know it")
        self.key("ctrl+d")
        if not self.ok("test -x /usr/lib/nova/bin/nova-login"):
            self.stand_in_login()
        return done

    def stand_in_login(self):
        """Until Nova's own login screen can be switched on: a text one, where there is none at all."""
        if self.ok("systemctl is-enabled display-manager"):
            return
        self.run("""cat >/etc/greetd/config.toml <<'E'
[terminal]
vt = 1
[default_session]
command = "agreety --cmd 'env NOVA_LOGIN=password /usr/lib/nova/bin/nova-session-start'"
user = "greeter"
E
systemctl enable greetd""")

    def login_screen(self):
        return self.run("systemctl show -P Id display-manager").strip().removesuffix(".service")

    def choose(self, session):
        """The desktop the login screen offers first: the one chosen last."""
        file = self.run(f"ls /usr/share/wayland-sessions/{session}.desktop").strip()
        manager = self.login_screen()
        if manager == "sddm":
            self.run(f"printf '[Last]\\nSession={file}\\nUser={USER}\\n' >/var/lib/sddm/state.conf; chown sddm: /var/lib/sddm/state.conf")
        elif manager == "plasmalogin":  # has a memory of it from the first login on
            self.run(f"grep -rl LastLoggedInSession /var/lib/plasmalogin | xargs -r sed -i '/LastLoggedInSession/s/[a-z-]*\\.desktop/{session}.desktop/g'")

    def log_in(self, session="nova", picture=None):
        """Types the password on the login screen that is up."""
        self.wait("systemctl is-active display-manager", 60)
        self.still(20)
        if picture:
            self.shot(picture, still=False)
        if self.run("cat /etc/greetd/config.toml 2>/dev/null", check=False).count("agreety") and self.login_screen() == "greetd":
            self.type(USER + "\n")
            time.sleep(1)
        self.type(PASSWORD)
        if picture:
            time.sleep(0.5)
            self.shot(picture + " password", still=False)
        self.mark()
        self.key("enter")
        main = {"nova": "quickshell", "plasma": "plasmashell"}.get(session, "Hyprland")
        self.wait(f"pgrep -u {USER} -x {main}", 60, f"{main} for {USER}")
        if session == "nova":
            self.wait("test \"$(/run/vm/as nova-shell shell ping)\" = ok", 30, "Nova's shell")
        self.still(20)

    def log_out(self, command="nova-system-logout"):
        self.me(command, check=False)
        self.wait(f"! pgrep -u {USER} -x 'Hyprland|plasmashell|kwin_wayland|quickshell'", 40, "the end of the session")
        self.wait("systemctl is-active display-manager", 30)

    # Is all well?

    def mark(self):
        """What is in the journal by now has been looked at."""
        self.since = self.run("journalctl -n 0 --show-cursor | sed -n 's/^-- cursor: //p'").strip()

    def journal(self, options):
        after = f"--after-cursor={shlex.quote(self.since)}" if self.since else ""
        return [line for line in self.run(f"journalctl -b --no-pager -o short-precise {after} {options}", check=False).splitlines()
                if not NOISE.search(line) and not line.startswith("-- ")]

    def well(self, when):
        """Nothing failed, and the shell and Hyprland have nothing to complain of."""
        self.check(f"{when}: no failed units", self.run("systemctl --failed --no-legend --plain", check=False))
        self.check(f"{when}: none of the person's units failed", self.me("systemctl --user --failed --no-legend --plain", check=False))
        self.check(f"{when}: nothing crashed", self.run("coredumpctl list --no-legend --no-pager 2>/dev/null", check=False))
        shell = self.journal("-t nova-shell -p warning")
        self.text(f"shell-{when}.txt".replace(" ", "-"), "\n".join(shell))
        self.check(f"{when}: no errors from the shell", "\n".join(self.journal("-t nova-shell -p err")))
        if self.ok(f"pgrep -u {USER} -x Hyprland"):
            errors = self.me("hyprctl configerrors", check=False).strip()
            self.check(f"{when}: Hyprland takes the whole configuration", "" if errors in ("", "no errors") else errors)
            log = self.me("cat $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log", check=False)
            self.text(f"hyprland-{when}.txt".replace(" ", "-"), log)
            self.check(f"{when}: no errors from Hyprland", "\n".join(line for line in log.splitlines() if re.match(r"\W*(ERR|CRIT)", line)))
        self.mark()

    def compare(self, what, before, after, kept=()):
        """Two states of the whole computer."""
        lives = LIVES + HOME_LIVES + [(re.compile(pattern), "Nova's to keep") for pattern in kept]
        changed = []
        old, new = before["files"], after["files"]
        for path in sorted(old.keys() | new.keys()):
            if old.get(path) == new.get(path) or any(rule.search(path) for rule, _ in lives):
                continue
            changed.append(f"{'new    ' if path not in old else 'gone   ' if path not in new else 'changed'} {path}"
                           + (f"   {old[path]} => {new[path]}" if path in old and path in new else ""))
        self.text(f"files {what}.txt".replace(" ", "-"), "\n".join(changed))
        self.check(f"{what}: every file as it was", "\n".join(changed))
        for part in ("packages", "asked for", "keys"):
            self.check(f"{what}: {part}", "\n".join([f"new   {name}" for name in sorted(set(after[part]) - set(before[part]))]
                                                  + [f"gone  {name}" for name in sorted(set(before[part]) - set(after[part]))]))
        self.check(f"{what}: units", "\n".join(f"{name}: {before['units'].get(name)} => {after['units'].get(name)}"
                                               for name in sorted(before["units"].keys() | after["units"].keys())
                                               if before["units"].get(name) != after["units"].get(name)))

    def nothing_of_nova(self, desktop, before, after):
        """Another desktop's session, as it was before Nova came."""
        for part in ("programs", "units", "bus"):
            self.check(f"{desktop}: nothing of Nova's among the {part}", "\n".join(name for name in after[part] if NOVA_RUNS.search(name)))
        for part in ("environment", "manager"):
            old, new = before[part], after[part]
            odd = [f"{name}: {old.get(name)} => {new.get(name)}" for name in sorted(old.keys() | new.keys())
                   if old.get(name) != new.get(name) and not re.match(r"(XDG_SESSION_ID|XDG_VTNR|INVOCATION_ID|JOURNAL_STREAM|MANAGERPID.*|SYSTEMD_EXEC_PID|.*PID|.*COOKIE|.*_SOCKET|SESSION_MANAGER|ICEAUTHORITY|XAUTHORITY|.*ACTIVATION.*|MEMORY_PRESSURE.*|WINDOWID|HYPRLAND_INSTANCE_SIGNATURE)$", name)]
            self.check(f"{desktop}: the same {part}", "\n".join(odd))
        more = [f"new   {name}" for name in after["programs"] if name not in before["programs"]] + [f"gone  {name}" for name in before["programs"] if name not in after["programs"]]
        self.text(f"programs in {desktop}.txt".replace(" ", "-"), "\n".join(more))

    # The report

    def report(self):
        """A page of its own for this test, with everything it saw."""
        rows = "".join(f"<li class={'bad' if problem else 'good'}>{html.escape(what)}{'<pre>' + html.escape(problem[:20000]) + '</pre>' if problem else ''}</li>" for what, problem in self.results)
        pictures = "".join(f"<figure><a href='shots/{file.name}'><img loading=lazy src='shots/{file.name}'></a><figcaption>{file.stem[3:].replace('-', ' ')}</figcaption></figure>"
                           for file in sorted(self.shots.glob("*.png")))
        (self.work / "index.html").write_text(
            "<!doctype html><meta charset=utf-8><title>" + self.test + "</title><style>body{font:15px system-ui;background:#15161c;color:#ddd;margin:2rem}"
            "img{width:100%;border-radius:6px;display:block}main{display:grid;grid-template-columns:repeat(auto-fill,minmax(420px,1fr));gap:1.2rem}"
            "figure{margin:0}figcaption{padding:.4rem 0}.bad{color:#ff8a80}.good{color:#9ccc9c}pre{color:#ccc;max-height:20rem;overflow:auto;font-size:12px}a{color:#8ab4f8}</style>"
            f"<h1>{self.test}</h1><details {'open' if any(p for _, p in self.results) else ''}><summary>{sum(not p for _, p in self.results)} of {len(self.results)} hold</summary><ul>{rows}</ul></details><main>{pictures}</main>")
        (self.work / "result.json").write_text(json.dumps({"test": self.test, "checks": self.results}))


def run(test, steps, base, packages, out):
    vm = Computer(test, base, out)
    shutil.copytree(packages, vm.share / "packages")
    begun = time.time()
    try:
        vm.boot()
        steps(vm)
    except BaseException as error:
        vm.check("the test reaches its end", f"{type(error).__name__}: {error}")
        for last in (lambda: vm.shot("where it stopped", still=False),
                     lambda: vm.text("journal.txt", vm.run("journalctl -b --no-pager | tail -3000", check=False)),
                     lambda: vm.text("processes.txt", vm.run("ps axfo user,pid,stat,args; loginctl; systemctl --failed --no-pager", check=False)),
                     lambda: vm.text("hyprland.txt", vm.run("cat /run/user/*/hypr/*/hyprland.log", check=False))):
            try:
                last()
            except Exception as more:
                say(f"and then: {more}")
        if not isinstance(error, (Failed, Exception)):
            raise
    finally:
        vm.pull_the_plug()
        vm.report()
        shutil.rmtree(vm.share, ignore_errors=True)
    say(f"{test}: {time.time() - begun:.0f} s")
    sys.exit(1 if any(problem for _, problem in vm.results) else 0)
