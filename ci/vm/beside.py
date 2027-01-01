"""Nova and another desktop on one computer, one after the other, time and again."""
import json
import subprocess
import time

from computer import PASSWORD, USER
from vm import Failed

LOG_OUT = {"Plasma": "busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout",
           "GNOME": "gnome-session-quit --logout --no-prompt"}
SITE = "http://localhost:8123"
SIGNAL = f"/home/{USER}/.config/Signal/config.json"


def enter(vm, session):
    """Logs in to it straight from the login screen, as somebody in a hurry does."""
    vm.choose(session)
    vm.log_in(session)
    time.sleep(5)
    vm.still(20)


def visit(vm, how, page):
    """Opens a page of the website with no browser open, and closes it again: whether the site knew the person."""
    vm.me(f"setsid {how} {SITE}/{page} >/tmp/browser.log 2>&1 &")
    vm.wait(f"grep -q '^/{page} ' /tmp/website.log", 60, f"{page} in a browser")
    time.sleep(3)
    known = vm.run(f"grep '^/{page} ' /tmp/website.log").split()[1]
    close(vm, "chromium")
    return "" if known == "known" else f"{how}: the website no longer knows the person"


def close(vm, program):
    """Ends the program as a log-out does: its first process, which writes down what it has and ends the others."""
    running = f"pgrep -u {USER} -f '/{program}( |$)'"
    vm.run(f"kill $({running} -o); for _ in $(seq 50); do {running} >/dev/null || exit 0; sleep 0.2; done; kill -KILL $({running})", check=False)


def signal(vm, how, where):
    """Starts Signal, which will not open once another password store has its key."""
    vm.me(f"setsid {how} >/tmp/signal.log 2>&1 &")
    vm.wait(f"jq -e .safeStorageBackend {SIGNAL}", 60, "Signal's settings")
    time.sleep(8)
    vm.shot(f"Signal in {where}")
    refused = vm.run("grep -a 'safeStorage backend' /tmp/signal.log", check=False)
    close(vm, "signal-desktop")
    store = json.loads(vm.run(f"cat {SIGNAL}"))["safeStorageBackend"]
    vm.check(f"Signal opens in {where}", refused and f"{refused} (its store is {store})")


def both(vm):
    """Plasma and Nova five times over, with a browser and Signal signed in in the one and used in the other."""
    vm.run("pacman -Syu --noconfirm chromium signal-desktop", 900)
    vm.choose("plasma")
    vm.reboot()
    enter(vm, "plasma")
    alone = vm.state("session")
    vm.me("for kind in http https; do gio mime x-scheme-handler/$kind chromium.desktop; done")
    alone["default apps"].update({f"x-scheme-handler/{kind}": "chromium.desktop" for kind in ("http", "https")})
    vm.run("systemd-run --quiet --unit=website python3 /run/vm/website.py")
    visit(vm, "gio launch /usr/share/applications/chromium.desktop", "sign-in")
    vm.check("a browser keeps a sign-in in Plasma", visit(vm, "gio launch /usr/share/applications/chromium.desktop", "before"))
    signal(vm, "gio launch /usr/share/applications/signal.desktop", "Plasma")
    vm.log_out(LOG_OUT["Plasma"])

    vm.install(picture=False)
    vm.choose("nova")
    vm.reboot()
    vm.run("systemd-run --quiet --unit=website python3 /run/vm/website.py")
    enter(vm, "nova")
    first = vm.state("session")
    vm.log_out()
    enter(vm, "plasma")
    vm.nothing_of_nova("Plasma 1", alone, vm.state("session"))
    vm.log_out(LOG_OUT["Plasma"])

    ways = [("the menu", "nova-launch -- chromium.desktop"), ("a link in another app", "xdg-open"), ("a terminal", "chromium"), ("a login", None)]
    for number, (way, how) in enumerate(ways, 2):
        if not how:
            autostart(vm, f"chromium {SITE}/login")
        enter(vm, "nova")
        if how:
            vm.check(f"the sign-in of Plasma's browser, opened from {way} in Nova", visit(vm, how, f"nova-{number}"))
        else:
            vm.check(f"the sign-in of Plasma's browser, opened by {way} to Nova", started(vm))
        if number in (2, 5):
            signal(vm, "nova-launch -- signal.desktop", f"Nova {number}")
        vm.nothing_of_the_other(f"Plasma {number - 1}", first, vm.state("session"))
        vm.well(f"Nova {number}")
        vm.log_out()
        enter(vm, "plasma")
        vm.shot(f"Plasma {number}")
        vm.nothing_of_nova(f"Plasma {number}", alone, vm.state("session"))
        vm.check(f"the sign-in back in Plasma {number}", visit(vm, "gio launch /usr/share/applications/chromium.desktop", f"plasma-{number}") if how else started(vm))
        vm.log_out(LOG_OUT["Plasma"])
    autostart(vm, None)

    # The other way round.
    vm.run(f"rm -rf {SIGNAL.rpartition('/')[0]} /home/{USER}/.config/chromium")
    enter(vm, "nova")
    visit(vm, "nova-launch -- chromium.desktop", "sign-in")
    signal(vm, "nova-launch -- signal.desktop", "Nova, set up there")
    vm.log_out()
    enter(vm, "plasma")
    signal(vm, "gio launch /usr/share/applications/signal.desktop", "Plasma, set up in Nova")
    vm.check("a sign-in made in Nova holds in Plasma", visit(vm, "gio launch /usr/share/applications/chromium.desktop", "after"))

    still_open(vm)


