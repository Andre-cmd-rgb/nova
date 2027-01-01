"""Nova's numbers, and the most each may be. A runner is slower than a laptop
and draws on its processor, so times have air; what is counted has little."""
import statistics


def nova(rows):
    return [row for row in rows if row["nova"]]


def real(row):
    """Whether a laptop has it too: not nova-sessiond's watch for a full processor, which the other
    computers on this runner fill, what draws in a GPU's place, or what listens to the buses here."""
    return row["process"] != "gone" and "busctl" not in (row["thread"], row["by"]) and not row["thread"].startswith(("batch-jobs", "llvmpipe"))


def wakes(still):
    """Times a second any thread of Nova's was woken."""
    return sum(row["times"] for row in nova(still["wakes"]) if real(row)) / still["seconds"]


def all_wakes(still):
    """The same of all of the session and its daemons."""
    return sum(row["times"] for row in still["wakes"] if real(row)) / still["seconds"]


def megabytes(rows):
    return sum(row["mb"] for row in nova(rows))


def pictures(still):
    """Times a minute the display was given a new picture: each costs the compositor, the GPU and the panel."""
    return len(still["pictures"]) * 60 / still["seconds"]


def started(still):
    return len(still["started"])


# name: (what it says, unit, the most it may be, why that much, how it is taken from what was measured)
LIMITS = [
    ("Bar drawn, from the shell's start", "ms", 700, "400 on a laptop; a runner has no GPU to draw it",
     lambda found: statistics.median(found["hands"]["bar"])),
    ("The desktop's picture, after the bar", "ms", 0, "the bar waits for it, and would lie on nothing without it",
     lambda found: statistics.median(found["hands"]["picture"])),
    ("Menu drawn, from the key, the first time", "ms", 350, "its window is made then",
     lambda found: found["hands"]["open"]["menu"]["first"]),
    ("Menu drawn, from the key", "ms", 250, "80 on a laptop, as people feel 100; a runner has no GPU to draw it",
     lambda found: found["hands"]["open"]["menu"]["again"]),
    ("The slowest panel drawn, from the key", "ms", 300, "a panel is there before a finger is off the key",
     lambda found: max(row["again"] for name, row in found["hands"]["open"].items() if name != "settings")),
    ("Settings drawn, from the ask, the first time", "ms", 600, "the largest window there is, its page read from the system first",
     lambda found: found["hands"]["open"]["settings"]["first"]),
    ("Theme on everywhere", "s", 2, "the slowest of three; every app is told at once",
     lambda found: max(found["hands"]["theme"])),
    ("Processor a first login takes, until all is still", "s", 16, "the daemons' start in it; eight to twelve, as the runner is fast",
     lambda found: found["hands"]["login"]),
    ("Nova's memory after login", "MB", 250, "the shell and all its helpers",
     lambda found: megabytes(found["hands"]["memory"]["start"])),
    ("Nova's memory once all was opened", "MB", 320, "what Qt keeps of windows made once",
     lambda found: megabytes(found["hands"]["memory"]["opened"])),
    ("Nova's memory after 200 openings, left alone", "MB", 320, "what a person has who used it and went",
     lambda found: megabytes(found["hands"]["memory"]["left"])),
    ("Nova's memory gained in 200 openings", "MB", 35, "more is a leak: the heap breathes by about twenty",
     lambda found: megabytes(found["hands"]["memory"]["after"]) - megabytes(found["hands"]["memory"]["opened"])),
    ("Wake-ups of Nova's, left alone", "a second", 2, "a still screen needs the clock, once a minute",
     lambda found: wakes(found["quiet"])),
    ("Wake-ups of Nova's, locked and dark", "a second", 1, "nothing is shown, so nothing has to run",
     lambda found: wakes(found["night"])),
    ("Wake-ups of everything, left alone", "a second", 7.5, "most are Hyprland's own and its portal's, and two its asking the open window whether it hangs",
     lambda found: all_wakes(found["quiet"])),
    ("Pictures drawn, left alone", "a minute", 2, "a still screen changes with its clock, once a minute",
     lambda found: pictures(found["quiet"])),
    ("Pictures drawn, locked and dark", "a minute", 0, "nobody sees them",
     lambda found: pictures(found["night"])),
    ("Programs started, left alone", "", 0, "nothing happens, so nothing has to start",
     lambda found: started(found["quiet"])),
    ("Programs started, locked and dark", "", 0, "nothing happens, so nothing has to start",
     lambda found: started(found["night"])),
]
