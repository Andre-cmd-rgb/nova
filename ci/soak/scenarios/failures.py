"""Parts of the computer that end, hang, come late or make no sense."""
import os
import re
import signal
import subprocess
import time

from desktop import CORES, PASSWORD, PERSON, Broken, crash, processes, read, run, ticks, wait
from services import SERVICES, Service

from . import close_all, press, scenario

RELAUNCH = [r"Nova shell exited", r"exited with status", r"Deleted existing file", r"PeerClosedError", r"pkexec", r"run-p.*Failed with result"]
LINKS = [r"wireplumber|GLib|GVariant|[Nn]etwork|NetworkManager|[Bb]luez|[Bb]luetooth|UPower|upower|PowerProfiles|power profile|DBus|D-Bus|dbus"]


def drop_cores(of=""):
    """Those of what the test itself killed."""
    for core in os.listdir(CORES):
        if core.startswith(of):
            os.remove(f"{CORES}/{core}")


def kill_shell(desk, trial, how=signal.SIGKILL):
    old = desk.shell()
    os.kill(old, how)
    trial.check(wait(lambda: desk.shell() not in (0, old), 15), "the shell does not come back")
    trial.check(wait(lambda: desk.ipc("shell", "ping") == "ok", 20), "the new shell does not answer")


@scenario("the shell killed with something open", new_shell=True, allow=RELAUNCH)
def killed(desk, trial):
    desk.ipc("shell", "summon", "nova.menu", '{"menu":"root"}')
    desk.person("notify-send", "--urgency=critical", "Still here", "after the shell came back")
    time.sleep(11)
    kill_shell(desk, trial)
    time.sleep(1)
    trial.picture(desk, "after-the-menu")
    desk.ipc("notifications", "dismissAll")

    # A question for a password: the program that asked must get an answer.
    for what, asking in (("pkexec", ["pkexec", "--user", "root", "true"]),
                         ("gpg", ["sh", "-c", "printf 'SETDESC Soak\\nGETPIN\\nBYE\\n' | pinentry-gnome3 | grep -q '^D soak'"])):
        question = ask(desk, trial, what, asking)
        trial.picture(desk, what)
        time.sleep(10)
        kill_shell(desk, trial, signal.SIGSEGV)
        if not trial.check(wait(lambda: question.poll() is not None, 10), f"{what} waits for a shell that is gone"):
            question.kill()
        question.wait()
        question = ask(desk, trial, what + " after the shell came back", asking)
        desk.type(PASSWORD)
        trial.check(wait(lambda: question.poll() is not None, 10) is True and question.poll() == 0, f"{what} did not get the right password: {question.poll()}")
        if question.poll() is None:
            desk.key("Escape")
            question.kill()
        question.wait()
        time.sleep(9)
    drop_cores()


def ask(desk, trial, what, command):
    """Starts a program that wants a password, and waits for the card."""
    def cards():
        return {word for word in re.findall(r'"namespace": "([^"]+)"', desk.hypr("j/layers"))}
    desk.settle(8)  # the card's part of the shell comes after the bar's
    before, question = cards(), desk.app(*command)
    trial.check(wait(lambda: cards() - before or question.poll() is not None, 8) and question.poll() is None, f"no card for {what}: {question.poll()}")
    time.sleep(1)
    return question


# What the shell runs to read what it says.
READ = ["nova-theme bg list --thumbnails", "nova-theme palette /no/such.png", "nova-theme no such word", "nova-apps-catalog", "nova-battery json", "nova-battery sample",
        "nova-battery-info --shell", "nova-calendar-sync zones", "nova-calendar-sync sync", "nova-calendar-sync remove nothing",
        "/usr/lib/nova/nova-app-library", "nova-clipboard-capture text", "nova-clipboard-capture tidy",
        "/usr/lib/nova/nova-dictate"]


@scenario("programs whose reader is gone", allow=RELAUNCH)
def unread(desk, trial):
    """Killed, the shell leaves its helpers a pipe that nobody reads."""
    for command in READ:
        reader, writer = os.pipe()
        os.close(reader)
        helper = desk.start(*command.split(), stdin=subprocess.PIPE, stdout=writer, stderr=writer)
        os.close(writer)
        try:
            helper.communicate(b"a word", timeout=10)
        except subprocess.TimeoutExpired:
            trial.note(f"{command} goes on after 10 s")
            helper.kill()
            helper.wait()
        for core in os.listdir(CORES):
            trial.check(False, f"{command}: {crash(core)}")
            os.remove(f"{CORES}/{core}")


