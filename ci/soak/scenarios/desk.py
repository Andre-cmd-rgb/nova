"""The person's own things: a full disk, broken settings, other languages,
large text, and everything opened and closed until it would wear out."""
import os
import time

from desktop import NAME, PERSON, run

from . import check_screens, close_all, in_time, open_each, panels, plug, scenario, unplug
from .failures import RELAUNCH, STAND_INS, all_gone, all_there, kill_shell
from .screens import GONE

HOME = PERSON.pw_dir
SETTINGS = HOME + "/.config/nova/shell.json"


def write(path, words):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.isdir(path):
        os.rmdir(path)
    with open(path, "wb") as file:
        file.write(words)
    run("chown", "-R", f"{NAME}:{NAME}", HOME + "/.config")


@scenario("everything closed with Escape", allow=GONE)
def escape(desk, trial):
    for plugin, payload in panels(desk):
        trial.check(desk.ipc("shell", "summon", plugin, payload) == "ok", f"{plugin} does not open")
        time.sleep(0.6)
        for _ in range(3):  # a search, a page and the window, one after the other
            desk.key("Escape")
            time.sleep(0.15)
        desk.ipc("shell", "hide", plugin)


@scenario("everything opened and closed 500 times, as chance has it", allow=GONE + STAND_INS, warm=True, login={}, prepare=all_there, restore=all_gone, grows=130)
def wear(desk, trial):
    """While notifications and screens come and go, the lock is looked at, and
    the settings change."""
    pages = ["wifi", "bluetooth", "sound", "displays", "battery", "theme", "keyboard", "about", "notifications", "updates", "nonsense"]
    with open("/usr/share/nova/default/shell.json", "rb") as file:
        good = file.read()
    took, slow, open_ones = [], [], panels(desk)
    for turn in trial.rounds(500, 200):
        plugin, payload = trial.random.choice(open_ones)
        if plugin == "nova.settings":
            payload = f'{{"page":"{trial.random.choice(pages)}"}}'
        verb = trial.random.choice(["toggle", "toggle", "summon", "hide"])
        desk.ipc("shell", verb, plugin, *([] if verb == "hide" else [payload]))
        took.append(desk.took)
        if desk.took > 0.2:
            slow.append(f"{verb} {plugin} {desk.took * 1000:.0f} ms")
        chance = trial.random.random()
        if chance < 0.1:
            desk.person("notify-send", f"Notification {turn}")
        elif chance < 0.15:
            desk.type("so", enter=False)
            desk.key("Escape")
        elif chance < 0.2:
            desk.ipc("lock", "preview")
            desk.ipc("lock", "hidePreview")
        elif chance < 0.25:
            plug(desk, "SOAK-1", "1920x1200", trial.random.choice([1, 1.5, 2]))
        elif chance < 0.3:
            unplug(desk, "SOAK-1")
        elif chance < 0.33:
            write(SETTINGS, good.replace(b"true", trial.random.choice([b"true", b"false"]), 1))
        time.sleep(trial.random.choice([0, 0, 0.05, 0.3]))
    unplug(desk, "SOAK-1")
    if os.path.exists(SETTINGS):
        os.remove(SETTINGS)
    trial.note(f"over 200 ms: {len(slow)} ({', '.join(slow[:6])})")
    in_time(trial, took, "to open or close something")
    close_all(desk)
    desk.ipc("notifications", "dismissAll")
    check_screens(desk, trial)
    trial.picture(desk, "after")


