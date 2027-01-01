"""Calls and screen sharing, as a person has them: a real browser on a page that
asks for the camera and the screen (call/index.html), and an app that shares
through the portal as OBS does (call/sharer.py), which tells what it was sent."""
import json
import subprocess
import time

from computer import USER
from first_hour import close_all, opened, windows
from scenes import put
from vm import Failed

HOME = f"/home/{USER}"
HERE = __import__("pathlib").Path(__file__).resolve().parent / "call"


def stage(vm, *more):
    if more:
        vm.run(f"pacman -S --noconfirm --needed {' '.join(more)}", 300)
    vm.run("modprobe vivid n_devs=1 node_types=0x1")
    for name in ("server.py", "index.html", "sharer.py"):
        put(vm, f"call/{name}", (HERE / name).read_text())
    put(vm, "call/clock.sh", "exec foot -T Timetable -a timetable sh -c 'while :; do printf \"\\r%s\" \"$(date +%T.%N)\"; sleep 0.1; done'\n")
    put(vm, ".config/chromium-flags.conf", "--disable-gpu\n--no-first-run\n--enable-logging=stderr\n")
    vm.run("""mkdir -p /etc/firefox/policies && echo '{"policies":{"SkipTermsOfUse":true,"OverrideFirstRunPage":"","DontCheckDefaultBrowser":true}}' >/etc/firefox/policies/policies.json""")
    for name in ("Recorder", "Meeting"):
        put(vm, f".local/share/applications/com.example.{name}.desktop", f"[Desktop Entry]\nType=Application\nName={name}\nExec=true\nIcon=camera-web\n")
    vm.run(f"chown -R {USER}:{USER} {HOME}")
    vm.run(f"systemd-run --quiet --uid={USER} --unit=call python3 {HOME}/call/server.py {HOME}/call/page.log")


def listen(vm):
    """What is said to the portals, kept to be read after."""
    vm.me("systemd-run --user --quiet --unit=listen sh -c 'busctl --user --json=short monitor org.freedesktop.portal.Desktop org.freedesktop.impl.portal.desktop.hyprland org.freedesktop.impl.portal.desktop.nova org.freedesktop.impl.portal.desktop.nova.sharing >~/portals.txt'", check=False)


def kept(vm):
    for name, command in {
        "portals": f"grep -aE 'ScreenCast|GlobalShortcuts|portal.Session|portal.Request|RemoteDesktop|Camera' {HOME}/portals.txt | grep -av '\"Get' | cut -c1-900",
        "page": f"cat {HOME}/call/page.log", "sharers": f"tail -n +1 {HOME}/call/*.said",
        "portal journal": "journalctl -b --no-pager -o short-precise _SYSTEMD_USER_UNIT=nova-portal-hyprland.service + _SYSTEMD_USER_UNIT=xdg-desktop-portal.service + _SYSTEMD_USER_UNIT=nova-sessiond.service",
    }.items():
        vm.text(f"{name}.txt", vm.run(command, check=False))


def clock(vm):
    vm.me("systemd-run --user --quiet --collect --unit=clock bash ~/call/clock.sh")
    opened(vm, "Timetable")
    time.sleep(1)


def sharer(vm, name, app="Recorder", **options):
    words = " ".join(f"{key.replace('_', '-')}={value}" for key, value in options.items())
    vm.me(f"systemctl --user reset-failed 2>/dev/null; systemd-run --user --quiet --unit='app-com.example.{app}@{name}.service' python3 {HOME}/call/sharer.py {HOME}/call/{name}.said {words}")
    time.sleep(2)


def heard(vm, name):
    return [json.loads(line) for line in vm.run(f"cat {HOME}/call/{name}.said", check=False).splitlines() if line.startswith("{")]


def flow(vm, name, seconds=4):
    """The pictures a second that arrive now."""
    before = len(heard(vm, name))
    time.sleep(seconds)
    counts = [line["frames"] for line in heard(vm, name)[before:] if line["what"] == "frames"]
    return sum(counts) / len(counts) if counts else 0


def got(vm, name, what):
    return [line for line in heard(vm, name) if line["what"] == what]


def seen(vm, name, title):
    """What the others in the call see, beside the pictures of the screen."""
    vm.text(f"shares {title}.txt", vm.run("cat /run/user/1000/nova/shares", check=False))
    vm.run(f"rm -f {HOME}/call/{name}.said.ppm; pkill -USR1 -f '[s]harer.py {HOME}/call/{name}.said'", check=False)
    if not vm.ok(f"for i in $(seq 30); do test -s {HOME}/call/{name}.said.ppm && break; sleep 0.1; done; cp {HOME}/call/{name}.said.ppm /run/vm/seen.ppm"):
        vm.check(f"{title}: something is seen", "nothing arrived")
        return None
    number = len(list(vm.shots.glob("*.png"))) + 1
    file = vm.shots / f"{number:02}-seen-{title.replace(' ', '-')}.png"
    subprocess.run(["convert", vm.share / "seen.ppm", file], check=True)
    return file