RECORDER = "/usr/local/bin/gpu-screen-recorder"


def recorder(desk):
    """The recorder wants a graphics card: one in its place records a test picture."""
    with open(RECORDER, "w") as file:
        file.write("""#!/bin/bash
while (($#)); do [[ $1 == -o ]] && out=$2; shift; done
exec -a gpu-screen-recorder ffmpeg -v error -re -f lavfi -i testsrc=size=640x360:rate=30 -y "$out"
""")
    os.chmod(RECORDER, 0o755)


@scenario("the shell killed while recording", new_shell=True, allow=RELAUNCH, prepare=recorder, login={}, restore=lambda desk: os.remove(RECORDER))
def recording(desk, trial):
    def records():
        return any(line.startswith("gpu-screen-recorder") for line in processes().values())

    if "--start" not in read("/usr/lib/nova/bin/nova-capture-screenrecording"):
        trial.note("this Nova records only what the pointer chose: not tried")
        return
    desk.person("nova-capture-screenrecording", "--start", desk.screens()[0]["name"], "")
    trial.check(wait(records, 10), "no recording starts")
    time.sleep(11)
    kill_shell(desk, trial)
    time.sleep(2)
    trial.check(records(), "the recording ended with the shell")
    trial.picture(desk, "recording")
    desk.person("nova-capture-screenrecording", "--stop-recording", timeout=30)
    saved = wait(lambda: [name for _, _, files in os.walk(PERSON.pw_dir + "/Videos") for name in files], 15, 0.3)
    trial.check(saved, "the recording was not saved")
    trial.check(not records(), "the recording does not stop")
    trial.note(f"saved: {saved}")
    time.sleep(1)
    trial.picture(desk, "saved")
    desk.ipc("notifications", "dismissAll")


@scenario("the shell killed five times in a row", new_shell=True, allow=RELAUNCH)
def killed_often(desk, trial):
    for _ in range(5):
        kill_shell(desk, trial)
    trial.picture(desk, "back")
    time.sleep(3)


RESTARTS = [r"[Ss]cheduled restart|[Ss]tart request repeated|Failed to start|Main process exited|Failed with result|killed|[Pp]ipe[Ww]ire|pipewire|wireplumber|portal|pulse"]


def about(desk, unit, what):
    return desk.person("systemctl", "--user", "show", "-p", what, "--value", unit).stdout.strip()


def pid(desk, unit):
    return int(about(desk, unit, "MainPID") or 0)


def heard(desk):
    """Whether there is sound, and the shell's volume keys turn it."""
    def volume():
        found = re.search(r"Volume: ([\d.]+)", desk.person("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@", timeout=3).stdout)
        return float(found[1]) if found else None
    before = volume()
    if before is None:
        return False
    desk.ipc("keys", "volume", "-5" if before > 0.5 else "5")
    return wait(lambda: volume() not in (None, before), 1.5, 0.1)


@scenario("the sound breaks, and comes back", allow=RESTARTS)
def sound(desk, trial):
    """By itself: systemd gives a program up that it started five times in ten
    seconds, and then there would be none until the next login."""
    if not wait(lambda: heard(desk), 15, 0.3):
        raise Broken("there is no sound to break, or the volume keys do not turn it")
    for what, unit, times in (("WirePlumber crashed", "wireplumber.service", 1), ("PipeWire crashed", "pipewire.service", 1),
                              ("WirePlumber crashed six times in a row", "wireplumber.service", 6)):
        time.sleep(11)  # systemd counts anew
        for _ in range(times):
            number = wait(lambda: pid(desk, unit), 3, 0.05)
            if number:
                os.kill(number, signal.SIGSEGV)
                wait(lambda: pid(desk, unit) != number, 5, 0.02)
        began = time.monotonic()
        back = wait(lambda: heard(desk), 45, 0.3)
        trial.note(f"{what}: " + (f"sound after {time.monotonic() - began:.1f} s" if back else "no sound"))
        trial.check(back, f"{what}, and there is no sound 45 s later: {unit} is {about(desk, unit, 'ActiveState')}, {about(desk, unit, 'Result')}")
        if not back:
            desk.person("systemctl", "--user", "reset-failed")
            desk.person("systemctl", "--user", "start", "pipewire.service", "wireplumber.service")
            trial.check(wait(lambda: heard(desk), 20, 0.3), "nor once they were started by hand: the shell does not find it again")
    drop_cores(("wireplumber", "wp-", "pipewire", "(wireplumber)", "(pipewire)"))  # in brackets as systemd starts them


