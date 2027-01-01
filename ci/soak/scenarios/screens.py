"""Screens that come and go, as docks and cables have it."""
import os
import time

from desktop import heap, pss, wait

from . import ONLY, SCALES, SIZES, cable_back, check_screens, close_all, magenta, one_screen, panels, plug, scenario, stripes, there, unplug, unplug_all

# Quickshell's words for a screen gone before it had asked about it, and for
# what a window says of its screen until it has the next one.
GONE = [r"Got removal for monitor", r"attempted to use dangling screen object", r"Layershell screen does not correspond to a real screen", r"no outputs - creating placeholder"]


@scenario("screens plugged and unplugged, with menus open", allow=GONE, warm=True, grows=60)
def plugging(desk, trial):
    open_ones, took = panels(), []
    for turn in trial.rounds(200, 150):
        name = f"SOAK-{turn % 4}"
        plug(desk, name, trial.random.choice(SIZES), trial.random.choice(SCALES))
        desk.ipc("shell", "toggle", *trial.random.choice(open_ones))
        took.append(desk.took)
        time.sleep(trial.random.choice([0, 0, 0.05, 0.2, 0.5]))
        unplug(desk, name)
        if turn % 50 == 20:
            plug(desk, "SOAK-LEFT", "1920x1200", 1.5)
            check_screens(desk, trial)
            trial.picture(desk, f"after-{turn}")
            unplug(desk, "SOAK-LEFT")
    # One slow answer may be the runner's, which draws four screens without a GPU.
    slow = sorted(took, reverse=True)[:3]
    trial.note(f"the slowest to open a panel as a screen came: {', '.join(f'{one:.1f}' for one in slow)} s")
    trial.check(slow[1] < 2 and slow[0] < 5, f"the shell took {slow[0]:.1f} and {slow[1]:.1f} s to open a panel as a screen came")
    close_all(desk)
    check_screens(desk, trial)


@scenario("the wallpaper on a screen that comes", allow=GONE)
def wallpaper(desk, trial):
    shot = trial.folder + "/wallpaper.ppm"

    def drawn():
        """Whether the screen's lower half has anything but black."""
        desk.person("grim", "-o", "SOAK-1", "-s", "0.2", "-t", "ppm", shot)
        with open(shot, "rb") as file:
            pixels = file.read()[20:]
        return max(pixels[len(pixels) // 2:len(pixels) // 4 * 3]) > 20

    def comes(when):
        plug(desk, "SOAK-1", "1920x1200")
        began = time.monotonic()
        trial.check(wait(lambda: there(desk, "SOAK-1"), 5) and wait(drawn, 15, 0.1), f"no wallpaper after 15 s on a new screen {when}")
        trial.note(f"{when}: {time.monotonic() - began:.1f} s")
        trial.picture(desk, when.replace(" ", "-"))
        unplug(desk, "SOAK-1")
        time.sleep(1)

    comes("as the login leaves it")
    stripes(desk)
    comes("as the wallpaper changes")
    time.sleep(8)
    comes("well after the change")
    window = magenta(desk)
    window.terminate()
    window.wait()
    comes("after something covered it")
    stripes(desk)
    window = magenta(desk)
    window.terminate()
    window.wait()
    comes("after something covered the change")
    os.remove(shot)


@scenario("a screen plugged and unplugged, and nothing else", allow=GONE, grows=45)
def nothing_else(desk, trial):
    """What each costs the shell, beside a Quickshell with a window a screen."""
    plain = magenta(desk)
    for _ in range(3):
        plug(desk, "SOAK-1")
        time.sleep(0.5)
        unplug(desk, "SOAK-1")
        time.sleep(0.5)
    before, shell, slept = (pss(desk.shell()), pss(plain.pid)), desk.shell(), 0
    for done in trial.rounds(60, 75):
        plug(desk, "SOAK-1")
        time.sleep(0.45)
        unplug(desk, "SOAK-1")
        time.sleep(0.25)
        slept = done + 1
    time.sleep(5)
    trial.note(f"each screen cost the shell {(pss(shell) - before[0]) / slept:.1f} MB, and a bare Quickshell {(pss(plain.pid) - before[1]) / slept:.1f} MB")
    plain.terminate()
    plain.wait()


@scenario("every scale, with a panel open", warm=True, grows=45)
def scales(desk, trial):
    plug(desk, "SOAK-1", "1920x1200", 1)
    open_ones = panels()
    for turn, scale in enumerate([*SCALES, 0.8, 1.333333, 3, 1]):
        plugin, payload = open_ones[turn % len(open_ones)]
        desk.hypr(f"/eval hl.monitor({{ output = \"SOAK-1\", mode = \"1920x1200@60\", position = \"auto\", scale = {scale} }})")
        desk.ipc("shell", "summon", plugin, payload)
        check_screens(desk, trial)
        time.sleep(0.6)
        trial.picture(desk, f"scale-{scale:g}")
        desk.ipc("shell", "hide", plugin)
    unplug_all(desk)


@scenario("the only screen pulled out and put back", allow=GONE, warm=True, login={}, restore=cable_back, grows=130)
def only(desk, trial):
    open_ones, levels = panels(), []

    def level():
        """What the shell holds on the screen it began with: a larger one takes more."""
        unplug(desk, ONLY)
        plug(desk, ONLY, "1920x1200")
        trial.check(wait(lambda: there(desk, ONLY), 5), "the screen did not come back")
        desk.settle()
        used = heap(desk.shell(), give_back=True).get("allocated", 0)
        levels.append(used)
        trial.note(f"the shell is at {pss(desk.shell()):.0f} MB, with {used:.0f} in use")

    one_screen(desk)
    level()
    for turn in trial.rounds(40, 70):
        if turn == 20:
            level()
        plugin, payload = trial.random.choice(open_ones)
        desk.ipc("shell", "summon", plugin, payload)
        unplug(desk, ONLY)
        trial.check(wait(lambda: not there(desk, ONLY), 5), "the screen did not go")
        trial.check(desk.ipc("shell", "ping") == "ok", "the shell does not answer with no screen")
        time.sleep(trial.random.choice([0, 0.1, 0.8]))
        plug(desk, ONLY, trial.random.choice(SIZES), trial.random.choice(SCALES))
        trial.check(wait(lambda: there(desk, ONLY), 5), "the screen did not come back")
        desk.ipc("shell", "hide", plugin)
    level()
    # In use: what is held besides goes up and down by 100 MB and more.
    trial.check(0 < levels[-1] < levels[0] + 40, f"the last pulls cost the shell: {levels[0]:.0f} MB were in use, now {levels[-1]:.0f}")
    check_screens(desk, trial)
    trial.picture(desk, "back")
