# Battery Life

Battery Life answers the one question UPower's readout cannot: **how long
does this battery actually last?**

UPower's time is an instantaneous estimate. It divides the charge left by
whatever the battery happens to be drawing at the moment you look, so it
swings by hours between two glances at the same idle desktop, and it forgets
everything the second you plug in. There is no record, so there is no way to
tell whether anything you changed helped. Nova shows UPower's nowhere: the
bar's battery panel and the battery notification (Super+Ctrl+Alt+B) take
their time from this record too (`nova battery time`, read by
`nova-battery-info`), so every place gives the same one.

This keeps the record. Every discharge run is measured — how long it lasted,
how much charge it cost, what that works out to per hour — and the projection
you get is built from your own last two weeks rather than from the last five
seconds.

```
BATTERY LIFE
3h 41m
a full charge at 20.2 W  ·  measured over 21 runs
```

## What it measures

Two clocks run over every discharge run, and they answer different questions:

| | |
|---|---|
| **elapsed** | end minus start — "the battery went from 09:00 to 19:30" |
| **runtime** | the gaps between samples, counting only gaps short enough to have been sampled through |

A suspended laptop adds to the first and not to the second. That is the whole
point: a machine that spent the night asleep should not wake up claiming
fourteen hours of battery life. Runtime is time the machine was actually on.

Energy is summed the same way, so watts always divide energy that was
measured over time that was measured — never one over the other.

Charge is read as **energy** (`energy_now`, in watt-hours) rather than
integrated from the power draw. That is what makes a suspend survivable: a
reading taken before and one taken after tell you exactly what it cost,
however long the machine was away and however few samples there are either
side. Integrating the draw would lose the lot.

A laptop with two batteries (a ThinkPad with one inside and one that comes
out) is read as one: their energy, size and draw added up, as UPower's
display device and the bar have them. The firmware empties one and then the
other, so the one battery alone would show a run that stood still.

## The bar

A battery glyph and, by default, the time left — measured from your own
recent draw rather than the instantaneous rate, so it does not jump around.
The glyph is drawn at the bar's icon size and the readout at its label size,
so it sits level with the status glyphs on one side and the text widgets on
the other.

- **Left click** — the panel: time left, what a full charge buys at the rate
  you are drawing right now, and the power-profile switcher
- **Right click** — cycle the readout (time left → percent → watts → percent
  and watts → nothing)
- **Middle click** — straight to the history, in Settings

The popup has an IPC target of its own, so a keybind can reach it without
going through the bar:

```sh
nova-shell nova.batterylife.bar toggle
```

Battery Life records from the first boot, but its widget is not on the bar by
default: the stock power widget (`nova.power`) holds the battery slot, with the
power modes. To show this one beside it:

```sh
nova bar put nova.batterylife --after nova.power
```

The history is always in Settings → Battery.

## Its place in Settings

Settings → Battery, at the top: `nova battery open` or the bar widget opens it.

- **Today** — 24 columns, the average draw for each hour that ran on battery.
  An hour spent plugged in, asleep or switched off is drawn empty rather than
  as zero watts: those are different facts. Hover a column for the hour, how
  long of it ran on battery, and what it drew.
- **Week** — one column per day, the average draw for the time that day spent
  on battery.
- **Discharge runs** — every run long enough to mean something: when it
  started, the charge it spanned, how long it ran, and what it averaged.

## Starting with real numbers

UPower has been keeping its own history since long before this plugin was
installed. The files under `/var/lib/upower` are root-only, but the daemon
hands the same data to anyone over D-Bus:

```sh
nova battery import           # everything UPower still has
nova battery import --days 7  # just the last week
```

So a fresh install has a week of real runs in it rather than an empty chart.
Imported rows carry whole-percent charge readings, which is coarser than this
plugin's own samples — accurate to about 0.7 Wh on a 75 Wh pack. It averages
out over a run, which is why runs and averages are trustworthy from the start
while the minute-by-minute chart is smoother for runs recorded natively.

Importing never overwrites: rows already on disk always win, so it is safe to
run again. UPower keeps a history for each battery and none for two together,
so a laptop with two has nothing to import.

## The CLI

Everything its page shows, and a few things it does not.

```
nova battery status [--short]     charge, draw, and time left
nova battery time                 the time left, or to full, in seconds
nova battery sessions [n]         past discharge runs and what they cost
nova battery health               capacity, wear, and cycle count
nova battery empty [--json]       where this battery really runs out
nova battery json [--days n]      everything its page draws

nova battery open [--week]        show it in Settings, under Battery
nova battery import [--days n]    seed history from UPower's own log

nova battery config [key]         show settings
nova battery set <key> <value>    change one
nova battery forget <date|all>    delete recorded history
nova battery forget empty         forget where this battery runs out

nova battery indicator on|off     show or hide the bar entry
nova battery live on|off          the draw as the battery reads it, every
                                  two seconds on battery, beside it
nova battery sample [--force]     record one reading (the shell runs it)
```