def end(vm, name):
    vm.run(f"pkill -f '[s]harer.py {HOME}/call/{name}.said'", check=False)
    time.sleep(1)


def yes(vm, pause=3, down=1):
    """Nova's card has nothing picked at first, and takes no answer before it has been seen."""
    time.sleep(1.3)
    for _ in range(down):
        vm.key("down", 0.3)
    vm.key("enter", pause)


def grey(file):
    """How bright a picture is, 0 to 1."""
    return float(subprocess.run(["convert", file, "-colorspace", "Gray", "-format", "%[fx:mean]", "info:"], capture_output=True, text=True, check=True).stdout)


# The app that shares

def whole_screen(vm):
    clock(vm)
    sharer(vm, "whole", persist=2, token=f"{HOME}/call/token")
    vm.shot("picker", still=False)
    vm.click_on("share it again")
    vm.shot("picker, to be shared again", still=False)
    yes(vm)
    vm.shot("whole screen shared", still=False)
    seen(vm, "whole", "whole screen")
    vm.check("the whole screen moves", "" if flow(vm, "whole") > 3 else str(heard(vm, "whole")[-3:]))
    vm.text("pw-dump.json", vm.me("pw-dump", check=False))
    vm.move(1821, 13)
    time.sleep(1.5)
    vm.shot("the light of a share pointed at", still=False)
    vm.move(900, 700)
    vm.me("notify-send -a Chat 'Mira' 'Are you free tonight?'")
    time.sleep(1)
    vm.shot("a message while sharing", still=False)
    vm.check("a message is held back while sharing", "it is shown" if vm.find("free tonight") else "")
    seen(vm, "whole", "a message while sharing")
    vm.press("Terminal", 2)
    vm.type("pkexec true\n")
    time.sleep(2)
    vm.type("lant")
    time.sleep(1)
    vm.shot("a password while sharing", still=False)
    file = seen(vm, "whole", "a password while sharing")
    vm.check("a password is not in the shared picture", "" if file and grey(file) < 0.02 else "the picture is not black")
    vm.key("escape", 1)
    file = seen(vm, "whole", "the password given up")
    vm.check("  and the picture comes back after it", "" if file and grey(file) > 0.03 else "it stays black")
    end(vm, "whole")
    vm.shot("the share ended", still=False)


def again(vm):
    """The same app once more, with what it was given to do so without asking."""
    sharer(vm, "again", persist=2, token=f"{HOME}/call/token")
    time.sleep(2)
    vm.shot("shared again")
    vm.check("the app may share again without asking", "" if got(vm, "again", "frames") else str(heard(vm, "again")))
    vm.key("escape")
    end(vm, "again")


def window(vm):
    clock(vm)
    sharer(vm, "window", types=2)
    vm.shot("picker for an app that takes windows", still=False)
    vm.click_on("Timetable")
    vm.shot("a window picked", still=False)
    yes(vm, down=0)
    vm.shot("a window shared", still=False)
    seen(vm, "window", "a window")
    rates = {"on its workspace": flow(vm, "window")}
    vm.key("super+3", 1)
    rates["on a workspace not shown"] = flow(vm, "window")
    seen(vm, "window", "a window on a workspace not shown")
    vm.key("super+1", 1)
    vm.press("Lock screen", 3)
    rates["while locked"] = flow(vm, "window")
    vm.shot("locked while sharing")
    vm.text("locked.txt", vm.me("hyprctl -j clients | jq '.[] | [.address, .title]'; hyprctl getprop title:Timetable no_screen_share; busctl --user call org.freedesktop.ScreenSaver /org/freedesktop/ScreenSaver org.freedesktop.ScreenSaver GetActive", check=False))
    veiled = seen(vm, "window", "a window while locked")
    vm.type("lantern\n")
    time.sleep(3)
    rates["unlocked"] = flow(vm, "window")
    opened_again = seen(vm, "window", "a window after the lock")
    vm.text("rates.txt", json.dumps(rates))
    vm.check("a shared window moves where it is not shown", "" if rates["on a workspace not shown"] > 3 else str(rates))
    vm.check("a shared window is not seen while locked", "" if veiled and grey(veiled) < 0.07 else "its picture is no darker")
    vm.check("  and is seen again after it", "" if opened_again and grey(opened_again) > 0.07 and rates["unlocked"] > 3 else str(rates))
    vm.run("pkill -x foot")
    time.sleep(4)
    vm.shot("the shared window closed")
    vm.check("the app learns that the window is gone", "" if got(vm, "window", "session closed") or got(vm, "window", "stream ended") else str(heard(vm, "window")[-2:]))
    end(vm, "window")


