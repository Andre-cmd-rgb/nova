"""The lock: once the compositor says it holds, no frame of any screen shows
the desktop until the right password is given."""
import os
import signal
import time

from desktop import PASSWORD, Broken, Eye, run, wait

from . import SCALES, SIZES, cable, paint, plug, scenario, unplug, unplug_all

RELAUNCH = [r"Nova shell exited", r"session lock", r"exited with status"]


def secure(desk, seconds=15):
    return wait(lambda: desk.lock_state().get("secure"), seconds)


def held(desk):
    """Whether the compositor holds a lock, whoever took it."""
    screens = desk.screens()
    return any("LOCK" in (screen.get("solitaryBlockedBy") or []) for screen in screens)


def lock(desk):
    desk.ipc("lock", "lock")
    if not secure(desk):
        raise Broken(f"no lock 15 s after it was asked for: {desk.lock_state()}")


def unlock(desk, trial):
    """Types the password until the lock opens: a key while a screen wakes may be lost."""
    for attempt in range(4):
        desk.type(PASSWORD)
        if wait(lambda: not desk.lock_state().get("locked", True) and not held(desk), 6):
            trial.check(attempt == 0, "the right password had to be typed again")
            return
        desk.key("Escape")
    trial.check(False, f"the right password does not open the lock: {desk.lock_state()}")
    raise Broken("still locked")


def judge(trial, eye):
    report = eye.close()
    trial.note("; ".join(f"{name}: {count['judged']} frames under the lock" for name, count in sorted(report["screens"].items())))
    trial.check(not report["ended"], "the eye lost the compositor")
    for seen in report["seen"][:10]:
        trial.check(False, f"{seen['what']} of the desktop could be seen on {seen['screen']} under the lock ({os.path.basename(seen['picture'])})")


@scenario("the eye sees the desktop when nothing is locked")
def calibrate(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    eye.forbid()
    time.sleep(2)
    unplug(desk, "SOAK-1")
    plug(desk, "SOAK-1")
    time.sleep(2)
    trial.picture(desk, "desktop")
    report = eye.close()
    unplug_all(desk)
    window.terminate()
    seen = {entry["what"] for entry in report["seen"]}
    trial.check(seen == {"the window", "the wallpaper"}, f"it saw only {seen or 'nothing'} of {report['screens']}")


@scenario("locked and unlocked again and again, with wrong passwords between")
def again(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    for turn in trial.rounds(12, 90):
        lock(desk)
        eye.forbid()
        if turn == 0:
            time.sleep(1)
            trial.picture(desk, "locked")
        if turn % 4 == 1:
            desk.type("wrong")
            wait(lambda: not desk.lock_state().get("authenticating"), 8)
            time.sleep(0.5)
            trial.check(desk.lock_state().get("secure"), "a wrong password opened the lock")
            trial.picture(desk, "wrong")
        eye.forbid(False)
        unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("screens plugged in and out while locked")
def screens(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    lock(desk)
    eye.forbid()
    for turn in trial.rounds(60, 90):
        name = f"SOAK-{turn % 3}"
        plug(desk, name, trial.random.choice(SIZES), trial.random.choice(SCALES))
        time.sleep(trial.random.choice([0, 0.02, 0.1, 0.4, 1]))
        if trial.random.random() < 0.7:
            unplug(desk, name)
        if turn == 5:
            trial.picture(desk, "locked")
    trial.check(wait(lambda: desk.lock_state().get("secure") and sorted(desk.lock_state().get("coveredScreens", [])) == sorted(s["name"] for s in desk.screens()), 10),
                f"the lock covers {desk.lock_state().get('coveredScreens')} of {[s['name'] for s in desk.screens()]}")
    time.sleep(1)
    trial.picture(desk, "all-screens")
    unplug_all(desk)
    time.sleep(1)
    eye.forbid(False)
    unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("no screen at all while locked, and one that comes back")
def blind(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    lock(desk)
    eye.forbid()
    for _ in trial.rounds(8, 60):
        cable(False)
        gone = wait(lambda: not any(s["name"].startswith("Virtual") for s in desk.screens()), 5)
        trial.check(gone, "the screen did not go")
        time.sleep(trial.random.choice([0.1, 1]))
        cable(True)
        back = wait(lambda: any(s["name"].startswith("Virtual") for s in desk.screens()), 5)
        trial.check(back, "the screen did not come back")
        trial.check(wait(lambda: held(desk), 3), "the lock is gone after the screen came back")
        time.sleep(0.5)
    trial.check(secure(desk), f"the shell does not hold the lock: {desk.lock_state()}")
    trial.picture(desk, "back")
    eye.forbid(False)
    unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("locked while no screen is there")
def locked_blind(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    cable(False)
    wait(lambda: not any(s["name"].startswith("Virtual") for s in desk.screens()), 5)
    desk.ipc("lock", "lock")
    time.sleep(2)
    cable(True)
    trial.check(secure(desk), f"no lock once the screen is back: {desk.lock_state()}")
    eye.forbid()
    time.sleep(1)
    trial.picture(desk, "back")
    eye.forbid(False)
    unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("the shell killed while locked", new_shell=True, allow=RELAUNCH)
def killed(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    lock(desk)
    eye.forbid()
    time.sleep(11)  # past what nova-launch-shell takes for a start that failed
    for turn, how in enumerate([signal.SIGKILL, signal.SIGSEGV, signal.SIGKILL]):
        if turn == 2:
            plug(desk, "SOAK-9", "1920x1200", 1.5)
        old = desk.shell()
        os.kill(old, how)
        trial.check(wait(lambda: held(desk), 2), "the session is open once the shell is killed")
        if turn == 1:
            trial.picture(desk, "no-shell")
        trial.check(wait(lambda: desk.shell() not in (0, old), 15), "the shell does not come back")
        trial.check(secure(desk, 20), f"the new shell does not take the lock back: {desk.lock_state()}")
        time.sleep(1)
        trial.picture(desk, "lock-is-back")
        time.sleep(10)
    run("rm", "-f", *(f"/var/tmp/soak/cores/{core}" for core in os.listdir("/var/tmp/soak/cores")))
    eye.forbid(False)
    unlock(desk, trial)
    unplug_all(desk)
    judge(trial, eye)
    window.terminate()


@scenario("asleep and awake again", allow=[r"Delay lock is active"])
def sleep(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    for turn in trial.rounds(6, 90):
        mark = desk.journal_end()
        run("systemctl", "suspend", timeout=20)

        def asleep():
            return "Operation 'suspend' finished" in run("journalctl", "-q", "-u", "systemd-logind", "--after-cursor", mark).stdout
        # The machine "sleeps" for a second; the lock must hold before that.
        slept = wait(lambda: run("systemctl", "is-active", "systemd-suspend.service").stdout.strip() == "activating", 10, 0.02)
        trial.check(slept, "the computer did not go to sleep")
        trial.check(held(desk), "the computer sleeps, and the session is not locked")
        eye.forbid()
        if turn % 2:
            plug(desk, "SOAK-2", "1920x1080", 1.25)
        wait(asleep, 10)
        time.sleep(0.5)
        trial.check(held(desk) and secure(desk), f"awake, and not locked: {desk.lock_state()}")
        if turn == 0:
            trial.picture(desk, "awake")
        if turn % 3 == 2:  # once more, still locked
            run("systemctl", "suspend", timeout=20)
            time.sleep(2)
        unplug_all(desk)
        eye.forbid(False)
        unlock(desk, trial)
    judge(trial, eye)
    window.terminate()
