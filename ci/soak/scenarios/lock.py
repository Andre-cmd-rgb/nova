"""The lock: once the compositor says it holds, no frame of any screen shows
the desktop until the right password is given."""
import os
import re
import signal
import time

from desktop import CORES, NAME, PASSWORD, Broken, Eye, gdb, processes, read, run, wait

from . import ONLY, SCALES, SIZES, cable_back, magenta, one_screen, paint, plug, scenario, there, unplug, unplug_all
from .screens import GONE

RELAUNCH = [r"Nova shell exited", r"session lock", r"exited with status", r"Deleted existing file"]
SLEEP = [r"Delay lock is active", r"inhibitor"]


def secure(desk, seconds=15):
    return wait(lambda: desk.lock_state().get("secure"), seconds)


def held(desk):
    """Whether the compositor holds a lock, whoever took it."""
    return desk.hypr("locked").strip() == "true"


def suspend():
    """Asks for a sleep, which takes a second; nobody may refuse."""
    done = run("systemctl", "suspend", timeout=20)
    if done.returncode:
        raise Broken("the computer does not sleep: " + done.stderr.strip())


def asleep():
    return run("systemctl", "is-active", "systemd-suspend.service").stdout.strip() == "activating"


def lock(desk):
    desk.ipc("lock", "lock")
    if not secure(desk):
        raise Broken(f"no lock 15 s after it was asked for: {desk.lock_state()}")


def unlock(desk, trial, wrong_before=False):
    """Types the password until the lock opens; once should do."""
    for attempt in range(3):
        desk.type(PASSWORD)
        if wait(lambda: not desk.lock_state().get("locked", True) and not held(desk), 6):
            trial.check(attempt == 0, "the right password had to be typed again" + (" after a wrong one" if wrong_before else ""))
            return
        trial.picture(desk, "still-locked")
        trial.note(f"still locked after a right password: {checks(desk)}")
        desk.key("Escape")
    raise Broken(f"the right password does not open the lock: {desk.lock_state()}")


def checks(desk):
    """Where the process is that checks a password for the shell, a child of it."""
    lines, told = processes(), []
    parents = {int(pid): int(above) for pid, above in (line.split() for line in run("ps", "-eo", "pid=,ppid=").stdout.splitlines())}
    for pid, above in parents.items():
        if above == desk.shell() and lines.get(pid) == lines.get(above):
            told += [f"{pid} checks:", *re.findall(r"^#.{,140}", gdb("-p", pid, "-ex", "bt 16"), re.M)]
            told += [f"it waits for {read(f'/proc/{child}/cmdline')} in {read(f'/proc/{child}/wchan')}" for child, mother in parents.items() if mother == pid]
    return "\n       ".join(told) or "no process checks it"


def judge(trial, eye):
    report = eye.close()
    trial.note("under the lock: " + "; ".join(f"{name} {count['judged']} frames" for name, count in sorted(report["screens"].items()) if count["judged"]))
    trial.check(sum(count["judged"] for count in report["screens"].values()), "the eye saw no frame under the lock")
    trial.check(not report["ended"], "the eye lost the compositor")
    for name, count in report["screens"].items():
        trial.check(count["lost"] < 5, f"the eye lost {name} {count['lost']} times: {count.get('why')}")
    for seen in report["seen"][:10]:
        trial.check(False, f"{seen['what']} of the desktop could be seen on {seen['screen']} under the lock ({os.path.basename(seen['picture'])})")


@scenario("the eye sees the desktop when nothing is locked", allow=GONE)
def calibrate(desk, trial):
    window = paint(desk)
    window.terminate()
    window.wait()
    eye = Eye(desk, trial.folder + "/eye")
    eye.forbid()
    time.sleep(1)
    plug(desk, "SOAK-1")
    time.sleep(2)
    trial.picture(desk, "wallpaper")
    window = magenta(desk)
    time.sleep(1)
    trial.picture(desk, "window")
    report = eye.close()
    unplug_all(desk)
    window.terminate()
    seen = {(entry["screen"], entry["what"]) for entry in report["seen"]}
    for screen in report["screens"]:
        for what in ("the window", "the wallpaper"):
            trial.check((screen, what) in seen, f"it did not see {what} on {screen}: {report['screens']}")


