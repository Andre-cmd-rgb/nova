"""A computer in QEMU, driven like a person would: keys, mouse, and a look at
the screen. Commands run in it as root through a port of its own (agent.py),
which systemd starts from a credential in the firmware's tables, so nothing is
ever written to its disk for the tests' sake.

The display is virtio-gpu without 3D, as a runner has no GPU to share: Mesa
then draws on the processor (llvmpipe) into dumb buffers, which Hyprland and
Plasma take. QEMU's standard VGA does not do: it has no GBM.
"""
import base64
import difflib
import json
import os
import pathlib
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

here = pathlib.Path(__file__).resolve().parent
WIDTH, HEIGHT = 1920, 1200

# What QEMU calls a key, where that is not the character itself.
KEYS = {
    "super": "meta_l", "enter": "ret", "return": "ret", "escape": "esc", "space": "spc", "pageup": "pgup", "pagedown": "pgdn",
    " ": "spc", "\n": "ret", "\t": "tab", "-": "minus", "=": "equal", "[": "bracket_left", "]": "bracket_right",
    "\\": "backslash", ";": "semicolon", "'": "apostrophe", "`": "grave_accent", ",": "comma", ".": "dot", "/": "slash",
    "print": "print",
}
SHIFTED = dict(zip('~!@#$%^&*()_+{}|:"<>?', "`1234567890-=[]\\;',./"))


def say(text):
    print(time.strftime("%H:%M:%S"), text, flush=True)


def processor():
    """One without AVX-512, which only some runners have: CachyOS picks its packages by it,
    and a disk made on one runner has to start on the next."""
    return "EPYC-Milan" if "AuthenticAMD" in pathlib.Path("/proc/cpuinfo").read_text() else "Skylake-Client-noTSX-IBRS"


class Failed(Exception):
    pass


class Channel:
    """JSON, a line each way."""

    def __init__(self, link):
        self.link, self.kept = link, b""

    def send(self, **message):
        self.link.settimeout(None)
        self.link.sendall(json.dumps(message).encode() + b"\n")

    def receive(self, timeout):
        self.link.settimeout(timeout)
        while b"\n" not in self.kept:
            part = self.link.recv(1 << 20)
            if not part:
                raise Failed("the virtual machine is gone")
            self.kept += part
        line, self.kept = self.kept.split(b"\n", 1)
        return json.loads(line)


