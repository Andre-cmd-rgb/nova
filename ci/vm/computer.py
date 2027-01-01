"""A CachyOS with a person at it: installing Nova, logging in and out, and
what must hold at each moment."""
import difflib
import html
import json
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
import time

from vm import VM, Failed, overlay, say

USER, PASSWORD = "sam", "lantern"
here = pathlib.Path(__file__).resolve().parent
root = here.parent.parent

# What runs because Nova runs. In another desktop's session there is none of it.
NOVA_RUNS = re.compile(r"nova|quickshell", re.I)

# Variables that are another's at each login.
OWN = re.compile(r"(XDG_SESSION_ID|XDG_SESSION_PATH|XDG_SEAT_PATH|XDG_VTNR|INVOCATION_ID|JOURNAL_STREAM|MANAGERPID.*|SYSTEMD_EXEC_PID|.*PID|.*COOKIE|.*_SOCKET|SESSION_MANAGER|ICEAUTHORITY|XAUTHORITY|.*ACTIVATION.*|MEMORY_PRESSURE.*|WINDOWID|HYPRLAND_INSTANCE_SIGNATURE)$")

# Services of the account's, no desktop's own: they go on where somebody logs
# in to the next one within seconds.
LASTING = {"at-spi2-registryd", "dconf-service", "pipewire", "pipewire-pulse", "wireplumber"}

# Lines in the journal that say nothing about Nova: the virtual machine's own.
NOISE = re.compile("|".join([
    r"vm-agent", r"virtio", r"kauditd", r"audit:",
]))

# A fault in the shell's own code, which Qt only warns of.
CODE = re.compile(r"\b(Type|Reference|Syntax|Range)Error\b|Binding loop|Unable to assign|Cannot assign|non-existent property|is not a type")

# What Hyprland says at every start: it first tries to run inside another
# desktop, there is no graphics card here (vm.py), and nothing is plugged into
# the second screen's socket. A runner at work on something else is slow.
HYPRLAND_NOISE = re.compile(r"Wayland backend cannot start|backend \(wayland\) could not start|Implementation wayland failed|eglInitialize errored|get the gamma_size prop|getCurrentCRTC: No CRTC 0|when a page-flip is awaiting|Cannot commit a disconnected output|your system is too slow|no ctm prop support")

# What does not hold yet, and whose it is to mend: told, but no failure. A line
# goes when its area has landed.
KNOWN = [(re.compile(pattern), whose) for pattern, whose in [
]]

# Files that change on a computer without Nova's doing, each with why.
LIVES = [(re.compile(pattern), why) for pattern, why in [
    (r"^/boot/(limine\.conf(\.old)?|[0-9a-f]{32}(/.*)?)$", "Limine's menu lists the snapshots made around every pacman run"),
    (r"^/boot/loader/random-seed$|^/var/db/sudo/lectured(/|$)", "the system's own"),
    (r"^/etc/(ld\.so\.cache|\.updated|machine-info|resolv\.conf|adjtime)$", "the system's own"),
    (r"^/etc/(passwd|group|shadow|gshadow|subuid|subgid)-$", "the last copy the tools keep"),
    (r"^/var/\.updated$", "the system's own"),
    (r"^/var/lib/(logrotate|plymouth|man-db|PackageKit|fwupd|flatpak/.*lock|geoclue|rpcbind|bluetooth|alsa|cups|snapper|limine.*|private|machines|portables|lastlog|logind|dbus|plocate|pkgfile|cachyos.*|systemd-.*)(/|$)", "services' own"),
    (r"^/var/lib/(sddm|plasmalogin|greetd|gdm)(/|$)", "the login screens' memory of who came last"),
    (r"^/usr/(share|lib)/.*(\.cache|mimeinfo\.cache|gschemas\.compiled|loaders\.cache|mime/.*|info/dir|fonts\.(dir|scale))$", "made again from what is installed"),
    (r"^/usr/share/(vulkan|glib-2.0)$|__pycache__|^/usr/lib/modules/[^/]+/modules\.", "made again from what is installed"),
    (r"^/root/\.(gnupg|local|config|bash_history|lesshst)(/|$)", "root's own"),
]]