@scenario("locked and unlocked again and again, with wrong passwords between")
def again(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    for turn in trial.rounds(12, 80):
        lock(desk)
        eye.forbid()
        if turn == 0:
            time.sleep(1)
            trial.picture(desk, "locked")
        if turn % 4 == 1:
            desk.type("wrong")
            time.sleep(4)
            trial.check(desk.lock_state().get("secure") and held(desk), "a wrong password opened the lock")
            trial.picture(desk, "wrong")
        eye.forbid(False)
        unlock(desk, trial, turn % 4 == 1)
    judge(trial, eye)
    window.terminate()


@scenario("the right password, typed while a wrong one is checked")
def hurry(desk, trial):
    """PAM takes two seconds to turn one down: what is typed meanwhile counts."""
    for turn in trial.rounds(8, 120):
        lock(desk)
        desk.type("wrong")
        time.sleep(0.2 + turn % 4 * 0.4)
        desk.type(PASSWORD)
        began = time.monotonic()
        if not wait(lambda: not held(desk), 8):
            trial.check(False, "the right password, typed while a wrong one is checked, does not open the lock")
            trial.note(f"still locked: {checks(desk)}")
            trial.picture(desk, "still-locked")
            wait(lambda: desk.type(PASSWORD) or wait(lambda: not held(desk), 3), 60)
            trial.note(f"open after {time.monotonic() - began:.0f} s")
        run("faillock", "--user", NAME, "--reset")
        time.sleep(0.5)


@scenario("screens plugged in and out while locked", allow=GONE)
def screens(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    lock(desk)
    eye.forbid()
    for turn in trial.rounds(60, 60):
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


# A level reached once: the same pulls twice over are in screens.py.
@scenario("no screen at all while locked, and one that comes back", allow=GONE, grows=260, login={}, restore=cable_back)
def blind(desk, trial):
    one_screen(desk)
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    lock(desk)
    eye.forbid()
    for _ in trial.rounds(20, 40):
        unplug(desk, ONLY)
        trial.check(wait(lambda: not there(desk, ONLY), 5), "the screen did not go")
        time.sleep(trial.random.choice([0, 0.1, 1]))
        trial.check(held(desk), "the lock went with the last screen")
        plug(desk, ONLY, trial.random.choice(SIZES))
        trial.check(wait(lambda: there(desk, ONLY), 5), "the screen did not come back")
        trial.check(held(desk), "the lock is gone after the screen came back")
        time.sleep(trial.random.choice([0, 0.5]))
    trial.check(secure(desk), f"the shell does not hold the lock: {desk.lock_state()}")
    time.sleep(1)
    trial.picture(desk, "back")
    eye.forbid(False)
    unlock(desk, trial)

    # And a lock asked for while no screen is there.
    unplug(desk, ONLY)
    wait(lambda: not there(desk, ONLY), 5)
    desk.ipc("lock", "lock")
    time.sleep(2)
    trial.note(f"locked with no screen: {desk.lock_state()}")
    plug(desk, ONLY, "1920x1200")
    trial.check(secure(desk), f"no lock once the screen is back: {desk.lock_state()}")
    eye.forbid()
    time.sleep(1)
    trial.picture(desk, "locked-blind")
    eye.forbid(False)
    unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("the shell killed while locked", new_shell=True, allow=RELAUNCH + GONE)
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
    for core in os.listdir(CORES):
        os.remove(f"{CORES}/{core}")
    eye.forbid(False)
    unlock(desk, trial)
    unplug_all(desk)
    judge(trial, eye)
    window.terminate()


@scenario("asleep and awake again", allow=SLEEP + GONE)
def sleep(desk, trial):
    window = paint(desk)
    eye = Eye(desk, trial.folder + "/eye")
    for turn in trial.rounds(6, 70):
        suspend()
        # The machine "sleeps" for a second; the lock must hold before that.
        trial.check(wait(asleep, 10, 0.02), "the computer did not go to sleep")
        trial.check(held(desk), "the computer sleeps, and the session is not locked")
        eye.forbid()
        if turn % 2:
            plug(desk, "SOAK-2", "1920x1080", 1.25)
        wait(lambda: not asleep(), 10)
        time.sleep(0.8)
        trial.check(held(desk) and secure(desk), f"awake, and not locked: {desk.lock_state()}")
        if turn == 0:
            trial.picture(desk, "awake")
        if turn % 3 == 2:  # once more, still locked
            suspend()
            wait(asleep, 10, 0.02)
            time.sleep(2)
        unplug_all(desk)
        eye.forbid(False)
        unlock(desk, trial)
    judge(trial, eye)
    window.terminate()


@scenario("asleep right after the right password", allow=SLEEP + GONE)
def at_once(desk, trial):
    """A lid shut just after Return: what was typed before a sleep does not
    open the lock in it, or whoever wakes the computer has the desktop."""
    for pause in (0, 0.02, 0.05, 0.1, 0.15, 0.2, 0.3):
        lock(desk)
        desk.type(PASSWORD)
        time.sleep(pause)
        suspend()
        trial.check(wait(asleep, 10, 0.02), "the computer did not go to sleep")
        trial.check(held(desk) and not wait(lambda: not held(desk), 1.3, 0.02), f"a sleep {pause:.2f} s after the password is one without a lock")
        wait(lambda: not asleep(), 5)
        if held(desk):
            unlock(desk, trial)


@scenario("locks, sleeps and wakes in every order", allow=SLEEP + GONE)
def orders(desk, trial):
    """Whatever came before, a computer that sleeps is locked, and a lock opens."""
    slept = 0
    hands = {"lock": lambda: desk.ipc("lock", "lock"), "logind locks": lambda: run("loginctl", "lock-sessions"),
             "sleep": lambda: run("systemctl", "suspend", timeout=20), "woken": lambda: desk.person("nova-system-wake", timeout=10),
             "logind unlocks": lambda: run("loginctl", "unlock-sessions"), "password": lambda: desk.type(PASSWORD), "preview": lambda: desk.ipc("lock", "preview"),
             "screen": lambda: (plug(desk, "SOAK-1"), unplug(desk, "SOAK-1"))}
    for _ in trial.rounds(10, 80):
        said = []
        for _ in range(4):
            word = trial.random.choice([*hands, "sleep"])
            said.append(word)
            # This sleep stops no program: nobody types in one, or starts another.
            if word in ("sleep", "password"):
                wait(lambda: not asleep(), 5)
            hands[word]()
            if word == "sleep" and wait(asleep, 5, 0.02):
                slept += 1
                trial.check(held(desk) and not wait(lambda: not held(desk), 0.5), "asleep and not locked after: " + ", ".join(said))
            time.sleep(trial.random.choice([0, 0.05, 0.3, 1]))
        wait(lambda: not asleep(), 5)
        desk.ipc("lock", "hidePreview")
        time.sleep(1)
        run("faillock", "--user", NAME, "--reset")
        if held(desk):
            trial.check(secure(desk, 5), "the compositor holds a lock the shell does not know, after: " + ", ".join(said))
            desk.key("Escape")
            desk.type(PASSWORD)
            if not wait(lambda: not held(desk), 6):
                trial.check(False, "the lock did not open after: " + ", ".join(said))
                trial.picture(desk, "stuck")
                unlock(desk, trial)
        trial.check(not desk.lock_state().get("locked"), "the shell thinks it is locked and the compositor does not, after: " + ", ".join(said))
    trial.check(slept, "the computer never slept")
    trial.note(f"slept {slept} times")
