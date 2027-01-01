"""What a computer does while nobody touches it, from the kernel's own
tracing: every time one of its threads is woken and by whom, every program it
starts, every file event it reads, every picture it gives the display. Nothing
runs meanwhile to take it down; the kernel keeps it until the end.
"""
import collections
import os
import pathlib
import re
import time

TRACING = pathlib.Path("/sys/kernel/tracing")
LINE = re.compile(r"^\s*(.+)-(\d+)\s+\[\d+\]\s+(\S+)\s+([\d.]+): (\w+)[:(] ?(.*)$")

ATOMIC = 0xC03864BC  # DRM_IOCTL_MODE_ATOMIC, which hands a picture to the display

Wake = collections.namedtuple("Wake", "at thread name by")
Start = collections.namedtuple("Start", "at pid by file")


def is_inotify(file):
    try:
        return os.readlink(file) == "anon_inode:inotify"
    except OSError:
        return False


class Trace:
    def __init__(self, computer):
        self.computer = computer
        self.dir = TRACING / "instances" / computer.name
        self.dir.mkdir(exist_ok=True)
        (self.dir / "buffer_size_kb").write_text("16384")
        (self.dir / "options/event-fork").write_text("1")
        (self.dir / "tracing_on").write_text("0")
        for event in ("sched/sched_waking", "sched/sched_process_exec"):
            (self.dir / "events" / event / "enable").write_text("1")
        ioctls = self.dir / "events/syscalls/sys_enter_ioctl"
        (ioctls / "filter").write_text(f"cmd == {ATOMIC}")
        (ioctls / "enable").write_text("1")

    def start(self):
        threads = [str(thread) for thread in self.computer.names()]
        for i in range(0, len(threads), 200):
            with open(self.dir / "set_event_pid", "w" if i == 0 else "a") as file:
                file.write(" ".join(threads[i:i + 200]))
        # File events are read from inotify: by which thread, and from which of its files.
        self.inotify = {(int(thread), int(file.name)) for thread in threads for file in pathlib.Path(f"/proc/{thread}/fd").glob("*") if is_inotify(file)}
        reads = self.dir / "events/syscalls/sys_enter_read"
        (reads / "filter").write_text(" || ".join(f"fd == {fd}" for fd in sorted({fd for _, fd in self.inotify})) or "fd == -1")
        (reads / "enable").write_text("1")
        (self.dir / "trace").write_text("")
        (self.dir / "tracing_on").write_text("1")
        self.began = time.monotonic()

    def stop(self):
        (self.dir / "tracing_on").write_text("0")
        self.seconds = time.monotonic() - self.began
        self.wakes, self.starts, self.file_events, self.pictures = [], [], collections.Counter(), []
        first = None
        for line in (self.dir / "trace").read_text(errors="replace").splitlines():
            if line.startswith("#"):
                if "entries-in-buffer" in line:
                    kept, written = re.search(r"(\d+)/(\d+)", line).groups()
                    if kept != written:
                        raise RuntimeError(f"the trace lost {int(written) - int(kept)} of {written} events")
                continue
            found = LINE.match(line)
            if not found:
                continue
            who, by, flags, at, event, rest = found.groups()
            at, by = float(at), int(by)
            first = first or at
            if event == "sched_waking":
                comm, pid = re.match(r"comm=(.*) pid=(\d+) prio=", rest).groups()
                # Woken out of an interrupt: a timer that ran out, or a device.
                self.wakes.append(Wake(at - first, int(pid), comm, "a timer" if flags[2] in "hHzZs" else f"{who}"))
            elif event == "sched_process_exec":
                file = re.match(r"filename=(.*) pid=(\d+)", rest)
                self.starts.append(Start(at - first, int(file[2]), who, file[1]))
            elif event == "sys_read" and (by, int(rest.split(",")[0].removeprefix("fd: "), 16)) in self.inotify:
                self.file_events[by] += 1
            elif event == "sys_ioctl":
                self.pictures.append(at - first)
        return self
