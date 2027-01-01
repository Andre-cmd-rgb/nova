"""A computer with Nova on it, to measure: its own systemd, D-Bus and login, a
real Hyprland on a display the kernel makes up (vkms) and a keyboard it makes
up too (uinput). The runner has no GPU, so Mesa draws on the processor.
"""
import fcntl
import json
import os
import pathlib
import re
import socket
import struct
import subprocess
import threading
import time

here = pathlib.Path(__file__).resolve().parent
USER = "sam"
HOST = pathlib.Path("/proc/1/root")

KEYS = {"super": 125, "ctrl": 29, "alt": 56, "shift": 42, "space": 57, "escape": 1, "enter": 28, "k": 37, "comma": 51,
        "a": 30, "b": 48, "d": 32, "e": 18, "l": 38, "p": 25, "t": 20, "v": 47, "w": 17}


def host(*command):
    """Runs on the runner itself, whose kernel this is."""
    return subprocess.run(["nsenter", "-t", "1", "-m", "-u", "-i", "-n", "--", *command], check=True, capture_output=True, text=True).stdout


def display(name):
    """A display of the kernel's own, as /dev/dri/cardN."""
    base = pathlib.Path("/sys/kernel/config/vkms") / name
    for part in ("", "planes/main", "planes/cursor", "crtcs/crtc", "encoders/encoder", "connectors/panel"):
        (base / part).mkdir()
    (base / "planes/main/type").write_text("1")
    (base / "planes/cursor/type").write_text("2")
    for part in ("planes/main", "planes/cursor", "encoders/encoder"):
        (base / part / "possible_crtcs/crtc").symlink_to(base / "crtcs/crtc")
    (base / "connectors/panel/possible_encoders/encoder").symlink_to(base / "encoders/encoder")
    before = set(pathlib.Path("/dev/dri").glob("card*"))
    (base / "enabled").write_text("1")
    for _ in range(50):
        new = set(pathlib.Path("/dev/dri").glob("card*")) - before
        if new:
            return str(new.pop())
        time.sleep(0.1)
    raise RuntimeError("no display came")


class Keyboard:
    """A keyboard of the kernel's own: what is pressed comes as from a real one."""

    def __init__(self, name):
        self.file = os.open("/dev/uinput", os.O_WRONLY)
        fcntl.ioctl(self.file, 0x40045564, 1)  # UI_SET_EVBIT, EV_KEY
        for key in range(1, 249):
            fcntl.ioctl(self.file, 0x40045565, key)  # UI_SET_KEYBIT
        fcntl.ioctl(self.file, 0x405C5503, struct.pack("4H80sI", 3, 1, 1, 1, f"{name} keyboard".encode(), 0))  # UI_DEV_SETUP
        fcntl.ioctl(self.file, 0x5501)  # UI_DEV_CREATE
        sysname = fcntl.ioctl(self.file, 0x8040552C, bytes(64)).rstrip(b"\0").decode()  # UI_GET_SYSNAME
        time.sleep(0.5)
        self.node = "/dev/input/" + next(pathlib.Path(f"/sys/devices/virtual/input/{sysname}").glob("event*")).name

    def _send(self, key, down):
        for kind, code, value in ((1, key, down), (0, 0, 0)):
            os.write(self.file, struct.pack("qqHHi", 0, 0, kind, code, value))

    def press(self, chord):
        """Gives the moment the last key of the chord went down."""
        keys = [KEYS[name] for name in chord.split("+")]
        for key in keys[:-1]:
            self._send(key, 1)
        pressed = time.monotonic()
        self._send(keys[-1], 1)
        for key in reversed(keys):
            self._send(key, 0)
        return pressed


class Computer:
    def __init__(self, name):
        self.name = name
        self.run_dir = pathlib.Path(f"/perf/{name}/run")
        self.cgroup = HOST / f"sys/fs/cgroup/perf-{name}"
        self.events = []  # (moment, event) from Hyprland
        self.heard = threading.Condition()

    def start(self):
        self.keyboard = Keyboard(self.name)
        self.log = open(f"/tmp/perf-{self.name}.log", "w")
        self.boot = subprocess.Popen([here / "boot", self.name, display(self.name), self.keyboard.node], stdout=self.log, stderr=self.log)
        self.started = time.monotonic()
        for _ in range(100):
            children = pathlib.Path(f"/proc/{self.boot.pid}/task/{self.boot.pid}/children").read_text().split()
            if children and "systemd" in os.readlink(f"/proc/{children[0]}/exe"):
                self.first = children[0]
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("systemd did not start:\n" + pathlib.Path(self.log.name).read_text())
        threading.Thread(target=self._listen, daemon=True).start()

    def root(self, *command, check=True, timeout=60):
        done = subprocess.run(["nsenter", "-t", self.first, "-m", "-u", "-i", "-n", "-p", "-C", "--", *command],
                              capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        if check and done.returncode:
            raise RuntimeError(f"{' '.join(command)}: {done.returncode}\n{done.stdout}{done.stderr}")
        return done.stdout

    def user(self, command, **options):
        """A shell command as the person logged in, with the session's environment."""
        found = self.root("runuser", "-u", USER, "--", "env", f"XDG_RUNTIME_DIR=/run/user/{self.uid}", "systemctl", "--user", "show-environment")
        words = [line for line in found.splitlines() if re.match(r"\w+=[^$]", line)]
        return self.root("runuser", "-u", USER, "--", "env", *words, "sh", "-c", command, **options)

    @property
    def uid(self):
        import pwd
        return pwd.getpwnam(USER).pw_uid

    def _listen(self):
        """Hyprland's events, each with the moment it came."""
        while True:
            found = list(self.run_dir.glob(f"user/{self.uid}/hypr/*/.socket2.sock"))
            if found:
                try:
                    link = socket.socket(socket.AF_UNIX)
                    link.connect(str(found[0]))
                    break
                except OSError:
                    pass
            time.sleep(0.005)
        kept = b""
        while part := link.recv(1 << 16):
            now = time.monotonic()
            *lines, kept = (kept + part).split(b"\n")
            with self.heard:
                self.events += [(now, line.decode(errors="replace")) for line in lines]
                self.heard.notify_all()

    def wait(self, event, since=0.0, timeout=10):
        """The moment the first event that matches came, from <since> on."""
        end = time.monotonic() + timeout
        with self.heard:
            while True:
                for moment, text in self.events:
                    if moment >= since and re.search(event, text):
                        return moment
                if not self.heard.wait(end - time.monotonic()):
                    raise TimeoutError(f"{self.name}: no {event} within {timeout} s")

    def processes(self):
        """Every process of this computer, by its number out here: (pid, command line, unit)."""
        found = []
        for file in self.cgroup.glob("**/cgroup.procs"):
            for pid in file.read_text().split():
                try:
                    line = pathlib.Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ").decode(errors="replace").strip()
                except OSError:
                    continue
                found.append((int(pid), line, file.parent.name))
        return sorted(found)
