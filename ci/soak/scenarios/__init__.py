"""How a scenario is written, and what several use."""
import json
import os
import time

from desktop import HERE, SHELL, Broken, read, run, wait

NOTHING = lambda desk: None  # noqa: E731

# What opens over the desktop, and what it is called with.
PANELS = [
    ("nova.clock", "{}"), ("nova.weather", "{}"), ("nova.bluetooth", "{}"), ("nova.network", "{}"), ("nova.audio", "{}"),
    ("nova.power", "{}"), ("nova.menu", '{"menu":"root"}'), ("nova.menu", '{"menu":"apps"}'), ("nova.menu", '{"menu":"system"}'),
    ("nova.clipboard", "{}"), ("nova.emojis", "{}"), ("nova.calendar", "{}"), ("nova.calculator", "{}"), ("nova.store", "{}"),
    ("nova.settings", "{}"),
]
# The screen of a login that has no real one left.
ONLY = "SOAK-ONLY"
SCALES = [1, 1.25, 1.5, 1.6, 2]
SIZES = ["1280x800", "1920x1080", "1920x1200", "1080x1920", "2560x1440"]


def scenario(name, allow=(), new_shell=False, grows=45, warm=False, login=None, prepare=NOTHING, restore=NOTHING):
    """Marks a function(desktop, trial) as a scenario. <allow>: patterns of
    lines that may be in the log. <new_shell>: the shell is meant to end and
    come back. <grows>: the MB it may take and keep, a third more than it took
    at most in a dozen runs, as the same thing done twice differs by 50 (what
    leaks shows in the scenarios that repeat one thing and compare); <warm>:
    counted once everything was open once, as what is read then stays. <login>: what
    Desktop.login takes, for a login of its own, after prepare(desktop);
    restore(desktop) undoes that."""
    def mark(function):
        function.about = {"name": name, "allow": allow, "new_shell": new_shell, "grows": grows, "warm": warm, "login": login,
                          "prepare": prepare, "restore": restore}
        return function
    return mark


def real_screen():
    """The kernel's switch for the cable of the one real screen."""
    for name in sorted(os.listdir("/sys/class/drm")):
        if "vkms" in os.path.realpath(f"/sys/class/drm/{name}") and "-Virtual-" in name:
            return f"/sys/class/drm/{name}/status"
    raise Broken("no screen of vkms")


def cable(plugged):
    """Hyprland cannot bring a screen of vkms back (no renderer is found for
    its card): out once, it is out until the next login."""
    with open(real_screen(), "w") as file:
        file.write("detect" if plugged else "off")
    run("udevadm", "trigger", "--action=change", "--subsystem-match=drm", "--settle")


def cable_back(desk):
    cable(True)


def there(desk, name):
    return any(screen["name"] == name for screen in desk.screens())


def one_screen(desk):
    """The real screen pulled out for the rest of this login, which has
    another instead that plug() and unplug() bring back and take away."""
    plug(desk, ONLY, "1920x1200")
    cable(False)
    if not wait(lambda: [screen["name"] for screen in desk.screens()] == [ONLY], 5):
        raise Broken(f"screens {[screen['name'] for screen in desk.screens()]}, and not {ONLY} alone")
    time.sleep(1)


def plug(desk, name, size="1280x800", scale=1):
    desk.hypr(f"/eval hl.monitor({{ output = \"{name}\", mode = \"{size}@60\", position = \"auto\", scale = {scale} }})")
    return desk.hypr(f"/output create headless {name}")


def unplug(desk, name):
    return desk.hypr(f"/output remove {name}")


def unplug_all(desk):
    for screen in desk.screens():
        if screen["name"].startswith("SOAK"):
            unplug(desk, screen["name"])


def check_screens(desk, trial):
    """Every screen has one bar and one background."""
    def amiss():
        try:
            layers = json.loads(desk.hypr("j/layers"))
        except ValueError:
            return ["the compositor does not say what it shows"]
        wrong = []
        for screen in desk.screens():
            levels = layers.get(screen["name"], {}).get("levels", {})
            names = [surface["namespace"] for level in levels.values() for surface in level]
            for wanted in ("nova-bar", "nova-background"):
                if names.count(wanted) != 1:
                    wrong.append(f"{screen['name']} at scale {screen['scale']:g} has {names.count(wanted)} of {wanted}")
        return wrong

    until = time.monotonic() + 10
    while (wrong := amiss()) and time.monotonic() < until:
        time.sleep(0.2)
    for words in wrong:
        trial.check(False, words)


def stripes(desk):
    """A wallpaper in stripes of cyan and yellow."""
    wall = desk.environment["HOME"] + "/stripes.png"
    desk.person("magick", "(", "-size", "40x1080", "xc:#00ffff", "xc:#ffff00", "+append", "-write", "mpr:stripes", "+delete", ")",
                "-size", "1920x1080", "tile:mpr:stripes", wall)
    done = desk.person("nova-theme", "bg", "set", wall, timeout=60)
    if done.returncode:
        raise Broken("the wallpaper could not be set: " + done.stderr.strip()[-300:])


def paint(desk):
    """A desktop in colours nothing else has (eye.py's): the stripes, and on
    them a layer and a window in magenta."""
    stripes(desk)
    time.sleep(1.5)
    return magenta(desk)


def magenta(desk):
    painter = desk.start("quickshell", "-p", HERE + "/paint.qml")
    if not wait(lambda: '"Soak"' in desk.hypr("j/clients") and "soak-paint" in desk.hypr("j/layers"), 15):
        painter.terminate()
        raise Broken("the test's window did not open")
    time.sleep(1)
    return painter


def panels(desk):
    """Those of PANELS this Nova has; a widget's only while it is in the bar, and
    has something to show: this computer has no Bluetooth and no battery but
    those that stand in for them."""
    bar, found = read("/usr/share/nova/default/shell.json"), []
    for folder, _, files in os.walk(SHELL + "/plugins"):
        if "manifest.json" in files:
            about = json.loads(read(folder + "/manifest.json"))
            if {"panel", "overlay", "menu"} & set(about["kinds"]) or f'"{about["id"]}"' in bar:
                found.append(about["id"])
    return [panel for panel in PANELS if panel[0] in found and (desk.stand_ins or panel[0] not in ("nova.bluetooth", "nova.power"))]


def open_each(desk, trial=None):
    """Everything opened once; with a trial, looked at."""
    for plugin, payload in panels(desk):
        opened = desk.ipc("shell", "summon", plugin, payload) == "ok"
        time.sleep(1 if trial else 0.4)
        if trial:
            trial.check(opened, f"{plugin} does not open")
            trial.picture(desk, plugin + payload.replace('{"menu":"', "-").rstrip('"}').replace("{", ""))
        desk.ipc("shell", "hide", plugin)


def in_time(trial, took, what):
    """One answer of over 2 s, seen four times in some twenty thousand, may be
    the runner's: where the shell was meanwhile is in the notes (Desktop.ipc)."""
    slow = sorted(took, reverse=True)[:3]
    trial.note(f"the slowest {what}: {', '.join(f'{one:.1f}' for one in slow)} s")
    trial.check(slow[1] < 2 and slow[0] < 5, f"the shell took {slow[0]:.1f} and {slow[1]:.1f} s {what}")


def press(desk, name):
    """What Nova's key of that name does (ShellKeys.qml)."""
    desk.hypr(f"/dispatch hl.dsp.global(\"nova:{name}\")")


def close_all(desk):
    for plugin in sorted({plugin for plugin, _ in panels(desk)}):
        desk.ipc("shell", "hide", plugin)