def locked(vm):
    clock(vm)
    sharer(vm, "locked", types=1)
    yes(vm)
    vm.press("Lock screen", 3)
    file = seen(vm, "locked", "the screen while locked")
    vm.text("rate-locked.txt", str(flow(vm, "locked")))
    vm.type("lantern\n")
    time.sleep(3)
    seen(vm, "locked", "the screen unlocked")
    vm.check("the share goes on after the lock", "" if file and flow(vm, "locked") > 3 else str(heard(vm, "locked")[-3:]))
    end(vm, "locked")


def unplugged(vm):
    vm.plug_screen(1280, 800)
    time.sleep(6)
    vm.me("hyprctl dispatch 'hl.dsp.focus({monitor = \"Virtual-1\"})'", check=False)
    sharer(vm, "second", types=1)
    vm.shot("picker with two screens")
    time.sleep(1.3)
    vm.key("down", 0.3)
    vm.key("down", 0.3)
    vm.shot("the second screen picked")
    yes(vm, down=0)
    vm.shot("the second screen shared", screen=1)
    seen(vm, "second", "the second screen")
    vm.unplug_screen()
    time.sleep(6)
    vm.shot("the shared screen unplugged")
    vm.check("the app learns that the screen is gone", "" if got(vm, "second", "session closed") or got(vm, "second", "stream ended") else str(heard(vm, "second")[-2:]))
    end(vm, "second")
    sharer(vm, "after", types=1)
    yes(vm)
    vm.check("a share after that works", "" if got(vm, "after", "frames") else str(heard(vm, "after")))
    end(vm, "after")


def region(vm):
    clock(vm)
    sharer(vm, "region")
    vm.click_on("Part of the")
    yes(vm, 1.5, down=0)
    vm.shot("drawing an area", still=False)
    vm.drag(300, 200, 900, 600)
    time.sleep(3)
    vm.shot("an area shared", still=False)
    seen(vm, "region", "an area")
    vm.check("an area moves", "" if flow(vm, "region") > 3 else str(heard(vm, "region")[-3:]))
    end(vm, "region")


def gives_up(vm):
    """An app that no longer wants it: its card goes."""
    before = vm.shot("before an app asks")
    sharer(vm, "gives-up", close_after=3)
    time.sleep(3)
    after = vm.shot("the app gave up")
    vm.check("the card of an app that gave up goes", "" if abs(grey(before) - grey(after)) < 0.02 else "it is still there")
    vm.key("escape", 1)
    end(vm, "gives-up")


def no(vm):
    """One app is told no; another asks."""
    sharer(vm, "no")
    time.sleep(1)
    vm.key("escape", 1)
    vm.check("escape is a no", "" if [line for line in heard(vm, "no") if line.get("answer")] else str(heard(vm, "no")))
    sharer(vm, "other", app="Meeting")
    vm.shot("another app asks after a no", still=False)
    yes(vm)
    vm.check("another app is not refused for it", "" if got(vm, "other", "frames") else str(heard(vm, "other")))
    end(vm, "other")


def stopped(vm):
    """By a click on the light in the bar."""
    sharer(vm, "stopped")
    yes(vm)
    vm.click(1821, 13)
    time.sleep(2)
    vm.shot("the light of a share clicked")
    vm.check("a click on the light stops the share", "" if got(vm, "stopped", "session closed") else str(heard(vm, "stopped")[-2:]))
    end(vm, "stopped")


def steps(vm, *each):
    for step in each:
        name = step.__name__.replace("_", " ")
        try:
            step(vm)
        except Exception as error:
            vm.shot(f"{name} stopped here", still=False)
            vm.check(f"{name}: a person gets through", f"{type(error).__name__}: {error}")
        vm.run("pkill -f '[s]harer.py'", check=False)
        vm.me("systemctl --user stop clock.service", check=False)
        close_all(vm)
        vm.well(f"after {name}")


def begin(vm, *packages):
    vm.install(picture=False)
    vm.reboot()
    vm.wait("curl -sfo /dev/null https://cachyos.org", 60, "a network")
    stage(vm, *packages)
    vm.log_in()
    listen(vm)
    close_all(vm)


def share(vm):
    begin(vm, "python-gobject", "gst-plugin-pipewire", "gst-plugins-base")
    try:
        steps(vm, whole_screen, again, window, locked, unplugged, region, gives_up, no, stopped)
    finally:
        kept(vm)


# The browsers

def page(vm, what=None):
    lines = [json.loads(line) for line in vm.run(f"cat {HOME}/call/page.log", check=False).splitlines() if line.startswith("{")]
    return [line for line in lines if line["what"] == what] if what else lines


