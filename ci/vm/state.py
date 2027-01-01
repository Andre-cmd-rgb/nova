# Runs in the virtual machine as root: what the computer is like, as JSON, to
# be compared with what it was before Nova.
#
#   state.py computer    every file that somebody put there, the packages, the units
#   state.py session     what runs for the person, and with which environment;
#                        their fonts, default apps and menu in it
import glob
import hashlib
import json
import os
import pwd
import re
import stat
import subprocess
import sys

USER = pwd.getpwuid(1000)
# What changes on a computer nobody touches: caches, logs, snapshots, and the
# package database, whose word is taken from pacman below.
ALIVE = {
    "/proc", "/sys", "/dev", "/run", "/tmp", "/var/tmp", "/var/log", "/.snapshots", "/home/.snapshots",
    "/var/lib/pacman", "/var/lib/systemd", "/etc/pacman.d/gnupg", "/var/lib/NetworkManager", "/var/lib/upower",
    "/var/lib/dhcpcd", "/var/lib/AccountsService", "/var/lib/colord", "/var/lib/power-profiles-daemon",
}

# What a program's environment says of the desktop that started it.
OF = {
    "nova": re.compile(rb"(^|\0)(NOVA_|DCONF_PROFILE=|XDG_CURRENT_DESKTOP=Nova)|/nova(/|:|\0|$)"),
    "plasma": re.compile(rb"(^|\0)(KDE_FULL_SESSION|KDE_SESSION_|XDG_CURRENT_DESKTOP=KDE)|/kdedefaults"),
    "gnome": re.compile(rb"(^|\0)(GNOME_SETUP_DISPLAY|GNOME_SHELL_SESSION_MODE|XDG_CURRENT_DESKTOP=GNOME)"),
}
TYPES = """inode/directory text/plain text/html application/pdf application/zip application/x-shellscript application/json
image/png image/jpeg image/svg+xml image/webp image/gif video/mp4 video/x-matroska audio/mpeg audio/flac
x-scheme-handler/http x-scheme-handler/https x-scheme-handler/mailto x-scheme-handler/file x-scheme-handler/terminal x-scheme-handler/appstream""".split()


def run(*args, user=False, env=None):
    extra = {}
    if user:
        runtime = f"/run/user/{USER.pw_uid}"
        extra = {"user": USER.pw_uid, "group": USER.pw_gid, "extra_groups": [], "env": env or {
            "PATH": "/usr/bin", "HOME": USER.pw_dir, "XDG_RUNTIME_DIR": runtime, "DBUS_SESSION_BUS_ADDRESS": f"unix:path={runtime}/bus"}}
    return subprocess.run(args, capture_output=True, text=True, **extra).stdout


def describe(path):
    at = os.lstat(path)
    about = f"{stat.filemode(at.st_mode)} {at.st_uid}:{at.st_gid}"
    if stat.S_ISLNK(at.st_mode):
        return f"{about} -> {os.readlink(path)}"
    if not stat.S_ISREG(at.st_mode):
        return about
    if path.startswith("/usr/") or at.st_size > 50_000_000:
        return f"{about} {at.st_size}"
    with open(path, "rb") as file:
        return f"{about} {hashlib.sha256(file.read()).hexdigest()[:16]}"


def text(path):
    """What a small file of the person's says, so that a change can be read."""
    try:
        if not stat.S_ISREG(os.lstat(path).st_mode) or os.path.getsize(path) > 16384:
            return None
        with open(path, encoding="utf-8") as file:
            return file.read()
    except (OSError, UnicodeDecodeError):
        return None


def files():
    found, left = {}, ["/"]
    while left:
        for entry in os.scandir(left.pop()):
            if entry.path in ALIVE or entry.name.lstrip(".") == "cache":
                continue
            try:
                found[entry.path] = describe(entry.path)
                if entry.is_dir(follow_symlinks=False):
                    left.append(entry.path)
            except OSError:
                pass
    return found


