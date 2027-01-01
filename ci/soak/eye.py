"""Looks at every screen as fast as the compositor draws it, and says when it
sees what it must not: a colour only the desktop has, while the screen is
locked.

  eye.py <wayland socket> <folder>

While <folder>/forbid exists, a frame with one of COLOURS in it is kept as
<folder>/seen-<n>.ppm and counted; while <folder>/keep exists, every frame
unlike the one before it is kept too, sixty at most. <folder>/eye.json has the
counts, written anew about once a second and as it ends (SIGTERM).

It speaks Wayland itself, as no client there is starts looking at a screen in
the moment it is plugged in. Each screen has a connection of its own: one that
goes while a frame of it is asked for costs the connection that asked.
"""
import json
import mmap
import os
import signal
import socket
import struct
import sys
import threading
import time
import zlib

# What paint.qml and the wallpaper (scenarios/__init__.py) are drawn in, as
# which of blue, green and red are strong. A window may be a little seen
# through, so near is enough. The wallpaper has stripes of two colours: in the
# lock screen's own picture of it, blurred, neither is left.
COLOURS = {"the window": (1, 0, 1), "the wallpaper": (1, 1, 0)}
STRONG = bytes(value >= 0xC0 for value in range(256))
WEAK = bytes(value <= 0x40 for value in range(256))
ENOUGH = 0.002  # of the screen


class Gone(Exception):
    pass


class Wire:
    """One connection to the compositor."""

    def __init__(self, path):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.connect(path)
        self.buffer, self.last_id = b"", 1
        self.handlers = {1: self.on_display}
        self.registry = self.new(self.on_registry)
        self.send(1, 1, struct.pack("I", self.registry))

    def new(self, handler=None):
        self.last_id += 1
        self.handlers[self.last_id] = handler
        return self.last_id

    def send(self, target, opcode, body=b"", fds=()):
        message = struct.pack("II", target, (8 + len(body)) << 16 | opcode) + body
        if fds:
            socket.send_fds(self.socket, [message], list(fds))
        else:
            self.socket.sendall(message)

    def bind(self, name, interface, version, handler=None):
        made, raw = self.new(handler), interface.encode() + b"\0"
        self.send(self.registry, 0, struct.pack("II", name, len(raw)) + raw + b"\0" * (-len(raw) % 4) + struct.pack("II", version, made))
        return made

    def run(self):
        while data := self.socket.recv(65536):
            self.buffer += data
            while len(self.buffer) >= 8:
                target, word = struct.unpack_from("II", self.buffer)
                size = word >> 16
                if len(self.buffer) < size:
                    break
                body, self.buffer = self.buffer[8:size], self.buffer[size:]
                if handler := self.handlers.get(target):
                    handler(word & 0xFFFF, body)
        raise Gone("the compositor hung up")

    def on_display(self, opcode, body):
        if opcode == 0:
            target, code, length = struct.unpack_from("III", body)
            raise Gone(f"object {target}, error {code}: {body[12:12 + length - 1].decode(errors='replace')}")
        self.handlers.pop(struct.unpack("I", body)[0], None)

    def on_registry(self, opcode, body):
        name, = struct.unpack_from("I", body)
        if opcode == 1:
            self.on_gone(name)
            return
        length, = struct.unpack_from("I", body, 4)
        version, = struct.unpack_from("I", body, 8 + length + (-length % 4))
        self.on_there(name, body[8:8 + length - 1].decode(), version)


class Lookout(Wire):
    """Sees the screens come and go, and has a Look at each."""

    def __init__(self, path, folder):
        self.path, self.folder = path, folder
        self.screens = set()
        self.counts, self.seen, self.kept = {}, [], 0
        self.guard = threading.RLock()
        super().__init__(path)

    def on_there(self, name, interface, version):
        if interface == "wl_output":
            self.screens.add(name)
            threading.Thread(target=self.watch, args=(name,), daemon=True).start()

    def on_gone(self, name):
        self.screens.discard(name)

    def watch(self, name):
        while name in self.screens:
            try:
                Look(self, name).run()
            except (Gone, OSError) as why:
                time.sleep(0.02)
                if name in self.screens:
                    self.count(f"#{name}", "lost", str(why))

    def count(self, screen, what, why=None):
        with self.guard:
            count = self.counts.setdefault(screen, {"frames": 0, "judged": 0, "seen": 0, "lost": 0})
            count[what] += 1
            if why:
                count["why"] = why

    def write(self):
        with self.guard:
            with open(self.folder + "/eye.json.new", "w") as file:
                json.dump({"screens": self.counts, "seen": self.seen}, file)
            os.replace(self.folder + "/eye.json.new", self.folder + "/eye.json")