```
$ nova battery sessions
STARTED           CHARGE     RUNTIME   DRAW     FULL CHARGE
Tue 01 Sep 23:32   99% → 37 %  2h 02m    22.0 W   3h 23m
Tue 01 Sep 15:48   99% → 7  %  2h 09m    29.4 W   2h 32m
Tue 01 Sep 02:01   99% → 57 %  1h 27m    20.3 W   3h 39m
```

## Settings

| Key | Default | |
|---|---|---|
| `SAMPLE_INTERVAL` | 60 | seconds between samples while on battery |
| `AC_INTERVAL` | 300 | seconds between samples while plugged in |
| `RETENTION_DAYS` | 180 | days of history to keep (0 keeps everything) |
| `GAP_SECONDS` | 300 | a quiet stretch longer than this counts as suspended |
| `MIN_SESSION` | 600 | ignore discharge runs shorter than this |
| `TYPICAL_DAYS` | 14 | days averaged into the full-charge projection |
| `RESPONSE_SECONDS` | 300 | how fast the live estimate follows a change in load |

They live in `~/.config/nova-batterylife/config`, `KEY=value` a line. The
shell reads the file as it changes, with `nova battery set` or by hand, so a
new interval holds from then; nothing looks at it on a clock. `nova battery
set` writes it whole, a new file renamed over it, so that the shell never
reads it half written: it keeps its mode, and a link to it (a chain of them
too) stays a link, written through; but a hard link to it is split, and its
owner, ACLs and extended attributes are the new file's.

The shell's part samples on its own cadence whatever is shown, as the record
must be kept. Reading the record back, which walks the whole history, it
does after a sample only while the bar's widget or the Settings page shows
it; the widget is not on the bar unless put there.

The plugin's helper, `bin/batterylife` once installed, is a link to
`nova-battery` (`src/battery`, Rust), which is `nova battery` too. It reads
the batteries in `/sys/class/power_supply` itself and starts another program
only for what only that program knows: the journal (at the first sample of a
start), UPower's settings and history, the charge limit. A sample takes
under a millisecond and one process, where the Bash version it replaced
took 11 ms and 20; the page's `json` 6 ms over a week of record and 36 ms
over 90 days (92 ms and 326 ms before, and 82 processes). Every file is
written whole or not at all, a temporary file renamed over it, but the
day's record, to which a sample adds its row in one write under the lock;
a row a crash cut short is dropped at the next sample, so that it is
never read as one with a figure missing. A sample that cannot be recorded
(a full disk, a folder it cannot write, the lock held past 5 s) says so on
its error output and goes on.

Its files and its output are the Bash version's, byte for byte, as the
shell, Settings, `nova update`'s battery check and the root half's
hibernate read them, but where the Bash version was wrong:

- a span's first day, and the 90-day edge of the runs, are counted on the
  calendar; within an hour of midnight with daylight saving changed in
  between, `date -d "-N day"` gave the day next to it;
- `import` takes a UPower history with no draw recorded (it said "nothing
  to import");
- words a command does not take say `Usage: nova battery …` and exit 2, an
  unknown command exits 2, and an error begins `nova-battery:`;
- `forget empty` leaves `deaths.tsv` its mode, and `json --days` stops at
  ten years;
- `version` is gone: it said "unknown", and `nova version` says the
  release;
- `set` replaces the config by a rename (above), where the Bash version
  rewrote it in place.

`RESPONSE_SECONDS` is the half-life of the weighting behind the live
estimate. Every interval counts for half as much as one `RESPONSE_SECONDS`
newer, so at the default the last five minutes decide the number and the
half hour before them only damps it. Five minutes was the most accurate of
the half-lives tried against 74 days of a P1's own record (each estimate held
against the draw that actually followed), and three times steadier than one
minute. Raise it for a steadier reading, lower it to follow the machine more
closely — though nothing can react faster than `SAMPLE_INTERVAL`, since that
is how often there is anything new to react to.

Below 15 % the same weighting is given to the battery's own power readings
instead of its energy steps. A gauge counts the last few watt-hours coarsely
and corrects them as it goes, and in the last quarter of a charge the
readings were the better guide: 11 % median error instead of 14 % on the same
record. A pull towards the draw usual at that time of day, or the last two
weeks', did no better than the five minutes alone on runs they were not tuned
on.

