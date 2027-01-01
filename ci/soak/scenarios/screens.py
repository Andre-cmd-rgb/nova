"""Screens that come and go, as docks and cables have it."""
import time

from desktop import pss, wait

from . import ONLY, SCALES, SIZES, cable_back, check_screens, close_all, magenta, one_screen, panels, plug, scenario, there, unplug, unplug_all

# Quickshell's words for a screen gone before it had asked about it.
GONE = [r"Got removal for monitor", r"Layershell screen does not correspond to a real screen", r"no outputs - creating placeholder"]


@scenario("screens plugged and unplugged, with menus open", allow=GONE, warm=True, grows=45)
def plugging(desk, trial):
    open_ones = panels()
    for turn in trial.rounds(200, 150):
        name = f"SOAK-{turn % 4}"
        plug(desk, name, trial.random.choice(SIZES), trial.random.choice(SCALES))
        desk.ipc("shell", "toggle", *trial.random.choice(open_ones))
        trial.check(desk.took < 2, f"the shell took {desk.took:.1f} s to open a panel as a screen came")
        time.sleep(trial.random.choice([0, 0, 0.05, 0.2, 0.5]))
        unplug(desk, name)
        if turn % 50 == 20:
            plug(desk, "SOAK-LEFT", "1920x1200", 1.5)
            check_screens(desk, trial)
            trial.picture(desk, f"after-{turn}")
            unplug(desk, "SOAK-LEFT")
    close_all(desk)
    check_screens(desk, trial)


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


@scenario("the only screen pulled out and put back", allow=GONE, warm=True, login={}, restore=cable_back, grows=45)
def only(desk, trial):
    one_screen(desk)
    open_ones = panels()
    for turn in trial.rounds(40, 60):
        plugin, payload = trial.random.choice(open_ones)
        desk.ipc("shell", "summon", plugin, payload)
        unplug(desk, ONLY)
        trial.check(wait(lambda: not there(desk, ONLY), 5), "the screen did not go")
        trial.check(desk.ipc("shell", "ping") == "ok", "the shell does not answer with no screen")
        time.sleep(trial.random.choice([0, 0.1, 0.8]))
        plug(desk, ONLY, trial.random.choice(SIZES), trial.random.choice(SCALES))
        trial.check(wait(lambda: there(desk, ONLY), 5), "the screen did not come back")
        desk.ipc("shell", "hide", plugin)
    check_screens(desk, trial)
    trial.picture(desk, "back")