class Look(Wire):
    """One screen's frames, one after the other, in two buffers by turns: the
    next is asked for before this one is judged."""

    def __init__(self, lookout, screen):
        self.lookout, self.screen, self.name = lookout, screen, f"#{screen}"
        self.shm = self.manager = self.output = None
        self.shape, self.buffers, self.turn, self.first, self.last = None, [], 0, True, 0
        super().__init__(lookout.path)

    def on_gone(self, name):
        if name == self.screen:
            raise Gone("the screen went")

    def on_there(self, name, interface, version):
        if interface == "wl_shm":
            self.shm = self.bind(name, interface, 1)
        elif interface == "zwlr_screencopy_manager_v1":
            self.manager = self.bind(name, interface, 3)
        elif name == self.screen:
            self.output = self.bind(name, interface, min(4, version), self.on_output)
        else:
            return
        if self.shm and self.manager and self.output:
            self.ask()

    def on_output(self, opcode, body):
        if opcode == 4:
            length, = struct.unpack_from("I", body)
            self.name = body[4:4 + length - 1].decode()

    def ask(self):
        frame = self.new(lambda opcode, body: self.on_frame(frame, opcode, body))
        self.send(self.manager, 0, struct.pack("IiI", frame, 0, self.output))

    def on_frame(self, frame, opcode, body):
        if opcode == 0:
            shape = struct.unpack("IIII", body)
            if self.shape != shape:
                self.shape, self.buffers = shape, [self.make_buffer(shape) for _ in range(2)]
        elif opcode == 6:
            # The first as it stands, and then each that is drawn anew.
            self.send(frame, 0 if self.first else 2, struct.pack("I", self.buffers[self.turn][0]))
            self.first = False
        elif opcode in (2, 3):
            self.send(frame, 1)
            shape, pixels, at = self.shape, self.buffers[self.turn][1], time.monotonic()
            self.turn ^= 1
            if opcode == 3:
                self.first = True
                time.sleep(0.005)
            self.ask()
            if opcode == 2:
                self.judge(shape, pixels, at)

    def make_buffer(self, shape):
        kind, width, height, stride = shape
        fd = os.memfd_create("eye")
        os.ftruncate(fd, stride * height)
        pool = self.new()
        self.send(self.shm, 0, struct.pack("Ii", pool, stride * height), [fd])
        pixels = mmap.mmap(fd, stride * height)
        os.close(fd)
        buffer = self.new()
        self.send(pool, 0, struct.pack("IiiiiI", buffer, 0, width, height, stride, kind))
        self.send(pool, 1)
        return buffer, pixels

    def forbidden(self, at):
        """Whether the desktop may not show in a frame that came <at>: one
        drawn before it was forbidden, or after that ended, says nothing."""
        try:
            with open(self.lookout.folder + "/forbid") as file:
                return at > float(file.read() or "inf") + 0.05
        except OSError:
            return False

    @staticmethod
    def shows(pixels):
        """Which colour of the desktop's is there, in every fourth pixel."""
        blue, green, red = (pixels[channel::16] for channel in range(3))
        for what, strong in COLOURS.items():
            found = -1
            for channel, wanted in zip((blue, green, red), strong):
                found &= int.from_bytes(channel.translate(STRONG if wanted else WEAK), "little")
            if found.bit_count() > len(blue) * ENOUGH:
                return what
        return None

    def judge(self, shape, pixels, at):
        eye = self.lookout
        eye.count(self.name, "frames")
        if self.forbidden(at):
            eye.count(self.name, "judged")
            what = self.shows(pixels)
            if what and self.forbidden(at):
                eye.count(self.name, "seen")
                with eye.guard:
                    picture = f"{eye.folder}/seen-{len(eye.seen)}.ppm"
                    eye.seen.append({"screen": self.name, "what": what, "at": time.time(), "picture": picture})
                    keep = len(eye.seen) <= 12
                if keep:
                    self.save(shape, pixels, picture)
        if eye.kept < 60 and os.path.exists(eye.folder + "/keep"):
            now = zlib.crc32(pixels)
            if now != self.last:
                self.last = now
                with eye.guard:
                    eye.kept += 1
                    picture = f"{eye.folder}/frame-{eye.kept:02}-{self.name}.ppm"
                self.save(shape, pixels, picture)

    @staticmethod
    def save(shape, pixels, path):
        _, width, height, stride = shape
        raw = pixels[:]
        if stride != width * 4:
            raw = b"".join(raw[y * stride:y * stride + width * 4] for y in range(height))
        out = bytearray(width * height * 3)
        out[0::3], out[1::3], out[2::3] = raw[2::4], raw[1::4], raw[0::4]
        with open(path, "wb") as file:
            file.write(b"P6\n%d %d\n255\n" % (width, height) + out)


def main():
    lookout = Lookout(sys.argv[1], sys.argv[2])

    def end(*_):
        lookout.write()
        os._exit(0)

    def note():
        while True:
            time.sleep(1)
            lookout.write()

    signal.signal(signal.SIGTERM, end)
    threading.Thread(target=note, daemon=True).start()
    try:
        lookout.run()
    except Gone as why:
        lookout.count("all", "lost", str(why))
        lookout.write()
        sys.exit(1)


if __name__ == "__main__":
    main()
