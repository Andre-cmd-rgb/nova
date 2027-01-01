"""More than anybody would send: notifications, icons, copies, apps, songs."""
import os
import signal
import threading
import time

from desktop import HERE, PERSON, pss, read, wait

from . import close_all, scenario


class Pulse:
    """Asks the shell for an answer all the while, and keeps the slowest."""

    def __init__(self, desk):
        self.desk, self.slowest, self.missed, self.going = desk, 0.0, 0, True
        self.thread = threading.Thread(target=self.beat)
        self.thread.start()

    def beat(self):
        while self.going:
            began = time.monotonic()
            answered = self.desk.person("nova-shell", "shell", "ping", env={"NOVA_SHELL_IPC_TIMEOUT": "20s"}, timeout=25).stdout.strip() == "ok"
            self.slowest = max(self.slowest, time.monotonic() - began)
            self.missed += not answered
            time.sleep(0.03)

    def stop(self, trial, most):
        self.going = False
        self.thread.join()
        trial.note(f"the shell's slowest answer meanwhile: {self.slowest * 1000:.0f} ms")
        trial.check(not self.missed, f"the shell did not answer {self.missed} times")
        trial.check(self.slowest < most, f"the shell stood still for {self.slowest:.1f} s")


def throw(desk, *words, **more):
    return desk.person("python3", HERE + "/flood.py", *words, timeout=90, **more)


@scenario("500 notifications at once, of every bad kind", allow=[r"image|picture|Image|pixmap|action set of an invalid length"], warm=True, grows=260)  # the last 50 are kept, each with all its words
def notifications(desk, trial):
    pulse = Pulse(desk)
    done = throw(desk, "notifications", 500, trial.random.random())
    trial.note(done.stdout.strip() or done.stderr.strip()[-400:])
    trial.check(done.returncode == 0, "the notifications could not be sent: " + done.stderr.strip()[-400:])
    time.sleep(2)
    trial.picture(desk, "toasts")
    desk.ipc("notifications", "showHistory")
    time.sleep(1)
    trial.picture(desk, "history")
    pulse.stop(trial, 2)
    for _ in range(3):
        desk.ipc("notifications", "dismissAll")
        time.sleep(0.5)
    trial.check(wait(lambda: desk.hypr("j/layers").count("nova-notifications") == 0 or not shown(desk), 10), "toasts are left after all were dismissed")
    levels = []
    for _ in range(4):
        done = throw(desk, "notifications", 500, trial.random.random())
        trial.check(done.returncode == 0, "the notifications could not be sent again: " + done.stderr.strip()[-400:])
        desk.ipc("notifications", "dismissAll")
        desk.settle()
        levels.append(pss(desk.shell()))
    trial.note(f"the shell after each 500 more: {', '.join(f'{level:.0f}' for level in levels)} MB")
    trial.check(levels[-1] < max(levels[:2]) + 60, f"a thousand more notifications cost the shell {levels[-1] - max(levels[:2]):.0f} MB more")


def shown(desk):
    """Whether a toast window still covers a part of a screen."""
    import json
    layers = json.loads(desk.hypr("j/layers"))
    return any(surface["namespace"] == "nova-notifications" and surface["w"] * surface["h"] > 4
               for screen in layers.values() for level in screen["levels"].values() for surface in level)


@scenario("icons in the bar that hang, lie, or never rest", allow=[r"StatusNotifier|[Tt]ray|DBusMenu|dbusmenu|pixmap|[Ii]mage|icon|QDBus|Error getting property"])
def tray(desk, trial):
    pulse = Pulse(desk)
    apps = [desk.start("python3", HERE + "/flood.py", "tray", kind, 25) for kind in ("fine", "hang", "pictures", "menu", "restless") for _ in range(4)]
    time.sleep(8)
    trial.picture(desk, "icons")
    for app in apps[::3]:
        os.kill(app.pid, signal.SIGKILL)
    for app in apps:
        app.wait()
    pulse.stop(trial, 2)
    time.sleep(1)
    trial.picture(desk, "gone")


@scenario("songs without end or sense", allow=[r"[Mm]pris|art|cover|[Ii]mage|Metadata|metadata|quickshell\.dbus\.properties"])
def players(desk, trial):
    desk.person("mkfifo", "/tmp/soak-pipe")
    pulse = Pulse(desk)
    apps = [desk.start("python3", HERE + "/flood.py", "player", kind, 15) for kind in ("fine", "hang", "nonsense", "restless")]
    for _ in trial.rounds(12, 20):
        desk.hypr(f"/dispatch hl.dsp.global(\"nova:media-{trial.random.choice(['play-pause', 'next', 'previous', 'next-player'])}\")")
        desk.ipc("shell", "toggle", "nova.audio", "{}")
        time.sleep(0.8)
    trial.picture(desk, "players")
    for app in apps:
        app.wait()
    pulse.stop(trial, 2)
    close_all(desk)
    os.remove("/tmp/soak-pipe")