# The home's own life: what any session writes there.
HOME_LIVES = [(re.compile(rf"^/home/{USER}/" + pattern), why) for pattern, why in [
    (r"\.(bash|zsh|lesshst|local/share/fish|config/fish).*", "shells' histories"),
    (r"\.config/(pulse|dconf)(/|$)", "programs' own"),
    (r"\.local/(state|share)$|\.local$|\.config$", "the folders' own times"),
    (r"\.local/state/wireplumber(/|$)", "the sound server's memory"),
    (r"\.local/share/(hyprland|sddm)(/|$)", "Hyprland's and the login screen's own"),
    (r"\.config/cachyos(/|$|-hello\.json$)", "CachyOS's welcome, which starts in every desktop"),
    (r"\.local/share/(kwalletd|kactivitymanagerd)(/|$)|\.local/state/(UserFeedback.*|.*staterc(\.lock)?)$", "Plasma's memory"),
    (r"\.config/dolphinrc$|\.local/share/(dolphin|baloo|user-places\.xbel.*)(/|$)|\.local/state/dolphinstaterc$", "KDE's file manager's own, opened in Nova"),
    (r"\.config/konsolesshconfig(\.lock)?$", "Konsole's own, made by Plasma when it looks for its profiles"),
    (r"\.config/ibus(/|$)|\.local/share/(gnome-shell|icc)(/|$)", "GNOME's memory"),
    (r"\.local/share/(keyrings|recently-used\.xbel|gvfs-metadata)(/|$)", "programs' own"),
]]


def differ(one, other):
    """How many pixels of two pictures are not alike."""
    told = subprocess.run(["compare", "-metric", "AE", "-fuzz", "5%", one, other, "null:"], capture_output=True, text=True).stderr
    return float(re.match(r"[\d.e+]+", told)[0])