def flatpak(vm):
    """TEMPORARY: Chrome from Flathub, as on a real computer with KDE."""
    vm.run("pacman -Syu --noconfirm flatpak && flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo", 900)
    vm.run("flatpak install -y --noninteractive flathub com.google.Chrome >/tmp/flatpak.log 2>&1 || { tail -n 20 /tmp/flatpak.log; exit 1; }", 1200)
    config = f"/home/{USER}/.var/app/com.google.Chrome/config/google-chrome"
    vm.run(f"runuser -u {USER} -- sh -c 'mkdir -p {config} && touch \"{config}/First Run\"'")
    vm.choose("plasma")
    vm.reboot()

    def site():
        vm.run("systemd-run --quiet --unit=website python3 /run/vm/website.py")

    def look(how, page):
        vm.me(f"setsid {how} {SITE}/{page} >/tmp/browser.log 2>&1 &")
        vm.wait(f"grep -q '^/{page} ' /tmp/website.log", 90, f"{page} in Chrome")
        time.sleep(4)
        known = vm.run(f"grep '^/{page} ' /tmp/website.log").split()[1]
        options = vm.run(f"tr '\\0' ' ' </proc/$(pgrep -u {USER} -f '^/app/extra/chrome ' -o)/cmdline", check=False)
        vm.shot(f"Chrome {page}", still=False)
        vm.run(f"p=$(pgrep -u {USER} -f '^/app/extra/chrome ' -o); kill $p; for _ in $(seq 75); do [ -e /proc/$p ] || break; sleep 0.2; done; sleep 1; pkill -KILL -u {USER} -f '^/app/extra/chrome '", check=False)
        seals = vm.run(f"cp $(find '{config}/Default' -name Cookies | head -n 1) /tmp/cookies && python3 -c \"import sqlite3; print([(n, bytes(v[:3])) for n, v in sqlite3.connect('/tmp/cookies').execute('select name, encrypted_value from cookies where name=\\\"person\\\"')])\"", check=False)
        state = vm.run(f"jq -c '.os_crypt' '{config}/Local State'", check=False)
        print(f"{page}: {known}; sealed {seals.strip()}; {state.strip()[:200]}; store: {[word for word in options.split() if 'password-store' in word]}; {vm.run('grep -iE crypt\\|wallet\\|secret /tmp/browser.log | head -n 5', check=False).strip()}", flush=True)
        return "" if known == "known" else "the website no longer knows the person"

    site()
    enter(vm, "plasma")
    vm.me("for kind in http https; do gio mime x-scheme-handler/$kind com.google.Chrome.desktop; done")
    menu = "gio launch /var/lib/flatpak/exports/share/applications/com.google.Chrome.desktop"
    look(menu, "sign-in")
    vm.check("Chrome keeps a sign-in in Plasma", look(menu, "plasma-1"))
    vm.log_out(LOG_OUT["Plasma"])
    vm.install(picture=False)
    vm.choose("nova")
    vm.reboot()
    site()
    enter(vm, "nova")
    vm.check("Chrome's sign-in from the menu in Nova", look("nova-launch -- com.google.Chrome.desktop", "nova-menu"))
    vm.check("Chrome's sign-in from a link in Nova", look("xdg-open", "nova-link"))
    vm.log_out()
    enter(vm, "plasma")
    vm.check("Chrome's sign-in back in Plasma", look(menu, "plasma-2"))
    vm.log_out(LOG_OUT["Plasma"])
    enter(vm, "nova")
    vm.check("without the option: Chrome's sign-in in Nova", look("/usr/bin/flatpak run com.google.Chrome", "nova-plain"))
    vm.check("without the option: once more", look("/usr/bin/flatpak run com.google.Chrome", "nova-plain-2"))
    vm.log_out()
    enter(vm, "plasma")
    vm.check("without the option: back in Plasma", look(menu, "plasma-3"))
    vm.log_out(LOG_OUT["Plasma"])