The time left is to the point where the computer hibernates, not to an empty
battery: UPower acts at `PercentageAction` (2 % unless set otherwise), or with
`UsePercentageForPolicy=false` once `TimeAction` seconds are left, and that
much is kept out of the figure. It is read from `/etc/UPower/UPower.conf` and
`UPower.conf.d/` as UPower reads them; a `CriticalPowerAction` of `Ignore`
keeps nothing back. Where the battery has been seen to run out before its
gauge's zero, it is to where Nova hibernates instead (below).

`GAP_SECONDS` is the one worth understanding. It is how the plugin tells a
suspend from a sample it simply missed. Too low and a busy moment that
delayed a sample looks like time the machine was off; too high and a short
nap counts as runtime. Five minutes is five missed samples.

## Where the battery runs out

A gauge counts the charge down from what it thinks a full battery holds, and
a worn or third-party battery's can be a tenth out. A ThinkPad P1's "90 Wh"
pack gave 80 Wh and went off while the bar still showed 11 %, below which
UPower's hibernate at its own 2 % never came: the power just went, and what
was open was lost.

So the first sample of each start looks at how the start before it ended,
and learns where the battery ran out while the computer ran. It counts as
that when all of these hold, each ruling out another way a computer stops:

| Evidence | Rules out |
|---|---|
| the journal of the start before ends with no shutdown and no sleep, and its system part can be read | a shutdown or a reboot; a battery drained in sleep, which says nothing of where it runs out awake |
| the record's last reading was discharging, at 25 % or less, within five minutes (`GAP_SECONDS`) of the journal's end | a crash plugged in; the record stopping a while before the computer did |
| the first reading of the new start, within half an hour of it, is 8 % or less as read, and counted back to the start (less what a charger put in) still 8 % or less, and 3 points or more below that last reading | a crash or a power button held down: the charge stays where it was, and near the end the gauge sets itself right at rest to what was really left (the P1's read 12 % at a shutdown and 2 % seven minutes later, 13 % at a crash and 6 % after it, 0 % after each time it ran out); the reading as read keeps a crash at 20 % with a fast charger put in at once from counting back to empty |
| the drop is more than half a watt over the time off | a crash and days switched off, which drain a battery on their own |
| the same batteries before and after (maker, model, serial, design size) | a battery swapped while the computer was off |

The gauge's reading at the last sample is kept in
`~/.local/state/nova-batterylife/deaths.tsv`, with what it shows, as one of
two kinds:

| Kind | What it is | What it moves |
|---|---|---|
| death | it ran out, as far as the record shows: 3 % or less at rest after | the scale, once another agrees within 3 points |
| near miss | it stopped as a cut-off does, but the gauge read more than 3 % and at most 8 % at rest: a cut under a load step, or a crash (the P1's at 13.4 % as a video began, 5.9 % twelve minutes later) | where Nova hibernates, on a battery whose empty point is learned, and within 5 points above it |

One rule decides: **two runs that ended at the same place.** None of the
evidence above can tell a power cut from a computer that froze and drained
until it was empty, so one death moves nothing. What Nova counts as empty is
the median of the battery's last five deaths that have another within 3
points, so one odd one moves it little. Each last reading counts once: a
start that failed in its boot spike, after the one that ran out, has the
same last reading before it and adds nothing. A near miss alone, on a
battery that has not run out twice, moves nothing either. None above 25 %
counts. Only the battery in now counts, and only while its size by the gauge
is within 5 % of what it was then. On its first start Battery Life looks
back over the battery's whole record, so a battery that ran out before it
was installed is learned at once; the record cannot tell two packs of one
model and size apart, and Forget is for that.

How a point moves: new deaths come in as they happen and the oldest go out
of the five, and the highest that agrees, within 5 points of the median,
puts the hibernate above it, so a battery that wears on and runs out above
where Nova hibernates moves it up. Nothing moves it down by itself: Nova
hibernates above it, so no run goes on below it to show that the battery
holds out longer. Forget does (Settings → Battery, or `nova battery forget
empty`), and so does a gauge that relearns its size, or another battery.

The result is `~/.local/state/nova-batterylife/empty`. Everything that shows
the charge reads it through `nova battery empty`, which serves it only for
the battery in now (its maker, model, serial and design size, and its size
by the gauge within 5 %) and only within bounds (25 % of the gauge at most),
Battery Life on or off: the bar, its battery panel and the battery
notification, the warnings, Caffeine's end, Settings → Battery and
`nova battery`.

- **The charge shown runs from there**: the point learned is 0 %, a full
  battery 100 %. Under a charge limit the limit reads as itself (held at
  80 %, it shows 80 %, as Settings says it is held), and the scale runs from
  the point to it. The record keeps the gauge's own readings.
- **The time left is to where Nova hibernates**: UPower's `PercentageAction`
  (2 %) of what is above the point, or a point above the highest recent
  death within five of the median (a load spike cuts off sooner), or a point
  above a near miss within five of it, whichever is highest, and 25 % of the
  gauge at most. With no point learned, Nova hibernates nowhere of its own. For the P1, its two deaths at 10.98 % and 11.38 % and the
  near miss at 13.4 %: empty at 11.18 %, hibernate at 14.4 %.
- **The hibernate.** The shell's battery service says it 20 s before, when a
  charger still stops it, and tries once per discharge. It starts a root
  unit, which checks the battery itself and hibernates past any program
  holding sleep off (`docs/ARCHITECTURE.md`, "Sleep"). Where the computer
  cannot hibernate now (no swap, or too little for what is in memory at the
  moment), it does nothing, and the notice says to plug in the charger or
  save your work: a power-off would lose what is open as surely as the
  battery running out, and cut short what holds a shutdown off, such as
  `nova update`.
  UPower's own action stays as it is, as the backstop for a gauge that is
  right. A `CriticalPowerAction` of `Ignore` stops Nova's too.
- **A full charge** in the runs list lasts to the same point as the
  headline's: where Nova, or UPower, hibernates.
- **Settings → Battery** says it in a sentence, with a button to forget it;
  `nova battery forget empty` does the same, and `nova battery empty` prints
  the point (`--json` adds where it hibernates).

```
$ nova battery health
...
Charge     28.9 Wh  (32% on its gauge, 23% as shown)
Empty      at 11% on its gauge, where it ran out (2 times); Nova counts that as 0%
Hibernate  at 14% on its gauge, before it runs out
```

## Live draw

`nova battery live on` puts the battery's own reading of the draw beside the
bar entry's readout, after a bolt, read from its `power_now` every two
seconds while on battery; `off` takes it away. It is for watching what a
change costs as it happens, while the readout's watts are the last minutes'
average. Plugged in it shows nothing: the battery's reading is then the
charge going in, not the computer's draw. It is off unless asked for, as a
number that moves every two seconds is a tool rather than something to live
with, and its read and the bar's redraw every two seconds cost a little
power themselves. A battery that reports current and voltage instead of
power shows none, and of two batteries it reads the first.

## What is stored

`~/.local/state/nova-batterylife/days/YYYY-MM-DD.tsv`, one row per sample:

```
epoch  state  percent  energy_uWh  full_uWh  power_uW
```

Charge, draw and capacity. Nothing about what the machine was doing at the
time, and nothing that leaves the machine. Beside it, `deaths.tsv` (when the
battery ran out, the gauge's percent, energy and size then, the kind, and the
battery), `empty` (what is learned from it) and `start` (the start the last
sample was of). `nova battery forget all` deletes the lot.

## Charging

The same machinery runs in both directions. Time-to-full is measured from the
charge actually going in, not from the instantaneous reading, and the watts on
screen are the fill rate — never the average of the discharge runs behind it,
which is a number about a different thing entirely.

While charging there is no drain to project from, so the full-charge figure
steps aside rather than quoting a stale one. "Not charging" — plugged in but
taking nothing, which is what a charge threshold looks like — gets the plain
level glyph rather than a bolt, because no current is flowing.

## Tests

```sh
bash src/battery/tests/roundtrip.sh     # from the repository's root
cargo test -p nova-battery
```

The first runs 156 checks against a fake battery, a written history and a stand-in
journal, in a temporary tree — the real machine is never touched. That is what makes the awkward cases
testable: a battery cannot be asked to be at 3% and charging on demand, and a
suspend cannot be arranged to order, nor a battery to run out. Covered:
energy- and charge-reporting batteries, device batteries being skipped, the
sampling floor, run detection across a suspend and across a charge, the
charging path, a battery running out and each way of stopping that is not
one (a crash with a fast charger in at once among them), one death alone,
two that agree and two that do not (a freeze among them), near misses and
their bounds, the kernel's boot ids beside the journal's, a failed boot
counted once, a reboot whose next start died in its boot spike, the point learned from several and its bounds, a file for
another battery or out of bounds,
retention, settings validation, and an empty history still producing valid
JSON. The second checks the arithmetic itself (rates, runs, the learned
point, the time left), the numbers written as awk and jq wrote them, and the
four surprises a record meets: no battery, another one put in, the clock set
back, and a file a crash cut or garbled.

## Turning it off

Battery Life is on from the first boot. `nova bar remove nova.batterylife`
takes its widget off the bar; to stop the recording as well, add
`"nova.batterylife"` to `disabledPlugins` in `~/.config/nova/shell.json`.
`nova battery forget all` deletes what it recorded.