@scenario("settings that are garbage, empty, a folder, and never the same", allow=[r"shell\.json|JSON|parse|settings"])
def settings(desk, trial):
    with open("/usr/share/nova/default/shell.json", "rb") as file:
        good = file.read()
    for name, words in {"garbage": os.urandom(5000), "empty": b"", "half": good[:len(good) // 2], "other": b"[1, 2, 3]", "wrong": b'{"version": 1, "bar": {"layout": {"left": 7, "right": [null, {"id": 3}]}}, "plugins": "x", "idle": {"lock": "soon"}}',
                        "deep": b"[" * 100_000}.items():
        write(SETTINGS, words)
        time.sleep(1)
        check_screens(desk, trial)
        trial.picture(desk, name)
    for turn in trial.rounds(200, 25):
        write(SETTINGS, good.replace(b'"lock": 300', b'"lock": %d' % (300 + turn)) if turn % 3 else good[:turn * 7])
        time.sleep(0.1)
    os.remove(SETTINGS)
    os.mkdir(SETTINGS)
    time.sleep(1)
    check_screens(desk, trial)
    os.rmdir(SETTINGS)
    write(HOME + "/.config/nova/shell.toml", os.urandom(3000))
    time.sleep(1)
    os.remove(HOME + "/.config/nova/shell.toml")
    time.sleep(1)
    check_screens(desk, trial)
    trial.picture(desk, "good-again")


def small_disk(desk):
    run("mount", "-t", "tmpfs", "-o", f"size=40m,uid={PERSON.pw_uid},gid={PERSON.pw_gid},mode=700", "tmpfs", HOME)
    run("cp", "-rT", "/etc/skel", HOME)
    run("chown", "-R", f"{NAME}:{NAME}", HOME)


def fill():
    run("dd", "if=/dev/zero", f"of={HOME}/full", "bs=64k", user=PERSON.pw_uid)


def full_disk(desk):
    small_disk(desk)
    fill()


def read_only(desk):
    small_disk(desk)
    run("mount", "-o", "remount,ro", HOME)


def own_disk(desk):
    run("umount", "-l", HOME)


NO_SPACE = [r"No space left|Read-only file system|[Cc]ould not (write|save|create)|[Cc]annot|[Ff]ailed|Permission denied|not writ|disk"]


@scenario("a login on a full disk", allow=NO_SPACE, login={"home": False}, prepare=full_disk, restore=own_disk, grows=130)
def full(desk, trial):
    open_each(desk, trial)
    desk.person("notify-send", "On a full disk")
    desk.copy(b"text")
    desk.person("nova-capture-screenshot", "--fullscreen", timeout=10)
    time.sleep(1)
    trial.picture(desk, "desktop")
    close_all(desk)
    desk.person("pkill", "-x", "wl-copy")


@scenario("a disk that fills up, and a shell that starts on it", new_shell=True, allow=NO_SPACE + RELAUNCH, login={"home": False}, prepare=small_disk, restore=own_disk)
def fills(desk, trial):
    looked_so = desk.person("nova-theme", "current").stdout
    fill()
    desk.person("nova-theme", "set", "nord", timeout=60)
    time.sleep(2)
    trial.picture(desk, "another-theme")
    kill_shell(desk, trial)
    time.sleep(3)
    trial.picture(desk, "after")
    trial.note(f"the theme was {looked_so.strip()}, and is {desk.person('nova-theme', 'current').stdout.strip()}")
    open_each(desk)
    os.remove(HOME + "/full")
    done = desk.person("nova-theme", "set", "catppuccin", timeout=60)
    trial.check(done.returncode == 0, "no theme can be set once there is room again: " + done.stderr.strip()[-200:])


@scenario("a login with a home that cannot be written", allow=NO_SPACE, login={"home": False}, prepare=read_only, restore=own_disk, grows=130)
def readonly(desk, trial):
    open_each(desk, trial)
    time.sleep(1)
    trial.picture(desk, "desktop")
    close_all(desk)


def letters(desk):
    """A menu of plain words, as pixels, without the bar and its clock."""
    shot = "/tmp/soak-letters.ppm"
    desk.ipc("shell", "summon", "nova.menu", '{"menu":"system"}')
    time.sleep(1.5)
    desk.person("grim", "-g", "0,100 1024x600", "-t", "ppm", shot)
    desk.ipc("shell", "hide", "nova.menu")
    with open(shot, "rb") as file:
        return file.read()


ENGLISH = []


@scenario("in English")
def english(desk, trial):
    ENGLISH.append(letters(desk))
    fonts = {lang: desk.person("fc-match", "monospace", "family", env={"FC_LANG": lang}).stdout.strip() for lang in ("en", "ru", "ar", "he", "hi", "th", "ja", "ko", "zh-cn")}
    trial.note(f"monospace, by language: {fonts}")


@scenario("in German", login={"LANG": "de_DE.UTF-8"}, grows=130)
def german(desk, trial):
    open_each(desk, trial)


@scenario("in Arabic", login={"LANG": "ar_EG.UTF-8"}, grows=130)
def arabic(desk, trial):
    if ENGLISH:
        other = sum(abs(one - two) > 60 for one, two in zip(ENGLISH[0], letters(desk)))
        trial.check(other < 2000, f"the same words look another way than in English: {other} of the pixels' colours differ")
    open_each(desk, trial)


@scenario("with no language set, and text twice as large", login={"LANG": ""}, allow=[r"locale"], grows=130)
def large(desk, trial):
    desk.person("nova-display-text-size", "20")
    desk.person("gsettings", "set", "org.gnome.desktop.interface", "text-scaling-factor", "2.0")
    time.sleep(2)
    open_each(desk, trial)
