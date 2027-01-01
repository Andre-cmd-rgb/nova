"""Screens that come and go, as docks and cables have it."""
import time

from desktop import wait

from . import PANELS, SCALES, SIZES, cable, check_screens, close_all, plug, scenario, unplug, unplug_all


@scenario("screens plugged and unplugged, with menus open", grows=45)
def plugging(desk, trial):
    for turn in trial.rounds(200, 150):
        name = f"SOAK-{turn % 4}"
        plug(desk, name, trial.random.choice(SIZES), trial.random.choice(SCALES))
        desk.ipc("shell", "toggle", *trial.random.choice(PANELS))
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


@scenario("every scale, with a panel open")
def scales(desk, trial):
    plug(desk, "SOAK-1", "1920x1200", 1)
    for turn, scale in enumerate([*SCALES, 0.8, 1.333333, 3, 1]):
        plugin, payload = PANELS[turn % len(PANELS)]
        desk.hypr(f"/eval hl.monitor({{ output = \"SOAK-1\", mode = \"1920x1200@60\", position = \"auto\", scale = {scale} }})")
        desk.ipc("shell", "summon", plugin, payload)
        check_screens(desk, trial)
        time.sleep(0.6)
        trial.picture(desk, f"scale-{scale:g}")
        desk.ipc("shell", "hide", plugin)
    unplug_all(desk)


@scenario("the only screen pulled out and put back")
def only(desk, trial):
    for turn in trial.rounds(25, 60):
        plugin, payload = trial.random.choice(PANELS)
        desk.ipc("shell", "summon", plugin, payload)
        cable(False)
        gone = wait(lambda: not any(s["name"].startswith("Virtual") for s in desk.screens()), 5)
        trial.check(gone, "the screen did not go")
        trial.check(desk.ipc("shell", "ping") == "ok", "the shell does not answer with no screen")
        time.sleep(trial.random.choice([0, 0.1, 0.8]))
        cable(True)
        trial.check(wait(lambda: any(s["name"].startswith("Virtual") for s in desk.screens()), 5), "the screen did not come back")
        desk.ipc("shell", "hide", plugin)
    check_screens(desk, trial)
    trial.picture(desk, "back")
