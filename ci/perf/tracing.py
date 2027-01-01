"""What a computer does while nobody touches it, from the kernel's own
tracing: every time one of its threads is woken and by whom, every program it
starts, every file event it reads. Nothing runs meanwhile to take it down; the
kernel keeps it until the end.
"""
import collections
import pathlib
import re
import time

TRACING = pathlib.Path("/sys/kernel/tracing")
LINE = re.compile(r"^\s*(.+)-(\d+)\s+\[\d+\]\s+(\S+)\s+([\d.]+): (?:nova:)?(\w+): ?(.*)$")

Wake = collections.namedtuple("Wake", "at thread name by")
Start = collections.namedtuple("Start", "at pid by file")


class Trace:
    def __init__(self, computer):
        self.computer = computer
        self.dir = TRACING / "instances" / computer.name
        self.dir.mkdir(exist_ok=True)
        probe = "nova/inotify_read"
        if probe not in (TRACING / "kprobe_events").read_text():
            with open(TRACING / "kprobe_events", "a") as events:
                events.write(f"p:{probe} inotify_read\n")
        (self.dir / "buffer_size_kb").write_text("16384")
        (self.dir / "options/event-fork").write_text("1")
        (self.dir / "tracing_on").write_text("0")
        for event in ("sched/sched_waking", "sched/sched_process_exec", probe):
            (self.dir / "events" / event / "enable").write_text("1")

    def start(self):
        threads = [name.name for pid, _, _ in self.computer.processes() for name in pathlib.Path(f"/proc/{pid}/task").glob("*")]
        for i in range(0, len(threads), 200):
            with open(self.dir / "set_event_pid", "w" if i == 0 else "a") as file:
                file.write(" ".join(threads[i:i + 200]))
        (self.dir / "trace").write_text("")
        (self.dir / "tracing_on").write_text("1")
        self.began = time.monotonic()

    def stop(self):
        (self.dir / "tracing_on").write_text("0")
        self.seconds = time.monotonic() - self.began
        self.wakes, self.starts, self.file_events = [], [], collections.Counter()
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
            elif event == "inotify_read":
                self.file_events[by] += 1
        return self