class Computer(VM):
    def __init__(self, test, base, out):
        self.test = test
        out = pathlib.Path(out).resolve()
        disk, firmware = overlay(base, out)
        super().__init__(disk, firmware, out)
        self.results, self.texts = [], out / "texts"
        self.texts.mkdir(exist_ok=True)
        for name in ("as", "state.py", "website.py"):
            shutil.copy(here / name, self.share)
        shutil.copy(root / "install.sh", self.share)
        self.since, self.keys = None, {}

    # What is found out

    def check(self, what, problem):
        """problem: nothing where it holds, else what is wrong with it."""
        known, rest = [], []
        for line in str(problem or "").strip().splitlines():
            whose = next((whose for pattern, whose in KNOWN if pattern.search(line)), None)
            known.append(f"{line.strip()} ({whose})") if whose else rest.append(line)
        problem = "\n".join(rest)
        self.results.append((what, problem, known))
        for line in known:
            print(f"::warning title={self.test}: known::{what}: {line[:300]}", flush=True)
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
            # A laptop's own keys last: this keyboard has none of them.
            for bind in sorted(json.loads(self.me("hyprctl -j binds")), key=lambda bind: bind["key"].startswith("XF86")):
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
        self.wait("systemctl is-active multi-user.target", 60)
        for _ in range(5):  # a key pressed while the keyboard is being set up is lost
            self.key(f"ctrl+alt+f{number}", 1)
            if self.ok(f"grep -qx tty{number} /sys/class/tty/tty0/active"):
                break
        self.wait(f"systemctl is-active getty@tty{number}", 20, "a console")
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

    def install(self, picture=True, wait=True, packages="", tries=1):
        """The way a person does it: at a console, with install.sh, which says
        to run it again where it stops."""
        files = f"/run/vm/packages/{packages}/*.zst".replace("//", "/")
        begun = time.time()
        done = self.console(f"bash /run/vm/install.sh --yes --package {files}")
        self.wait(f"pgrep -t tty4 -x sudo || test -s {done}", 120, "the question for the password")
        time.sleep(1)
        self.type(PASSWORD + "\n")
        if not wait:
            return done
        time.sleep(4)
        if picture:
            self.shot("installing", still=False)
        self.wait(f"test -s {done}", 600, "the installer's end")
        well = self.run(f"cat {done}").strip() == "0"
        if picture or not well:
            self.shot("installed" if well else "stopped")
        if not well and tries > 1:
            self.key("ctrl+d")
            return self.install(picture, packages=packages, tries=tries - 1)
        self.check("the installer ends well", "" if well else self.run("tail -50 /var/log/nova-install.log", check=False))
        say(f"installed in {time.time() - begun:.0f} s")
        self.check("nova is installed", "" if self.ok("pacman -Q nova") else "pacman does not know it")
        if self.login_screen() == "sddm":
            self.choose("nova")
        self.key("ctrl+d")
        return done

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
        elif manager == "gdm":
            self.run(f"mkdir -p /var/lib/AccountsService/users; printf '[User]\\nSession={session}\\nSystemAccount=false\\n' >/var/lib/AccountsService/users/{USER}; systemctl try-restart accounts-daemon")

    def at_login(self):
        """A login screen that stays: Nova's makes room for a text login when it cannot start."""
        self.wait("systemctl is-active display-manager && ps -eo etimes=,comm= | awk '$1 >= 3 && $2 ~ /^(quickshell|sddm-greeter|plasma-login-gr|gnome-shell)/ || $2 == \"agreety\" { up = 1 } END { exit !up }'", 90, "a login screen")
        self.still(20)
        if self.ok("pgrep -x agreety"):
            raise Failed("Nova's login screen made room for a text login (texts/quickshell.txt)")

    def read(self, word, besides=None):
        """Where a word stands on the screen, for who has no other way to know: its middle, or None."""
        file, text = self.work / "read.png", self.work / "read-text.png"
        self.look(file)
        for way in ([], ["-negate"]):  # dark on light, and light on dark
            subprocess.run(["convert", file, "-resize", "200%", "-colorspace", "Gray", *way, "-level", "35%,85%", text], check=True)
            found = [line.split("\t") for line in subprocess.run(["tesseract", text, "-", "--psm", "11", "tsv"], capture_output=True, text=True, check=True).stdout.splitlines()[1:]]
            words = [(row[11].strip(), (int(row[6]) + int(row[8]) // 2) // 2, (int(row[7]) + int(row[9]) // 2) // 2) for row in found if len(row) > 11 and row[11].strip()]
            for said, x, y in words:
                if re.fullmatch(word, said) and not (besides and abs(y - besides[1]) < 12):
                    return x, y
        return None

    def pick(self, desktop, picture):
        """A desktop from the list on KDE's login screen, by hand: the line below the password, then its name."""
        self.at_login()
        self.key("x")  # only a clock until somebody types
        self.key("backspace")
        time.sleep(1)
        self.shot("KDE's login screen")
        line = self.read(r"Session:?")
        if not line:
            say("the line for the desktop was not read: where it was on the last picture")
            line = (889, 713)
        self.click(*line)
        self.shot(picture)
        there = self.read(desktop, besides=line)
        if not there:
            raise Failed(f"{desktop} is not in the login screen's list")
        self.click(*there)
        self.shot(f"{desktop} chosen")
        self.click(line[0], line[1] - 34)  # the password again

    def log_in(self, session="nova", picture=None):
        """Types the password on the login screen that is up."""
        self.at_login()
        if picture:
            self.shot(picture, still=False)
        if self.login_screen() == "gdm":
            self.key("enter", 1.5)  # the one person there is
        self.type(PASSWORD)
        if picture:
            time.sleep(0.5)
            self.shot(picture + " password", still=False)
        self.mark()
        self.key("enter")
        main = {"nova": "quickshell", "plasma": "plasmashell", "gnome": "gnome-shell"}.get(session, "Hyprland")
        self.wait(f"pgrep -u {USER} -x {main}", 60, f"{main} for {USER}")
        if session == "nova":
            self.wait("test \"$(/run/vm/as nova-shell shell ping)\" = ok", 30, "Nova's shell")
        self.still(20)

    def log_out(self, command="nova-system-logout"):
        command() if callable(command) else self.me(command, check=False)
        self.wait(f"! pgrep -u {USER} -x 'Hyprland|plasmashell|kwin_wayland|quickshell|gnome-shell'", 40, "the end of the session")
        self.wait("systemctl is-active display-manager", 30)

    def shows(self, what, without):
        """A picture of something, and that it is on the screen at all: what the picture `without` does not have."""
        # The clock and the pointer are some hundred pixels.
        self.check(f"{what}: it opens", "" if differ(without, self.shot(what)) > 5000 else f"{what}: its key changes nothing on the screen")

    # Is all well?

    def mark(self):
        """What is in the journal by now has been looked at."""
        self.since = self.run("journalctl -n 0 --show-cursor | sed -n 's/^-- cursor: //p'").strip()

    def journal(self, options):
        after = f"--after-cursor={shlex.quote(self.since)}" if self.since else ""
        return [line for line in self.run(f"journalctl -b --no-pager -o short-precise {after} {options}", check=False).splitlines()
                if not NOISE.search(line) and not line.startswith("-- ")]

    def well(self, when, besides="^$"):
        """Nothing failed, and the shell and Hyprland have nothing to complain of. besides: what may have crashed."""
        self.check(f"{when}: no failed units", self.run("systemctl --failed --no-legend --plain", check=False))
        self.check(f"{when}: none of the person's units failed", self.me("systemctl --user --failed --no-legend --plain", check=False))
        self.check(f"{when}: nothing crashed", self.run(f"coredumpctl list --no-legend --no-pager 2>/dev/null | grep -vE {shlex.quote(besides)}", check=False))
        shell = self.journal("-t nova-shell -p warning")
        self.text(f"shell-{when}.txt".replace(" ", "-"), "\n".join(shell))
        # A runner has no graphics card for the small live pictures of windows.
        errors = [line for line in self.journal("-t nova-shell -p err") if "Failed to find render device" not in line]
        self.check(f"{when}: no errors from the shell", "\n".join(errors + [line for line in shell if CODE.search(line)]))
        if self.ok(f"pgrep -u {USER} -x Hyprland"):
            errors = self.me("hyprctl configerrors", check=False).strip()
            self.check(f"{when}: Hyprland takes the whole configuration", "" if errors in ("", "no errors") else errors)
            log = self.me("cat $XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log", check=False)
            self.text(f"hyprland-{when}.txt".replace(" ", "-"), log)
            self.check(f"{when}: no errors from Hyprland", "\n".join(line for line in log.splitlines() if re.match(r"\W*(ERR|CRIT)", line) and not HYPRLAND_NOISE.search(line)))
        self.mark()

    def renewed(self, before, after):
        """The packages CachyOS had a newer version of meanwhile, which came along with Nova or its
        update, and whether a file is theirs alone and as they brought it, both by pacman's word."""
        packages = {name for name, version in after["versions"].items() if before["versions"].get(name, version) != version}
        said = self.run(f"LC_ALL=C pacman -Qkk {' '.join(sorted(packages))} 2>&1", 300, check=False) if packages else ""
        altered = set(re.findall(r"^(?:warning|backup file): [^:]+: (/.*) \([^()]*\)$", said, re.M))

        def theirs(path):
            owners = {*before["owners"].get(path, ()), *after["owners"].get(path, ())}
            return bool(owners) and owners <= packages and path not in altered
        return sorted(packages), theirs

    def compare(self, what, before, after, kept=(), includes=False):
        """Two states of the whole computer. includes: a line that names a file
        which is there only while Nova runs may have come to a file."""
        lives = LIVES + HOME_LIVES + [(re.compile(pattern), "Nova's to keep") for pattern in kept]
        packages, theirs = self.renewed(before, after)
        changed, details, fine = {}, [f"renewed {name}   {before['versions'][name]} => {after['versions'][name]}" for name in packages], []
        old, new = before["files"], after["files"]
        for path in sorted(old.keys() | new.keys()):
            if old.get(path) == new.get(path) or any(rule.search(path) for rule, _ in lives) or theirs(path):
                continue
            said = [state["texts"].get(path, "").split() for state in (before, after)]
            if all(said) and said[0] == said[1]:
                continue  # Plasma writes gtk.css now with an empty line, now without
            about = f"{'new    ' if path not in old else 'gone   ' if path not in new else 'changed'} {path}"
            said = [state["texts"].get(path, "").splitlines() for state in (before, after)]
            lines = [line for line in difflib.unified_diff(*said, lineterm="", n=0) if not re.match(r"---|\+\+\+|@@", line)]
            live = [bool(re.match(r"\+.*/run/user/\d+/nova/look/", line)) for line in lines]
            if includes and any(live) and (all(live) or path not in old and "nova" in path.rsplit("/", 1)[1]):
                fine.append(path)
            else:
                changed[path] = about
            details.append(about + (f"   {old[path]} => {new[path]}" if path in old and path in new else "") + "".join("\n        " + line for line in lines[:60]))
        # A folder made for such a file.
        changed = [about for path, about in changed.items() if path in old or not any(file.startswith(path + "/") for file in fine)]
        self.text(f"files {what}.txt".replace(" ", "-"), "\n".join(details))
        self.check(f"{what}: every file as it was", "\n".join(changed))
        for part in ("packages", "asked for", "keys"):
            self.check(f"{what}: {part}", "\n".join([f"new   {name}" for name in sorted(set(after[part]) - set(before[part]))]
                                                  + [f"gone  {name}" for name in sorted(set(before[part]) - set(after[part]))]))
        self.check(f"{what}: units", "\n".join(f"{name}: {before['units'].get(name)} => {after['units'].get(name)}"
                                               for name in sorted(before["units"].keys() | after["units"].keys())
                                               if before["units"].get(name) != after["units"].get(name)))

    def nothing_of_nova(self, desktop, before, after):
        """Another desktop's session, as it was before Nova came."""
        # Folders of its own in /run/user last as long as those services.
        for part in ("programs", "units", "bus", "runtime"):
            self.check(f"{desktop}: nothing of Nova's among the {part}", "\n".join(
                name for name in after[part] if NOVA_RUNS.search(name) and not (part == "runtime" and name in ("nova", "quickshell"))))
        self.check(f"{desktop}: nothing of Nova's for other people's apps", self.run(
            "cd /run/user/1000; ls -d nova/look nova/sign-ins/* systemd/user/*/nova-* 2>/dev/null", check=False))
        for part in ("environment", "manager"):
            old, new = before[part], after[part]
            odd = [f"{name}: {old.get(name)} => {new.get(name)}" for name in sorted(old.keys() | new.keys())
                   if old.get(name) != new.get(name) and not OWN.match(name)]
            self.check(f"{desktop}: the same {part}", "\n".join(odd))
        for part in ("fonts", "default apps", "default terminal"):
            self.check(f"{desktop}: the same {part}", "\n".join(f"{name}: {before[part][name]} => {after[part][name]}" for name in before[part] if before[part][name] != after[part][name]))
        self.check(f"{desktop}: nothing runs that Nova started", "\n".join(name for name in after["started by"]["nova"] if name not in LASTING))
        self.check(f"{desktop}: nothing of Nova's in the menu", "\n".join(name for name in after["menu"] if NOVA_RUNS.search(name)))
        more = [f"in the menu: {name}" for name in after["menu"] if name not in before["menu"]] + [f"new   {name}" for name in after["programs"] if name not in before["programs"]] + [f"gone  {name}" for name in before["programs"] if name not in after["programs"]]
        self.text(f"programs in {desktop}.txt".replace(" ", "-"), "\n".join(more))

    def nothing_of_the_other(self, desktop, alone, after):
        """Nova's session, as it is where no other desktop ran before it."""
        for part in ("environment", "manager"):
            old, new = alone[part], after[part]
            self.check(f"Nova after {desktop}: the same {part}", "\n".join(
                f"{name}: {old.get(name)} => {new.get(name)}" for name in sorted(old.keys() | new.keys())
                if old.get(name) != new.get(name) and not OWN.match(name)))
        self.check(f"Nova after {desktop}: nothing runs that it started", "\n".join(sorted(
            f"{name}, started by {other}" for other, names in after["started by"].items() if other != "nova" for name in names if name not in LASTING)))

    # The report

    def bad(self):
        return [what for what, problem, _ in self.results if problem]

    def report(self):
        """A page of its own for this test, with everything it saw."""
        rows = "".join(f"<li class={'bad' if problem else 'good'}>{html.escape(what)}{'<pre>' + html.escape(problem[:20000]) + '</pre>' if problem else ''}"
                       + "".join(f"<pre>known: {html.escape(line)}</pre>" for line in known) + "</li>" for what, problem, known in self.results)
        pictures = "".join(f"<figure><a href='shots/{file.name}'><img loading=lazy src='shots/{file.name}'></a><figcaption>{file.stem[3:].replace('-', ' ')}</figcaption></figure>"
                           for file in sorted(self.shots.glob("*.png")))
        (self.work / "index.html").write_text(
            "<!doctype html><meta charset=utf-8><title>" + self.test + "</title><style>body{font:15px system-ui;background:#15161c;color:#ddd;margin:2rem}"
            "img{width:100%;border-radius:6px;display:block}main{display:grid;grid-template-columns:repeat(auto-fill,minmax(420px,1fr));gap:1.2rem}"
            "figure{margin:0}figcaption{padding:.4rem 0}.bad{color:#ff8a80}.good{color:#9ccc9c}pre{color:#ccc;max-height:20rem;overflow:auto;font-size:12px}a{color:#8ab4f8}</style>"
            f"<h1>{self.test}</h1><details {'open' if self.bad() else ''}><summary>{len(self.results) - len(self.bad())} of {len(self.results)} hold</summary><ul>{rows}</ul></details><main>{pictures}</main>")
        (self.work / "result.json").write_text(json.dumps({"test": self.test, "checks": self.results}))


# Kept of every test, to read why something did not hold.
LAST_WORDS = {
    "journal": "journalctl --no-pager -o short-precise -n 40000",
    "crashes": "coredumpctl list --json=short 2>/dev/null | jq -r '.[].pid' | sort -u | tail -n 30 | xargs -rn 1 coredumpctl info --no-pager 2>/dev/null",
    "install": "cat /var/log/nova-install.log",
    "pacman": "tail -n 4000 /var/log/pacman.log",
    "boot": "cat /boot/limine.conf; ls -lR /boot; ls /usr/lib/modules /etc/mkinitcpio.d /etc/pacman.d/hooks",
    "processes": "ps axfo user,pid,stat,args; loginctl; systemctl --failed --no-pager",
    "hyprland": "tail -n +1 /run/user/*/hypr/*/hyprland.log",
    "quickshell": "tail -n +1 /run/user/*/quickshell/by-id/*/log.log",
}


def run(test, steps, base, packages, out):
    vm = Computer(test, base, out)
    shutil.copytree(packages, vm.share / "packages")
    begun = time.time()
    try:
        vm.boot()
        vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
        steps(vm)
    except Exception as error:
        vm.check("the test reaches its end", f"{type(error).__name__}: {error}")
        try:
            vm.shot("where it stopped", still=False)
        except Exception as more:
            say(f"and then: {more}")
    finally:
        for name, command in LAST_WORDS.items():
            try:
                vm.text(name + ".txt", vm.run(command, check=False))
            except Exception as more:
                say(f"and then: {more}")
                break
        vm.pull_the_plug()
        vm.report()
        shutil.rmtree(vm.share, ignore_errors=True)
    say(f"{test}: {time.time() - begun:.0f} s")
    sys.exit(1 if vm.bad() else 0)