def computer():
    units = [line.split()[:2] for scope in ("--system", "--global")
             for line in run("systemctl", scope, "list-unit-files", "--no-legend", "--no-pager").splitlines()]
    found = files()
    texts = {path: text(path) for path in found if path.startswith(USER.pw_dir + "/")}
    owners = {}
    for line in run("pacman", "-Ql").splitlines():
        package, path = line.split(" ", 1)
        owners.setdefault(path.rstrip("/"), []).append(package)
    return {
        "files": found,
        "texts": {path: said for path, said in texts.items() if said is not None},
        "packages": sorted(run("pacman", "-Qq").split()),
        "versions": dict(line.split() for line in run("pacman", "-Q").splitlines()),
        "owners": owners,
        "asked for": sorted(run("pacman", "-Qqe").split()),
        "units": {name: state for name, state in units if state != "transient"},
        "keys": sorted(line.split(":")[9] for line in run("pacman-key", "--list-keys", "--with-colons").splitlines() if line.startswith("fpr")),
    }


def menu(desktops):
    """The entries a menu shows in this desktop, by id."""
    shown = []
    for file in glob.glob("/usr/share/applications/*.desktop"):
        with open(file, encoding="utf-8", errors="replace") as text:
            head = text.read().split("\n[Desktop Action")[0]
        said = dict(line.split("=", 1) for line in head.splitlines() if "=" in line)
        only, never = (set(said.get(key, "").split(";")) - {""} for key in ("OnlyShowIn", "NotShowIn"))
        if "true" in (said.get("NoDisplay"), said.get("Hidden")) or only and not only & desktops or never & desktops:
            continue
        shown.append(os.path.basename(file))
    return sorted(shown)


def session():
    programs, environment, of = set(), {}, {name: set() for name in OF}
    for folder in glob.glob("/proc/[0-9]*"):
        try:
            if os.stat(folder).st_uid != USER.pw_uid:
                continue
            with open(folder + "/cmdline", "rb") as file:
                words = [word.decode(errors="replace") for word in file.read().split(b"\0") if word]
            name = os.path.basename(words[0].split()[0])
            if name in ("bash", "sh", "python3", "env") and len(words) > 1:
                name += " " + os.path.basename(words[1])
            programs.add(name)
            with open(folder + "/environ", "rb") as file:
                said = file.read()
            for desktop, marks in OF.items():
                if marks.search(said):
                    of[desktop].add(name)
            with open(folder + "/comm") as file:
                if file.read().strip() in ("plasmashell", "gnome-shell", "Hyprland", ".Hyprland-wrapp", "quickshell"):
                    environment = dict(pair.decode(errors="replace").split("=", 1) for pair in said.split(b"\0") if b"=" in pair)
        except (OSError, IndexError):
            pass
    units = [line.split()[0] for line in run("systemctl", "--user", "list-units", "--no-legend", "--plain", "--state=active", user=True).splitlines()]
    def asked(*args):
        return run(*args, user=True, env={**environment, "LC_ALL": "C.UTF-8", "LD_PRELOAD": ""}).strip()

    # The terminal that a program which wants one opens in, from a GNOME app or a menu.
    with open("/tmp/top.sh", "w") as file:
        file.write("echo $PPID >/tmp/terminal.pid; cp /proc/$PPID/comm /tmp/terminal\n")
    with open("/tmp/top.desktop", "w") as file:
        file.write("[Desktop Entry]\nType=Application\nName=Top\nTerminal=true\nExec=sh /tmp/top.sh\n")
    asked("sh", "-c", "rm -f /tmp/terminal; gio launch /tmp/top.desktop >/dev/null 2>&1 & for _ in $(seq 50); do [ ! -s /tmp/terminal ] || break; sleep 0.2; done; kill $(cat /tmp/terminal.pid)")

    return {
        "started by": {desktop: sorted(names) for desktop, names in of.items()},
        "fonts": {name: asked("fc-match", name) for name in ("sans", "serif", "monospace", "system-ui", "emoji")},
        "default terminal": {"a program in a terminal": asked("cat", "/tmp/terminal")},
        "default apps": {kind: asked("gio", "mime", kind).partition("\n")[0].rpartition(": ")[2] for kind in TYPES},
        "menu": menu(set(environment.get("XDG_CURRENT_DESKTOP", "").split(":"))),
        "programs": sorted(programs), "units": sorted(units), "environment": environment,
        "manager": dict(line.split("=", 1) for line in run("systemctl", "--user", "show-environment", user=True).splitlines() if "=" in line),
        "runtime": sorted(os.listdir(f"/run/user/{USER.pw_uid}")),
        "bus": sorted(line.split()[0] for line in run("busctl", "--user", "--acquired", "--no-legend", "list", user=True).splitlines() if not line.startswith(":")),
    }


json.dump({"computer": computer, "session": session}[sys.argv[1]](), sys.stdout)
