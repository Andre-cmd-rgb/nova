"""Parts of the computer that end, hang, come late or make no sense."""
import os
import re
import signal
import subprocess
import time

from desktop import HERE, NAME, PASSWORD, Broken, processes, run, wait
from services import SERVICES, Service

from . import close_all, scenario

RELAUNCH = [r"Nova shell exited", r"exited with status"]
LINKS = [r"[Nn]etwork|NetworkManager|[Bb]luez|[Bb]luetooth|UPower|upower|PowerProfiles|power profile|DBus|D-Bus|dbus"]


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
    asking = desk.start("pkexec", "--user", "root", "true")
    trial.check(wait(lambda: "nova-polkit" in desk.hypr("j/layers"), 8), "no card for a password")
    time.sleep(0.5)
    trial.picture(desk, "password-card")
    time.sleep(10)
    kill_shell(desk, trial, signal.SIGSEGV)
    trial.check(wait(lambda: asking.poll() is not None, 10), "pkexec waits for a shell that is gone")
    asking.kill()
    asking.wait()
    again = desk.start("pkexec", "--user", "root", "true")
    trial.check(wait(lambda: "nova-polkit" in desk.hypr("j/layers"), 8), "no card for a password after the shell came back")
    time.sleep(1)
    desk.type(PASSWORD)
    trial.check(wait(lambda: again.poll() == 0, 10), f"the right password gives no right: {again.poll()}")
    if again.poll() is None:
        desk.key("Escape")
        again.kill()
    again.wait()
    for core in os.listdir("/var/tmp/soak/cores"):
        os.remove("/var/tmp/soak/cores/" + core)


@scenario("the shell killed five times in a row", new_shell=True, allow=RELAUNCH)
def killed_often(desk, trial):
    for _ in range(5):
        kill_shell(desk, trial)
    trial.picture(desk, "back")
    time.sleep(3)


@scenario("every helper of the session killed", allow=[r"[Ss]cheduled restart|Main process exited|Failed with result|killed|[Pp]ipe[Ww]ire|pipewire|wireplumber|portal|pulse"], grows=45)
def helpers(desk, trial):
    def units():
        listed = desk.person("systemctl", "--user", "list-units", "--type=service", "--state=active", "--plain", "--no-legend").stdout
        names = [line.split()[0] for line in listed.splitlines()]
        return [name for name in names if re.match(r"nova-|pipewire|wireplumber|xdg-desktop-portal|hypr", name)]

    def pid(unit):
        return int(desk.person("systemctl", "--user", "show", "-p", "MainPID", "--value", unit).stdout.strip() or 0)

    found = [(unit, pid(unit)) for unit in units()]
    trial.note("killed: " + ", ".join(unit for unit, number in found if number))
    trial.check(any(unit.startswith("nova-sessiond") for unit, _ in found), "nova-sessiond does not run")
    for how in (signal.SIGKILL, signal.SIGSEGV):
        for unit, number in found:
            number = pid(unit)
            if not number:
                continue
            os.kill(number, how)
            back = wait(lambda: pid(unit) not in (0, number), 12, 0.2)
            on_demand = desk.person("systemctl", "--user", "show", "-p", "TriggeredBy", "--value", unit).stdout.strip()
            bus_name = desk.person("systemctl", "--user", "show", "-p", "BusName", "--value", unit).stdout.strip()
            trial.check(back or on_demand or bus_name, f"{unit} does not come back after signal {how.value}")
    for core in os.listdir("/var/tmp/soak/cores"):
        os.remove("/var/tmp/soak/cores/" + core)
    # Helpers the shell runs itself.
    shell = desk.shell()
    for number, line in processes().items():
        if "wl-paste" in line or "pactl" in line or "rfkill" in line:
            os.kill(number, signal.SIGKILL)
    time.sleep(4)
    lines = " ".join(processes().values())
    trial.check("wl-paste" in lines, "nothing watches the clipboard once its watcher was killed")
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


def rounds_of(desk, trial, name):
    service = Service(name)
    panel = {"NetworkManager": "nova.network", "BlueZ": "nova.bluetooth"}.get(name, "nova.power")

    def look(what):
        desk.ipc("shell", "summon", panel, "{}")
        trial.check(desk.took < 1, f"{name} {what}: the shell stood still for {desk.took:.1f} s")
        time.sleep(1.2)
        trial.picture(desk, f"{name}-{what}".replace(" ", "-"))
        desk.ipc("shell", "hide", panel)
        trial.check(desk.ipc("shell", "ping") == "ok" and desk.took < 0.5, f"{name} {what}: the shell answers late, or not")

    try:
        service.start()
        time.sleep(1.5)
        look("there")
        service.hang()
        look("hanging")
        service.hang(False)
        for _ in range(3):
            service.stop()
            time.sleep(0.3)
            service.start()
        look("back")
        service.stop()
        look("gone")
        service.nonsense(trial.random.random())
        time.sleep(3)
        look("mad")
    finally:
        service.stop()
    time.sleep(1)


@scenario("NetworkManager there, hanging, gone, back and mad", allow=LINKS, grows=45)
def network(desk, trial):
    rounds_of(desk, trial, "NetworkManager")


@scenario("BlueZ there, hanging, gone, back and mad", allow=LINKS, grows=45)
def bluetooth(desk, trial):
    rounds_of(desk, trial, "BlueZ")


@scenario("UPower there, hanging, gone, back and mad", allow=LINKS, grows=45)
def battery(desk, trial):
    rounds_of(desk, trial, "UPower")


@scenario("the power profiles there, hanging, gone, back and mad", allow=LINKS, grows=45)
def profiles(desk, trial):
    rounds_of(desk, trial, "power profiles")


def all_hanging(desk):
    desk.stand_ins = [Service(name) for name in SERVICES]
    for service in desk.stand_ins:
        service.start()
        service.hang()


def none_hanging(desk):
    for service in desk.stand_ins:
        service.stop()


@scenario("a login while every service hangs", allow=LINKS, login={}, prepare=all_hanging, restore=none_hanging, grows=60)
def hanging_login(desk, trial):
    time.sleep(2)
    trial.picture(desk, "desktop")
    for plugin in ("nova.network", "nova.bluetooth", "nova.power", "nova.settings"):
        desk.ipc("shell", "summon", plugin, "{}")
        trial.check(desk.took < 1, f"{plugin} took {desk.took:.1f} s to open")
        time.sleep(1)
        trial.picture(desk, plugin)
    close_all(desk)
    for service in desk.stand_ins:
        service.hang(False)
    time.sleep(3)
    trial.picture(desk, "all-answer")


@scenario("the clock set, and time zones", allow=[r"[Tt]ime has been changed|[Cc]lock"])
def clock(desk, trial):
    began, monotonic = time.time(), time.monotonic()

    def zone(name):
        run("timedatectl", "set-timezone", name)

    try:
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