class VM:
    def __init__(self, disk, firmware, work, iso=None, memory="6G", size=(WIDTH, HEIGHT)):
        self.disk, self.firmware, self.iso, self.memory, self.size = disk, firmware, iso, memory, size
        self.work = pathlib.Path(work).resolve()
        self.share = self.work / "share"
        self.shots = self.work / "shots"
        for folder in (self.share, self.shots):
            folder.mkdir(parents=True, exist_ok=True)
        self.process = self.qmp = self.agent = None
        self.count = 0

    # Power

    def start(self):
        self.sockets = pathlib.Path(tempfile.mkdtemp(prefix="nova-vm-"))
        code = next(p for p in ("/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/edk2/x64/OVMF_CODE.4m.fd") if os.path.exists(p))
        unit = (
            "[Unit]\nDescription=The tests' hand\nConditionPathExists=!/etc/initrd-release\nDefaultDependencies=no\n"
            "After=systemd-tmpfiles-setup.service\nConflicts=shutdown.target\nBefore=shutdown.target\n"
            "[Service]\nImportCredential=vm.agent\nExecStart=/usr/bin/python3 ${CREDENTIALS_DIRECTORY}/vm.agent\n"
        )
        credentials = {
            "systemd.extra-unit.vm-agent.service": unit,
            "systemd.unit-dropin.sysinit.target": "[Unit]\nWants=vm-agent.service\n",
            "vm.agent": (here / "agent.py").read_text(),
        }
        args = [
            "qemu-system-x86_64", "-machine", "q35,accel=kvm", "-smp", str(min(os.cpu_count() or 4, 8)), "-m", self.memory,
            "-cpu", processor(),
            "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={code}",
            "-drive", f"if=pflash,format=raw,unit=1,file={self.firmware}",
            "-drive", f"file={self.disk},if=none,id=disk,cache=unsafe,discard=unmap,detect-zeroes=unmap",
            "-device", "virtio-blk-pci,drive=disk,bootindex=1",
            # The second screen is there once VNC asks for a size (plug_screen).
            "-device", f"virtio-vga,id=gpu,max_outputs=2,xres={self.size[0]},yres={self.size[1]}", "-display", "none",
            "-vnc", f"unix:{self.sockets}/screen,display=gpu,head=1",
            "-device", "virtio-tablet-pci", "-device", "virtio-rng-pci",
            "-netdev", "user,id=net", "-device", "virtio-net-pci,netdev=net,id=cable", "-device", "qemu-xhci,id=usb",
            "-audiodev", "none,id=sound", "-device", "intel-hda", "-device", "hda-duplex,audiodev=sound",
            "-virtfs", f"local,path={self.share},mount_tag=share,security_model=none",
            "-device", "virtio-serial-pci", "-chardev", f"socket,id=agent,path={self.sockets}/agent,server=on,wait=off",
            "-device", "virtserialport,chardev=agent,name=vm.agent",
            "-qmp", f"unix:{self.sockets}/qmp,server=on,wait=off", "-monitor", "none", "-serial", f"file:{self.work}/serial.log",
        ]
        for name, value in credentials.items():
            coded = base64.b64encode(value.encode()).decode()
            args += ["-smbios", f"type=11,value=io.systemd.credential.binary:{name}={coded}"]
        if self.iso:
            args += ["-drive", f"file={self.iso},media=cdrom,if=none,id=iso,readonly=on",
                     "-device", "ide-cd,drive=iso,bootindex=0"]
        with (self.work / "qemu.log").open("a") as log:
            self.process = subprocess.Popen(args, stdin=subprocess.DEVNULL, stderr=log)
        self.qmp = self._connect("qmp")
        self.qmp.receive(30)
        self.command("qmp_capabilities")
        self.agent = self._connect("agent")

    def _connect(self, name):
        for _ in range(100):
            if self.process.poll() is not None:
                raise Failed(f"QEMU ended with {self.process.returncode}: {(self.work / 'qemu.log').read_text()[-2000:]}")
            try:
                link = socket.socket(socket.AF_UNIX)
                link.connect(str(self.sockets / name))
                return Channel(link)
            except OSError:
                time.sleep(0.1)
        raise Failed(f"QEMU opened no {name} socket")

    def command(self, name, /, **arguments):
        self.qmp.send(execute=name, arguments=arguments)
        while True:
            reply = self.qmp.receive(60)
            if "return" in reply:
                return reply["return"]
            if "error" in reply:
                raise Failed(f"{name}: {reply['error']['desc']}")

    def booted(self, timeout=180):
        """Waits until the system answers; a boot's first answer is its agent's greeting."""
        end = time.time() + timeout
        while True:
            try:
                if self.agent.receive(max(1, end - time.time())).get("ready"):
                    break
            except (TimeoutError, ValueError):
                if time.time() > end:
                    raise Failed(f"no answer from the system within {timeout} s")
        self.run("mkdir -p /run/vm && mount -t 9p -o trans=virtio,version=9p2000.L,msize=262144 share /run/vm")

    def boot(self, timeout=180):
        self.start()
        self.booted(timeout)

    def reboot(self, timeout=180):
        self.run("systemctl --no-block reboot")
        self.booted(timeout)

    def off(self, timeout=90):
        """Shut down as the power button would."""
        if self.process and self.process.poll() is None:
            self.run("sync; systemctl --no-block poweroff")
            self.process.wait(timeout)

    def pull_the_plug(self):
        if self.process and self.process.poll() is None:
            self.process.kill()
            self.process.wait()

    # What is plugged in

    def cable(self, in_):
        """The network's."""
        self.command("set_link", name="cable", up=in_)

    def plug_screen(self, width, height):
        """A second one, of this size. QEMU takes that from whoever looks at it over VNC."""
        link = socket.socket(socket.AF_UNIX)
        link.settimeout(10)
        link.connect(str(self.sockets / "screen"))
        with link, link.makefile("rb") as said:
            link.sendall(said.read(12))  # the version it speaks
            said.read(said.read(1)[0])
            link.sendall(b"\1")  # no password
            if said.read(4) != bytes(4):
                raise Failed("QEMU's VNC lets nobody in")
            link.sendall(b"\1")
            said.read(20)
            said.read(struct.unpack(">I", said.read(4))[0])
            link.sendall(struct.pack(">BxHi", 2, 1, -308))  # may change the size
            link.sendall(struct.pack(">BxHHBxIHHHHI", 251, width, height, 1, 0, 0, 0, width, height, 0))
            time.sleep(1)

    def unplug_screen(self):
        self.plug_screen(0, 0)

    def plug_stick(self, name):
        """A USB stick called this, with a picture on it."""
        image = self.work / "stick.img"
        subprocess.run(["truncate", "-s", "256M", image], check=True)
        subprocess.run(["mkfs.vfat", "-n", name, image], check=True, capture_output=True)
        subprocess.run(["convert", "-size", "800x500", "gradient:#7fd1c7-#27485c", self.work / "beach.jpg"], check=True)
        subprocess.run(["mcopy", "-i", image, self.work / "beach.jpg", "::Beach.jpg"], check=True)
        self.command("blockdev-add", **{"node-name": "stick", "driver": "raw", "file": {"driver": "file", "filename": str(image)}})
        self.command("device_add", driver="usb-storage", id="stick", drive="stick", bus="usb.0", removable=True)

    def unplug_stick(self):
        self.command("device_del", id="stick")

    # Commands

    def run(self, command, timeout=60, check=True, log=None):
        """Runs as root, and gives what it printed. log: a file it is also written to as it comes."""
        self.count += 1
        self.agent.send(id=self.count, run=command, timeout=timeout)
        out, file = [], open(log, "a") if log else None
        while True:
            reply = self.agent.receive(timeout + 30)
            if reply.get("id") != self.count:
                continue
            if "out" in reply:
                out.append(reply["out"])
                if file:
                    file.write(reply["out"])
                    file.flush()
                continue
            self.status = reply["status"]
            break
        text = "".join(out)
        if check and self.status != 0:
            raise Failed(f"{command[:300]}\nended with {self.status}:\n{text[-4000:]}")
        return text

    def ok(self, command, timeout=60):
        self.run(command, timeout, check=False)
        return self.status == 0

    def wait(self, command, timeout=30, what=None):
        """Until the command succeeds."""
        end = time.time() + timeout
        while not self.ok(command):
            if time.time() > end:
                raise Failed(f"not within {timeout} s: {what or command}")
            time.sleep(0.3)

    # Hands

    def _input(self, *events):
        self.command("input-send-event", events=list(events))

    def _key(self, name, down):
        name = KEYS.get(name, name)
        self._input({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": name}}})

    def key(self, chord, pause=0.05):
        """One key, or a chord: "enter", "super+t"."""
        keys = chord.lower().split("+")
        for name in keys:
            self._key(name, True)
            time.sleep(0.02)
        for name in reversed(keys):
            self._key(name, False)
        time.sleep(pause)

    def type(self, text, pause=0.03):
        for character in text:
            if character in SHIFTED:
                self.key("shift+" + KEYS.get(SHIFTED[character], SHIFTED[character]), pause)
            elif character.isupper():
                self.key("shift+" + character, pause)
            else:
                self.key(KEYS.get(character, character), pause)

    def move(self, x, y):
        """To a place on the screen, in its pixels."""
        self._input(*({"type": "abs", "data": {"axis": axis, "value": int(at * 32767 / size)}}
                      for axis, at, size in (("x", x, self.size[0]), ("y", y, self.size[1]))))
        time.sleep(0.05)

    def click(self, x, y, button="left"):
        self.move(x, y)
        for down in (True, False):
            self._input({"type": "btn", "data": {"down": down, "button": button}})
            time.sleep(0.05)

    def drag(self, x, y, to_x, to_y):
        self.move(x, y)
        self._input({"type": "btn", "data": {"down": True, "button": "left"}})
        for step in range(1, 11):
            self.move(x + (to_x - x) * step // 10, y + (to_y - y) * step // 10)
        self._input({"type": "btn", "data": {"down": False, "button": "left"}})

    def click_on(self, text, beside=None, button="left", timeout=20):
        """On what is written there; with beside, the one nearest to the right of that."""
        end = time.time() + timeout
        while not (at := self.find(text, beside)):
            if time.time() > end:
                seen = " | ".join(" ".join(word for word, _, _ in line) for line in self.written_now())
                raise Failed(f"{text!r} is not on the screen" + (f" beside {beside!r}" if beside else "") + f", where it says: {seen}")
        say(f"click: {text} at {at[0]}, {at[1]}")
        self.click(*at, button)

    # Eyes

    def find(self, text, beside=None):
        """Where this is written on the screen, or None."""
        lines = self.written_now()
        places = written(lines, text)
        if beside:
            here = written(lines, beside)
            places = sorted((x - here[0][0], x, y) for x, y in places if here and x > here[0][0] and abs(y - here[0][1]) < 30)
            places = [place[1:] for place in places]
        return places[0] if places else None

    def written_now(self):
        """The lines on the screen, each a list of words and the middle of each.
        Read twice, as light text on dark and the other way round."""
        self.look(self.work / "read.png")
        readers = []
        for name, how in (("as-it-is", []), ("turned", ["-negate"])):
            file = self.work / f"read-{name}.png"
            subprocess.run(["convert", self.work / "read.png", "-colorspace", "Gray", *how, "-resize", "250%", file], check=True)
            readers.append(subprocess.Popen(["tesseract", file, "-", "--psm", "11", "tsv"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True))
        lines = {}
        for number, reader in enumerate(readers):
            for row in reader.communicate()[0].splitlines()[1:]:
                part = row.split("\t")
                if len(part) == 12 and part[11].strip():
                    left, top, width, height = (int(float(value) / 2.5) for value in part[6:10])
                    lines.setdefault((number, *part[2:5]), []).append((part[11], left + width // 2, top + height // 2))
        return list(lines.values())

    def look(self, file, screen=0):
        self.command("screendump", filename=str(file), format="png", device="gpu", head=screen)

    def still(self, timeout=15, quiet=1.0):
        """Until nothing on the screen has moved for a while. Gives up quietly: a clock or a caret may not rest."""
        now, seen, since, end = self.work / "now.ppm", None, time.time(), time.time() + timeout
        while time.time() < end:
            self.command("screendump", filename=str(now))
            picture = now.read_bytes()
            if picture != seen:
                seen, since = picture, time.time()
            elif time.time() - since >= quiet:
                return True
            time.sleep(0.15)
        return False

    def shot(self, name, still=True, timeout=15, screen=0):
        if still:
            self.still(timeout)
        number = len(list(self.shots.glob("*.png"))) + 1
        file = self.shots / f"{number:02}-{name.lower().replace(' ', '-')}.png"
        self.look(file, screen)
        say(f"picture: {file.name}")
        return file


def written(lines, text):
    """The middle of each place where the lines say this, the best first: letters
    are misread here and there, and words run together."""
    wanted, places = "".join(text.lower().split()), []
    for line in lines:
        for first in range(len(line)):
            for last in range(first, min(first + len(text.split()), len(line))):
                words = line[first:last + 1]
                like = difflib.SequenceMatcher(None, wanted, "".join(word.lower() for word, _, _ in words)).ratio()
                if like > 0.85:
                    places.append((-like, words[0][2], (words[0][1] + words[-1][1]) // 2))
    return [(x, y) for _, y, x in sorted(places)]


def overlay(base, work):
    """A disk of this test's own over a base that stays as it is, and its firmware's memory."""
    base, work = pathlib.Path(base), pathlib.Path(work)
    work.mkdir(parents=True, exist_ok=True)
    disk = work / "disk.qcow2"
    subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2", "-b", str(base / "disk.qcow2"), str(disk)], check=True)
    firmware = work / "firmware.fd"
    shutil.copyfile(base / "firmware.fd", firmware)
    return disk, firmware


if __name__ == "__main__":
    sys.exit("vm.py: a library; see ci/vm/base and ci/vm/test")