def autostart(vm, command):
    """What the person's desktops start at each login."""
    file = f"/home/{USER}/.config/autostart/website.desktop"
    if command:
        vm.run(f"install -d -o {USER} -g {USER} {file.rpartition('/')[0]}; printf '[Desktop Entry]\\nType=Application\\nName=Website\\nExec=/usr/bin/{command}\\n' >{file}; chown {USER}: {file}")
    else:
        vm.run(f"rm {file}")


def started(vm):
    vm.wait("grep -q '^/login ' /tmp/website.log", 60, "the browser that starts at the login")
    time.sleep(3)
    known = vm.run("grep '^/login ' /tmp/website.log").split()[1]
    close(vm, "chromium")
    vm.run("sed -i '\\|^/login |d' /tmp/website.log")
    return "" if known == "known" else "the website no longer knows the person"


def still_open(vm):
    """Nova chosen while Plasma, started on another console, is still open."""
    vm.choose("nova")  # the login screen that comes next reads it
    vm.log_out(LOG_OUT["Plasma"])
    vm.console("startplasma-wayland", number=5)
    vm.wait(f"pgrep -u {USER} -x plasmashell", 60, "Plasma on a console")
    time.sleep(8)
    vm.shot("Plasma on another screen")
    for _ in range(5):
        vm.key("ctrl+alt+f1", 2)
        if vm.ok("grep -qx tty1 /sys/class/tty/tty0/active"):
            break
    vm.still(20)
    vm.type(PASSWORD + "\n")
    time.sleep(12)  # the login screen leaves its picture on the screen, and is gone after 5
    picture = vm.shot("Nova chosen meanwhile", still=False)
    vm.check("Plasma is left alone", "" if vm.ok(f"pgrep -u {USER} -x kwin_wayland && pgrep -u {USER} -x plasmashell") else "it was ended")
    said = vm.run("cat /dev/vcs$(sed s/tty// /sys/class/tty/tty0/active) | tr -d '\\0'", check=False)
    vm.check("Nova says why it does not start", "" if "still logged in to KDE Plasma" in said else f"the screen says: {said.strip()[:300]!r}")
    light = float(subprocess.run(["identify", "-format", "%[fx:mean]", picture], capture_output=True, text=True, check=True).stdout)
    vm.check("and it is the console that is seen", "" if light < 0.05 else f"the screen is {light:.0%} light")
    vm.key("enter")
    vm.wait("ps -eo etimes=,comm= | awk '$1 >= 2 && $2 ~ /^plasma-login-gr/ { up = 1 } END { exit !up }'", 40, "the login screen again")
    vm.log_out(LOG_OUT["Plasma"])


def gnome(vm):
    """GNOME put on a CachyOS with no desktop, as its own installer does."""
    vm.run("pacman -Syu --noconfirm gnome-shell gdm gnome-console gnome-control-center gnome-keyring nautilus sushi loupe "
           "gnome-text-editor xdg-desktop-portal-gnome xdg-user-dirs-gtk && systemctl enable gdm", 900)
    if not vm.ok("test -e /usr/share/wayland-sessions/gnome.desktop"):
        raise Failed("GNOME has no session")