def said(vm, what, timeout=12):
    """Until the page tells this."""
    end = time.time() + timeout
    while not page(vm, what):
        if time.time() > end:
            raise Failed(f"the page never said {what!r}: {page(vm)[-3:]}")
        time.sleep(0.4)


def pointed(vm, name):
    """What the lights in the bar say."""
    for x in (1813, 1785, 1757):
        vm.move(x, 13)
        time.sleep(1.2)
        vm.shot(f"{name}, the light at {x}", still=False)
    vm.move(900, 900)


def in_call(vm):
    vm.key("enter", 3)
    vm.shot("the browser asks for the camera")
    if vm.browser == "firefox":
        vm.key("alt+a", 2)
    else:
        vm.click_on("Allow while")
    said(vm, "In the call")
    time.sleep(3)
    vm.shot("in a call", still=False)
    pointed(vm, "in a call")
    vm.text("pw-dump-call.json", vm.me("pw-dump", check=False))
    vm.text("camera.txt", vm.run("cat /run/user/1000/nova/camera", check=False))


def asked(vm):
    """Until Nova's card is up."""
    vm.wait("/run/vm/as 'hyprctl -j layers' | grep -q nova-prompts", 15, "Nova's card")
    time.sleep(0.5)


def presents(vm, seconds):
    return vm.ok(f"for _ in $(seq {seconds * 5}); do grep -q '\"Presenting\"' {HOME}/call/page.log && exit 0; sleep 0.2; done; exit 1")


def present(vm, pick, name):
    """Presses Present, and picks it in the browser's own dialog, where it has one, and in Nova's."""
    vm.run(f": >{HOME}/call/page.log")
    vm.click_on("Present")
    time.sleep(3)
    vm.shot(f"{name}, what is asked first", still=False)
    if vm.browser == "firefox":
        vm.key("alt+a")
    else:
        vm.click_on("Entire Screen" if pick == "screen" else "Window")
    asked(vm)
    vm.shot(f"{name}, the card", still=False)
    if pick == "window":
        vm.click_on("Timetable")
        vm.shot(f"{name}, picked", still=False)
    yes(vm, 2, down=0 if pick == "window" else 1)
    vm.shot(f"{name}, after the card", still=False)
    if not presents(vm, 3):
        # Chromium's own dialog goes on with its Share, which no letters are read on.
        vm.click(727, 695)
        vm.shot(f"{name}, after the browser's own", still=False)
    said(vm, "Presenting")
    time.sleep(4)
    vm.shot(f"{name}, presenting", still=False)
    vm.check(f"{name}: Nova's card asks once", "it is there again" if vm.ok("/run/vm/as 'hyprctl -j layers' | grep -q nova-prompts") else "")
    sent = page(vm, "frames")[-2:]
    vm.check(f"{name}: the others get its pictures", "" if any(line["frames"] for line in sent) else str(sent))
    vm.text(f"shares {name}.txt", vm.run("cat /run/user/1000/nova/shares", check=False))


def present_screen(vm):
    clock(vm)
    vm.me("nova-hyprland-focus-app firefox || nova-hyprland-focus-app chromium", check=False)
    present(vm, "screen", "screen")
    pointed(vm, "presenting a screen")
    vm.text("pw-dump-present.json", vm.me("pw-dump", check=False))
    vm.click(1813, 13)
    time.sleep(2)
    vm.shot("presenting stopped from the bar", still=False)
    vm.check("the page learns that it was stopped from the bar", "" if page(vm, "video ended") else str(page(vm)[-2:]))


def present_window(vm):
    present(vm, "window", "window")
    vm.run("pkill -x foot")
    time.sleep(5)
    vm.shot("the presented window closed", still=False)
    vm.check("the page learns that the window is gone", "" if page(vm, "video ended") or page(vm, "video mute") else str(page(vm)[-2:]))


def call(browser):
    def run(vm):
        vm.browser = browser
        begin(vm, *(["chromium"] if browser == "chromium" else []))
        try:
            # It stays while the browser does.
            vm.me(f"setsid -f nova-launch -- {browser}.desktop http://localhost:8000/ >/dev/null 2>&1", check=False)
            opened(vm, "Call with Mira", 60)
            time.sleep(3)
            for step in (in_call, present_screen, present_window):
                name = step.__name__.replace("_", " ")
                try:
                    step(vm)
                except Exception as error:
                    vm.shot(f"{name} stopped here", still=False)
                    vm.check(f"{name}: a person gets through", f"{type(error).__name__}: {error}")
                    vm.key("escape", 0.5)
                    vm.key("escape", 0.5)
            vm.check("the windows at the end", "" if windows(vm) else "none")
            close_all(vm)
            vm.well("after the call")
        finally:
            kept(vm)
    return run
