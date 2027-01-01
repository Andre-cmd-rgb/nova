"""Looks at every screen as fast as the compositor draws it, and says when it
sees what it must not: a colour only the desktop has, while the screen is
locked.

  eye.py <wayland socket> <folder>

While <folder>/forbid exists, a frame with a run of one of COLOURS in it is
kept as <folder>/seen-<n>.ppm and counted; while <folder>/keep exists, every
frame unlike the one before it is kept too, sixty at most. <folder>/eye.json
has the counts, written anew about once a second and as it ends (SIGTERM).

It speaks Wayland itself, as no client there is starts looking at a screen in
the moment it is plugged in.
"""
import json
import mmap
import os
import signal
import socket
import struct
import sys
import time
import zlib

# A window's magenta and the wallpaper's cyan (desktop.py) as they lie in
# memory: blue first or red first, the unused byte 0 or 255.
COLOURS = {
    "the window": (b"\xff\x00\xff\xff", b"\xff\x00\xff\x00"),
    "the wallpaper": (b"\xff\xff\x00\xff", b"\xff\xff\x00\x00", b"\x00\xff\xff\xff", b"\x00\xff\xff\x00"),
}
RUN = 24  # pixels in a row


class Eye:
    def __init__(self, path, folder):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.connect(path)
        self.folder = folder
        self.buffer = b""
        self.last_id = 1
        self.handlers = {1: self.on_display}
        self.outputs = {}  # the registry's name -> {"id", "name", ...}
        self.shm = self.manager = None
        self.counts = {}
        self.seen = []
        self.kept = 0
        self.written = 0
        self.registry = self.new(self.on_registry)
        self.send(1, 1, struct.pack("I", self.registry))

    # ------------------------------------------------------------ the wire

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

    @staticmethod
    def string(text):
        raw = text.encode() + b"\0"
        return struct.pack("I", len(raw)) + raw + b"\0" * (-len(raw) % 4)

    def run(self):
        while True:
            data = self.socket.recv(65536)
            if not data:
                return
            self.buffer += data
            while len(self.buffer) >= 8:
                target, word = struct.unpack_from("II", self.buffer)
                size = word >> 16
                if len(self.buffer) < size:
                    break
                body, self.buffer = self.buffer[8:size], self.buffer[size:]
                handler = self.handlers.get(target)
                if handler:
                    handler(word & 0xFFFF, body)
            if time.monotonic() - self.written > 1:
                self.write()

    def on_display(self, opcode, body):
        if opcode == 0:
            target, code, length = struct.unpack_from("III", body)
            raise SystemExit(f"eye: the compositor says: object {target}, error {code}: {body[12:12 + length]}")
        if opcode == 1:
            self.handlers.pop(struct.unpack("I", body)[0], None)

    def on_registry(self, opcode, body):
        name, = struct.unpack_from("I", body)
        if opcode == 1:
            self.outputs.pop(name, None)
            return
        length, = struct.unpack_from("I", body, 4)
        interface = body[8:8 + length - 1].decode()
        version, = struct.unpack_from("I", body, 8 + length + (-length % 4))

        def bind(wanted, handler=None):
            made = self.new(handler)
            self.send(self.registry, 0, struct.pack("I", name) + self.string(interface) + struct.pack("II", min(wanted, version), made))
            return made

        if interface == "wl_shm":
            self.shm = bind(1)
        elif interface == "zwlr_screencopy_manager_v1":
            self.manager = bind(3)
        elif interface == "wl_output":
            output = {"global": name, "name": f"#{name}", "pool": None, "last": 0}
            output["id"] = bind(4, lambda op, data: self.on_output(output, op, data))
            self.outputs[name] = output
        if self.shm and self.manager:
            for output in self.outputs.values():
                if "frame" not in output:
                    self.look(output)

    def on_output(self, output, opcode, body):
        if opcode == 4:
            length, = struct.unpack_from("I", body)
            output["name"] = body[4:4 + length - 1].decode()

    # ---------------------------------------------------------- the frames

    def look(self, output):
        output["forbidden"] = os.path.exists(self.folder + "/forbid")
        frame = output["frame"] = self.new(lambda op, data: self.on_frame(output, frame, op, data))
        self.send(self.manager, 0, struct.pack("IiI", frame, 0, output["id"]))

    def on_frame(self, output, frame, opcode, body):
        if opcode == 0:
            shape = struct.unpack("IIII", body)
            if output["pool"] is None or output["shape"] != shape:
                self.make_buffer(output, shape)
        elif opcode == 6:
            self.send(frame, 0, struct.pack("I", output["buffer"]))
        elif opcode in (2, 3):
            self.send(frame, 1)
            if opcode == 2:
                self.judge(output)
            if output["global"] in self.outputs:
                if opcode == 3:
                    time.sleep(0.005)
                self.look(output)

    def make_buffer(self, output, shape):
        _, _, height, stride = shape
        fd = os.memfd_create("eye")
        os.ftruncate(fd, stride * height)
        pool = self.new()
        self.send(self.shm, 0, struct.pack("Ii", pool, stride * height), [fd])
        output["pool"] = mmap.mmap(fd, stride * height)
        os.close(fd)
        output["buffer"] = self.new()
        self.send(pool, 0, struct.pack("IiiiiI", output["buffer"], 0, shape[1], height, stride, shape[0]))
        self.send(pool, 1)
        output["shape"] = shape

    def judge(self, output):
        name = output["name"]
        count = self.counts.setdefault(name, {"frames": 0, "judged": 0, "seen": 0})
        count["frames"] += 1
        pixels = output["pool"]
        # Asked for and drawn while it held: a lock let go meanwhile is no leak.
        if output["forbidden"] and os.path.exists(self.folder + "/forbid"):
            count["judged"] += 1
            for what, patterns in COLOURS.items():
                if any(pixels.find(pattern * RUN) >= 0 for pattern in patterns):
                    count["seen"] += 1
                    picture = f"{self.folder}/seen-{len(self.seen)}.ppm"
                    self.seen.append({"screen": name, "what": what, "at": time.time(), "picture": picture})
                    if len(self.seen) <= 12:
                        self.save(output, picture)
                    self.write()
                    break
        if self.kept < 60 and os.path.exists(self.folder + "/keep"):
            now = zlib.crc32(pixels)
            if now != output["last"]:
                output["last"] = now
                self.save(output, f"{self.folder}/frame-{self.kept:02}-{name}.ppm")
                self.kept += 1

    @staticmethod
    def save(output, path):
        _, width, height, stride = output["shape"]
        raw = output["pool"][:]
        if stride != width * 4:
            raw = b"".join(raw[y * stride:y * stride + width * 4] for y in range(height))
        out = bytearray(width * height * 3)
        out[0::3], out[1::3], out[2::3] = raw[2::4], raw[1::4], raw[0::4]
        with open(path, "wb") as file:
            file.write(b"P6\n%d %d\n255\n" % (width, height) + out)

    def write(self):
        self.written = time.monotonic()
        with open(self.folder + "/eye.json.new", "w") as file:
            json.dump({"screens": self.counts, "seen": self.seen}, file)
        os.replace(self.folder + "/eye.json.new", self.folder + "/eye.json")


def main():
    eye = Eye(sys.argv[1], sys.argv[2])

    def end(*_):
        eye.write()
        os._exit(0)

    signal.signal(signal.SIGTERM, end)
    eye.run()


main()