@scenario("every helper of the session killed", allow=RESTARTS, grows=90)
def helpers(desk, trial):
    def units():
        listed = desk.person("systemctl", "--user", "list-units", "--type=service", "--state=active", "--plain", "--no-legend").stdout
        names = [line.split()[0] for line in listed.splitlines()]
        return [name for name in names if re.match(r"nova-|pipewire|wireplumber|xdg-desktop-portal|hypr", name)]

    found = [(unit, pid(desk, unit)) for unit in units()]
    trial.note("killed: " + ", ".join(unit for unit, number in found if number))
    trial.check(any(unit.startswith("nova-sessiond") for unit, _ in found), "nova-sessiond does not run")
    for how in (signal.SIGKILL, signal.SIGABRT):  # Rust takes a SIGSEGV from outside for nothing
        for unit, number in found:
            number = pid(desk, unit)
            if not number:
                continue
            os.kill(number, how)
            back = wait(lambda: pid(desk, unit) not in (0, number), 12, 0.2)
            trial.check(back or about(desk, unit, "TriggeredBy") or about(desk, unit, "BusName"),
                        f"{unit} does not come back after {how.name}: {about(desk, unit, 'ActiveState')}, {about(desk, unit, 'Result')}, {about(desk, unit, 'NRestarts')} restarts")
    drop_cores()
    # Helpers the shell runs itself.
    shell = desk.shell()
    for number, line in processes().items():
        if "wl-paste" in line or "pactl" in line or "rfkill" in line:
            os.kill(number, signal.SIGKILL)
    time.sleep(1)  # until they are gone
    trial.check(wait(lambda: "wl-paste" in " ".join(processes().values()), 10), "nothing watches the clipboard once its watcher was killed")
    trial.check(desk.shell() == shell, "the shell went with its helpers")
    run("systemctl", "restart", "systemd-logind")
    time.sleep(3)
    mark = desk.journal_end()
    run("systemctl", "suspend", timeout=20)
    trial.check(wait(lambda: desk.lock_state().get("secure"), 10), "no lock at a sleep after logind was started again")
    wait(lambda: "Operation 'suspend' finished" in run("journalctl", "-q", "-u", "systemd-logind", "--after-cursor", mark).stdout, 10)
    time.sleep(1)
    desk.type(PASSWORD)
    trial.check(wait(lambda: not desk.lock_state().get("locked", True), 10), "the lock does not open")


# What the stand-ins for them leave out, as is said of it.
STAND_INS = [r"quickshell\.(dbus|network|bluetooth|service)|wireplumber"]


def all_there(desk):
    desk.stand_ins = [Service(name) for name in SERVICES]
    for service in desk.stand_ins:
        service.start()


def all_gone(desk):
    for service in desk.stand_ins:
        service.stop()
    desk.stand_ins = []


def by_key(desk, trial, *names):
    """The panels by their keys, which open Settings where the bar has none."""
    for name in names:
        press(desk, "panel-" + name)
        desk.ipc("shell", "ping")
        trial.check(desk.took < 1, f"the shell stood still for {desk.took:.1f} s at the key of {name}")
        time.sleep(1)
        trial.picture(desk, name)
        close_all(desk)


