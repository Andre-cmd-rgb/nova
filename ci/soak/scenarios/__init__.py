"""How a scenario is written, and what several use."""
import json
import os
import time

from desktop import HERE, Broken, run, wait

NOTHING = lambda desk: None  # noqa: E731

# What opens over the desktop, and what it is called with.
PANELS = [
    ("nova.clock", "{}"), ("nova.weather", "{}"), ("nova.bluetooth", "{}"), ("nova.network", "{}"), ("nova.audio", "{}"),
    ("nova.power", "{}"), ("nova.menu", '{"menu":"root"}'), ("nova.menu", '{"menu":"apps"}'), ("nova.menu", '{"menu":"system"}'),
    ("nova.clipboard", "{}"), ("nova.emojis", "{}"), ("nova.calendar", "{}"), ("nova.calculator", "{}"), ("nova.store", "{}"),
    ("nova.settings", "{}"),
]
SCALES = [1, 1.25, 1.5, 1.6, 2]
SIZES = ["1280x800", "1920x1080", "1920x1200", "1080x1920", "2560x1440"]


def scenario(name, allow=(), new_shell=False, grows=30, login=None, prepare=NOTHING, restore=NOTHING):
    """Marks a function(desktop, trial) as a scenario. <allow>: patterns of
    lines that may be in the log. <new_shell>: the shell is meant to end and
    come back. <login>: what Desktop.login takes, for a login of its own,
    after prepare(desktop); restore(desktop) undoes that."""
    def mark(function):
        function.about = {"name": name, "allow": allow, "new_shell": new_shell, "grows": grows, "login": login,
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
    with open(real_screen(), "w") as file:
        file.write("on" if plugged else "off")
    run("udevadm", "trigger", "--action=change", "--subsystem-match=drm", "--settle")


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

    wait(lambda: not amiss(), 10, 0.2)
    for words in amiss():
        trial.check(False, words)


def paint(desk):
    """A desktop in colours nothing else has (eye.py's): the wallpaper cyan,
    and a window in magenta."""
    wall = desk.environment["HOME"] + "/cyan.png"
    desk.person("magick", "-size", "1920x1080", "xc:#00ffff", wall)
    desk.person("nova-theme", "bg", "set", wall)
    window = desk.start("/usr/lib/qt6/bin/qml", HERE + "/window.qml", env={"QT_QPA_PLATFORM": "wayland"})
    if not wait(lambda: '"soak"' in desk.hypr("j/clients") or "Soak" in desk.hypr("j/clients"), 15):
        raise Broken("the test's window did not open")
    time.sleep(1.5)
    return window


def close_all(desk):
    for plugin in sorted({plugin for plugin, _ in PANELS}):
        desk.ipc("shell", "hide", plugin)