@scenario("200 MB copied, and nothing, and noise")
def clipboard(desk, trial):
    made = "/var/tmp/soak/copied"
    with open(made, "wb") as file:
        for _ in range(200):
            file.write(b"a line of text to be copied, and another\n" * 25_000)
    os.chown(made, PERSON.pw_uid, PERSON.pw_gid)
    before = pss(desk.shell())
    pulse = Pulse(desk)
    for kind, source in [("text/plain", made), ("text/plain", "/dev/null"), ("image/png", "/usr/lib/libcrypto.so.3"), ("text/plain;charset=utf-8", "/usr/bin/bash"),
                         ("image/png", "/dev/null"), ("x-odd/kind", made), ("text/plain", "/etc/passwd")]:
        trial.check(desk.copy(kind=kind, source=source), f"wl-copy does not take {source}")
        time.sleep(1.5)
        most = pss(desk.shell())
        trial.check(most < before + 150, f"the shell holds {most:.0f} MB with {os.path.getsize(source) >> 20} MB of {kind} copied")
    for number in range(60):
        desk.copy(f"copy {number}".encode())
    desk.ipc("shell", "summon", "nova.clipboard", "{}")
    time.sleep(1.5)
    trial.picture(desk, "history")
    close_all(desk)
    pulse.stop(trial, 2)
    desk.person("wl-copy", "--clear")
    desk.person("pkill", "-x", "wl-copy")
    os.remove(made)


@scenario("a megabyte copied, sixty times", grows=90)
def large_copies(desk, trial):
    made = "/var/tmp/soak/copied"
    pulse = Pulse(desk)
    before, slowest = pss(desk.shell()), 0
    for number in trial.rounds(60, 60):
        with open(made, "w") as file:
            file.write(f"{number}\n" + "a line of text to be copied, and another\n" * 24_000)
        began = time.monotonic()
        desk.copy(source=made)
        desk.ipc("shell", "ping")
        slowest = max(slowest, time.monotonic() - began)
        time.sleep(0.3)
    time.sleep(3)
    most, kept = pss(desk.shell()), desk.environment["HOME"] + "/.local/state/nova/clipboard-history.json"
    trial.note(f"the shell went from {before:.0f} to {most:.0f} MB; the history's file is {os.path.getsize(kept) / 1e6 if os.path.exists(kept) else 0:.0f} MB")
    trial.check(most < before + 60, f"60 copies of a megabyte cost the shell {most - before:.0f} MB")
    pulse.stop(trial, 1)
    desk.person("pkill", "-x", "wl-copy")
    os.remove(made)


@scenario("5,000 apps, and some that are none", allow=[r"no/such/icon"], grows=260)  # of QML's own heap, which Qt gives back late
def apps(desk, trial):
    folder = desk.environment["HOME"] + "/.local/share/applications"
    desk.person("mkdir", "-p", folder)
    for number in range(5000):
        with open(f"{folder}/soak-{number}.desktop", "w") as file:
            file.write(f"[Desktop Entry]\nType=Application\nName=Soak App {number}\nName[de]=Dauerläufer {number}\nComment=Number {number}\nExec=touch /tmp/soak-app-{number}\n"
                       f"Icon={'soak' if number % 2 else '/no/such/icon.svg'}\nCategories=Utility;\nKeywords=a;b;{number};\n")
    os.mkfifo(folder + "/pipe.desktop")
    os.symlink("loop.desktop", folder + "/loop.desktop")
    os.symlink("/dev/zero", folder + "/zero.desktop")
    for name, words in {"empty": b"", "noise": os.urandom(100_000), "long": b"[Desktop Entry]\nName=" + b"N" * 5_000_000 + b"\nExec=true\nType=Application\n"}.items():
        with open(f"{folder}/{name}.desktop", "wb") as file:
            file.write(words)
    pulse = Pulse(desk)
    desk.person("touch", folder)
    desk.settle(30)
    for words in ("soak", "4999", "zzzz"):
        desk.ipc("shell", "summon", "nova.menu", '{"menu":"apps"}')
        time.sleep(1)
        desk.type(words, enter=False)
        time.sleep(1)
        trial.picture(desk, "apps-" + words)
        if words == "4999":
            desk.key("Return")
            trial.check(wait(lambda: os.path.exists("/tmp/soak-app-4999"), 5), "the last app installed does not start from the menu")
        desk.ipc("shell", "hide", "nova.menu")
    pulse.stop(trial, 2)
    desk.person("sh", "-c", f"rm -rf '{folder}'")
    desk.settle(30)
    trial.note(f"the shell with them gone: {pss(desk.shell()):.0f} MB; threads {read(f'/proc/{desk.shell()}/status').split('Threads:')[1].split()[0]}")