@scenario("each service of the computer there, hanging, gone, back and mad", allow=LINKS, login={}, prepare=all_there, restore=all_gone, grows=90)
def services(desk, trial):
    """The shell looks for them as it starts, and they are there by then."""
    panels = {"NetworkManager": "nova.network", "BlueZ": "nova.bluetooth"}

    def look(name, what):
        panel = panels.get(name, "nova.power")
        desk.ipc("shell", "summon", panel, "{}")
        trial.check(desk.took < 1, f"{name} {what}: the shell stood still for {desk.took:.1f} s")
        time.sleep(1.2)
        trial.picture(desk, f"{name}-{what}".replace(" ", "-"))
        desk.ipc("shell", "hide", panel)
        trial.check(desk.ipc("shell", "ping") == "ok" and desk.took < 0.5, f"{name} {what}: the shell answers late, or not")

    for service in desk.stand_ins:
        look(service.name, "there")
        service.hang()
        look(service.name, "hanging")
        service.hang(False)
        for _ in range(3):
            service.stop()
            time.sleep(0.3)
            service.start()
        time.sleep(1)
        look(service.name, "back")
        service.stop()
        look(service.name, "gone")
        service.nonsense(trial.random.random())
        time.sleep(3)
        look(service.name, "mad")
        service.stop()
    # WirePlumber reads BlueZ too, and has not Nova's patience: it may crash,
    # its threads by names of their own, but the sound comes back.
    trial.check(wait(lambda: heard(desk), 45, 0.3), f"there is no sound 45 s after the services answered nonsense: wireplumber.service is {about(desk, 'wireplumber.service', 'Result')}")
    drop_cores(("wireplumber", "wp-"))


@scenario("services that come after the login", allow=LINKS, login={}, restore=all_gone, grows=90)
def late(desk, trial):
    all_there(desk)
    time.sleep(3)
    by_key(desk, trial, "network", "bluetooth", "power")


def all_hanging(desk):
    all_there(desk)
    for service in desk.stand_ins:
        service.hang()


@scenario("a login while every service hangs", allow=LINKS, login={}, prepare=all_hanging, restore=all_gone, grows=90)
def hanging_login(desk, trial):
    time.sleep(2)
    trial.picture(desk, "desktop")
    by_key(desk, trial, "network", "bluetooth", "power")
    for service in desk.stand_ins:
        service.hang(False)
    time.sleep(3)
    trial.picture(desk, "all-answer")


@scenario("the clock set, and time zones", allow=[r"[Tt]ime has been changed|[Cc]lock|negative intervals"])
def clock(desk, trial):
    began, monotonic = time.time(), time.monotonic()

    def zone(name):
        run("timedatectl", "set-timezone", name)

    try:
        # The hour that comes twice as summer time ends, in its second turn;
        # the clocks look at it as the minute they wait for is over.
        zone("Europe/Rome")
        time.sleep((57 - time.time()) % 60)
        mark = desk.journal_end()
        run("date", "-u", "-s", "2027-10-31 01:30:10")
        time.sleep(5)
        shell = desk.shell()
        used = ticks(shell)
        time.sleep(4)
        used = (ticks(shell) - used) / 4
        spun = sum("negative intervals" in words for _, _, words in desk.journal(mark))
        trial.note(f"in the hour that comes twice the shell takes {used:.0f} % of a processor")
        trial.check(used < 15 and spun < 20, f"the shell takes {used:.0f} % of a processor in the hour that comes twice, and its clock looks for the next minute {spun} times in 9 s")
        trial.picture(desk, "twice")
        for name in ("America/St_Johns", "Pacific/Apia", "Asia/Kathmandu", "Europe/Rome"):
            zone(name)
            time.sleep(0.6)
            trial.picture(desk, name.replace("/", "-"))
        # A second before summer time starts, and before it ends; a day on; ten years back.
        for name, at in (("summer", "2027-03-28 01:59:58"), ("winter", "2027-10-31 02:59:58"), ("new-year", "2027-12-31 23:59:58"), ("past", "2017-01-01 12:00:00")):
            run("date", "-s", at)
            time.sleep(4)
            desk.ipc("shell", "summon", "nova.clock", "{}")
            time.sleep(0.8)
            trial.picture(desk, name)
            desk.ipc("shell", "hide", "nova.clock")
            trial.check(desk.ipc("shell", "ping") == "ok", f"the shell does not answer with the clock at {at}")
    finally:
        zone("UTC")
        time.clock_settime(time.CLOCK_REALTIME, began + time.monotonic() - monotonic)
    time.sleep(1)
