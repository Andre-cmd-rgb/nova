# Power and battery

What Nova does with power on a laptop: power modes, sleep, the discrete GPU and the undervolt. `nova power` shows what it is doing now, and Settings → Performance and Battery hold the switches.

## Power modes

Plugged in and on battery each have a power mode of their own, and plugging in or out switches between the two. You pick the mode of the one in use: the menu's Power Mode, the battery's panel on the bar, Settings → Performance, or `nova power profile set balanced`.

- **Plugged in, it is full power unless you pick another mode**: Performance, or Balanced on a computer power-profiles-daemon has no Performance for (no platform profile, and a processor driver it cannot set, as in a virtual machine). A mode you pick plugged in stays, for every time it is plugged in again and after a restart. Balanced or Power Saver plugged in makes a cooler, quieter computer.
- **On battery, the battery comes first.** Every unplug starts in Power Saver. A mode you pick on battery lasts until the next plug-in, so a Performance picked for one job does not drain the battery for days.
- **A computer without a battery always runs at full power**, and offers no modes.
- **With nobody logged in** (the login screen, after a logout, or logged in over SSH alone) the ThinkPad P1 Gen 4i still switches: plugging in sets Performance and unplugging Power Saver, and it starts in the mode of the side it boots on. The very first start after an install is in Balanced, until the first plug, unplug or login. A mode you picked plugged in comes back when you log in.
- **On the ThinkPad P1 Gen 4i, a USB-C charger counts as battery** while it charges: a 140 W brick or a power bank gives less than the laptop can draw. The battery's power mode holds, the discrete GPU stays off, and the CPU keeps the battery's limits; a mode or a GPU switch chosen on battery lasts through it, until the next plug-in to the slim-tip adapter or a monitor. That adapter is plugged in, and so is a desk that charges the laptop over USB-C, a monitor or a USB-C dock, told from a brick by the USB hub in it and a display connected, whatever else is plugged in. A travel hub with no display counts as a brick, and so does a Thunderbolt dock. A monitor on the laptop's USB-C ports is the discrete GPU's, so one plugged in on battery counts as a desk only once that GPU is on for it. `USB_C_CHARGER=ac` in `/etc/nova/power.conf` makes every USB-C charger plugged in. With the slim-tip adapter and a brick both in it counts as battery.
- **On the ThinkPad P1 Gen 4i, USB devices stay awake on battery too**, so a mouse or a keyboard never lags on the first movement after a pause. That costs about 2 W at idle on battery, as one device awake keeps the whole chip awake. `USB_AUTOSUSPEND_ON_BAT=yes` in `/etc/nova/power.conf` lets them sleep on battery, ten seconds after their last use; a wired keyboard may then put its lights out while it sleeps. With that setting a charger of any kind keeps them all awake, a USB-C brick or power bank too, though the power mode is the battery's, and a keyboard or mouse plugged into a monitor's or a dock's own hub stays awake while a monitor is connected: that is a desk, where a lost first key or movement is felt all day.

### What a mode sets

The modes are power-profiles-daemon's (0.30), and it sets an Intel processor and an AMD one differently. `nova power status -v` shows what is set now, on its `cpu` and `platform` lines.

| | Power Saver | Balanced | Performance |
|---|---|---|---|
| Intel (`intel_pstate`) | energy preference `power`; turbo stays | `balance_power` on battery, `balance_performance` plugged in | `performance` |
| AMD (`amd-pstate-epp`) | energy preference `power`, **boost off**: no core above its base clock (3.3 GHz on a Ryzen 7 7840U) | `balance_power` on battery, `balance_performance` plugged in; boost on | `performance`, and its governor: **no busy core below its base clock** |
| the laptop's firmware (`platform_profile`, where it has one) | `low-power` (or `quiet`) | `balanced` | `performance`: higher power limits, and the fans turn up sooner |

A mode sets the same on either power source, but for Balanced's energy preference, which power-profiles-daemon leans toward speed plugged in. On the ThinkPad P1 Gen 4i the governor goes by the mode too (below).

Its two AMD graphics actions (a dimmer backlight with more contrast at a low battery, the GPU's lowest clocks in Power Saver) are off, as power-profiles-daemon leaves them, and so is everything else for the graphics: each mode sets the processor and the firmware alone.

## Sleep

- Closing the lid suspends. **After two hours asleep on battery the computer hibernates**, so it does not drain in a bag; plugged in it never hibernates. At the battery's last 2% it hibernates at once.
- **The screen locks before the computer sleeps**, so it wakes to the lock, never to your desktop. Closing the lid asks for the lock at once, and the computer sleeps as soon as the lock is up; only if a display came or went just then does the lock first wait half a second for the screens to settle. The fingerprint reader is left alone as the computer goes to sleep, and listened to from the wake. For the first seconds after a wake, the lock tries the reader again within a second until it is back, so a finger opens it as soon as the reader can.
- **With the lid shut, only opening it wakes the computer**, or the power button, or the timer that hibernates it. The keys, the touchpad and USB devices do not: a mouse moved on the desk, a key the screen presses in a bag. A USB network adapter set to Wake-on-LAN keeps it. With the lid open, or another display plugged in, they wake it as usual.
- **With a display plugged in, a closed lid keeps the computer running on it**, plugged in or on battery: the laptop's panel goes off, and comes back as the lid opens. Unplug the display with the lid still shut and the computer sleeps, as if the lid had just closed. A display counts while it is on, as systemd counts it for the lid: one switched off in the bar's Display menu or in Settings does not, nor a port that still says connected once the cable is out.
- **A lid shut again just after a wake sleeps 15 seconds later.** For that long after a wake, or a start, the computer waits for a dock's displays to come back before it takes a shut lid for sleep. A dock slower than that (a DisplayLink one, or displays chained on one cable) can be given longer: a file such as `/etc/systemd/logind.conf.d/20-dock.conf` with the lines `[Login]` and `HoldoffTimeoutSec=30s`, read at the next start.
- **A battery that runs out early is learned.** A worn or third-party battery's gauge can be a tenth out, and the computer goes off at 10% shown, before anything can hibernate. A start that followed such a power cut is noticed. Once it has gone off twice at the same place, within 3 points, Nova counts that reading as empty: the charge shown runs from there, the time left is to where it hibernates, and the 10% warning comes on that scale. Once alone moves nothing, as a freeze that drained the battery looks the same. A charge limit reads as itself on it: held at 80%, it shows 80%. Where Nova hibernates, the gauge's percent, is about 2% of what is above the point, or a point above the highest time it went off or stopped short near it, at most 25%. With the charge shown in whole percent, that is about 1–4% shown. It warns 20 seconds before, when a charger still stops it, and tries once per discharge. It hibernates past any program holding sleep off, through a root unit that checks the battery itself. Where the computer cannot hibernate now (no swap, or too little for what is in memory), it never shuts down instead: the notice says to plug in or save your work. A point moves up when the battery goes off above it; it never moves down by itself, as Nova hibernates before a run could show the battery holds out longer. Settings → Battery says where it runs out, with Forget; so does `nova battery health`, and `nova battery forget empty` forgets it too. A battery put in its place starts again, and so does a gauge that relearns its size.
- Settings → Battery sets what a closed lid does while plugged in, what the power button does, and how long before hibernating:

```sh
nova power lid lock            # plugged in, a closed lid locks and the computer keeps running
nova power button sleep        # the power button sleeps (menu, the default; or off: it shuts down)
nova power hibernate 4h        # hibernate after four hours asleep on battery (or never)
```

On the lock screen the power button opens nothing: the menu and Shut Down do nothing there, Sleep still sleeps, and holding the button down powers the computer off as always. While the desktop is not answering (starting again after an update, say), a press is taken for one on the lock screen, except that Shut Down still shuts down when the screen is not locked.

Waking from hibernation is a full start, which is why Nova keeps the start short.

### How deep it sleeps

A computer sleeps in one of two ways, and its firmware decides which it offers:

- **S3**: the firmware powers the processor off and keeps the memory alive.
- **s2idle**: the processor sleeps as deep as it can (S0ix, or Modern Standby), but only once every device is down too. AMD's laptops since the Ryzen 6000 offer only this, and so do most Intel ones since the 11th generation. On some ThinkPads the firmware setup's Sleep State (under Config → Power) chooses between the two.

In s2idle **one device left awake keeps the whole computer out of its deep sleep**, and the battery then drains almost as fast as awake with the screen off. An NVIDIA card on the bus is the usual one: its driver puts the card down for the sleep only when allowed (`NVreg_EnableS0ixPowerManagement=1`), and only where the computer and the card both can. `nova doctor` warns when the driver says it could but does not, and the card stays awake (the ThinkPad P1 Gen 4i's profile allows it: [its notes](hardware/thinkpad-p1-gen4i.md), fact 67); a card the driver puts down while idle is a risk only when a program uses it as the lid shuts, which it mentions without a warning. The [X13 Gen 4 AMD's notes](hardware/thinkpad-x13-gen4-amd-sleep.md) list what else AMD's own checks look for.

### How a night went

`nova sleep report` shows each sleep of the last week, oldest first:

```
$ nova sleep report
This computer sleeps in s2idle (S0ix), the only one: the firmware offers no S3.

Wed 2 Dec 23:00 to Thu 3 Dec 07:00, 8 h 0 min, on battery
  went to sleep  0.90 s after the lid shut; locked 0.30 s after it
  asleep         2 h 0 min suspended, in deep sleep (S0ix) 97% of it; then 6 h 0 min hibernated
  battery        89% to 88%; while suspended 0.3% an hour (0.30 W)
  woke           the lid opening; the fingerprint reader listened 1.4 s after
  hibernated     by its timer, after 2 h 0 min suspended on battery
  could not wake the keyboard, USB Receiver (the lid was shut)
```

- **went to sleep**: how long after the lid shut (or the sleep key, or the power button) the computer slept, and when the lock was up. "NOT locked" means the lock was not up in time; the screens then stayed off after the wake until it was.
- **asleep**: how long, and for how much of the suspend the processor was in its deep sleep; S3 says so. Then the hibernate, if it came.
- **battery**: the charge before and after, and what it cost an hour while suspended: a hibernate draws next to nothing, so its hours are left out of the rate. Above 1.5% an hour it says high. Plugged in, nothing.
- **woke**: what woke it, how long the devices took to come back (a suspend's), and how long after the wake the fingerprint reader listened, where it did within 5 seconds.
- **likely why**: for a sleep that cost much, or missed its deep sleep, what was written down that explains it: the kernel's own words on what kept it awake, an NVIDIA card, the firmware stirring it again and again. When nothing explains it, `sudo nova power doctor` soon after such a sleep looks at the devices.

To measure a night: charge, unplug, close the lid in the evening, and run `nova sleep report` in the morning. `--days 30` reaches further back. The report reads what Nova's sleep hook (`nova-sleep`) writes in the journal before and after each sleep, beside the kernel's and the lock's own lines; the system's part of the journal is readable by the administrators (wheel). `journalctl -o export --since -2d > night.export` keeps a night's to read elsewhere with `nova sleep report --from night.export`.

## The discrete GPU

On a laptop with an NVIDIA card beside the integrated graphics:

- **The card sleeps while nothing uses it**, where NVIDIA's driver allows it: by itself on most laptops with an RTX 30 series or newer. Where the driver leaves it off (every GTX 16 and RTX 20, and some newer laptops), `nova doctor` warns and gives the one line that allows it.
- **`nova power run <program>`** starts one program on it. A game whose desktop entry asks for the discrete GPU (Steam's does) starts on it when opened from the menu or the App Center.

A laptop's second card that is AMD's or an Intel Arc is Mesa's to use: `nova power run` and a game from the menu go to it with `DRI_PRIME=1`.

On the ThinkPad P1 Gen 4i Nova goes further, as sleeping still costs that card several watts:

- **On battery the card is taken off the PCI bus**, and comes back when plugged in. A game started plugged in keeps the card until it closes.
- **Plugged in, it sleeps while nothing uses it**, set by its hardware profile, as the driver would leave it awake.
- **Settings → Performance → Discrete GPU**: On When Plugged In (the default) or Always Off. The menu's Toggle → Discrete GPU switches it by hand until the next plug-in.
- A card in use by a program is never pulled away: `nova power gpu` names what holds it.
- **A monitor on one of the card's ports keeps it on**, on battery and in Always Off too, and the card goes off once the monitor is unplugged. The USB-C and Thunderbolt ports and the HDMI port are the card's. On battery, with the card off, a monitor on USB-C has it come back within seconds; one on HDMI is seen at the next plug-in or restart.
- **A monitor plugged in before you log in lights up**: the desktop takes the card for it as it starts, and the card then stays on until you log out. One plugged in later asks you to log out and back in (a notification with Log Out), as the desktop takes the card only as it starts. On battery, after that monitor is unplugged, a notification asks you to log out to turn the card off. The login screen shows on the laptop's own screen only, so log in there, with the lid open.
- Other apps, Flatpak's too, stay on the integrated graphics.

## The governor

On the P1 Gen 4i, `nova-powerd` also sets the CPU's power limits, the integrated GPU's clocks and the fans to the load. A browser stays cool and quiet; a long compile climbs, within about a minute, to everything the mode allows. Power Saver keeps to the lowest tier. Plugged in, Performance is everything at once, as much as the cooling allows; Balanced and Power Saver plugged in climb as they do on battery, and the fans keep the plugged-in curve.

```sh
nova power status -v           # the tier, the limits, the fans, the draw
sudo nova power boost 60       # lift the CPU caps for an hour, for a build
```

It starts only on models whose tiers have been measured, which today is the P1. Its tiers, fan curves and tunables are in the [power code's notes](../src/power/README.md).

## Undervolting

`nova power undervolt` lowers an Intel CPU's voltage by an offset you have tested: less heat for the same speed. It works only where the firmware lets it; on most business laptops it is locked, and the command says so. An AMD processor takes none, and the command says that too; an offset that came with the disk from an Intel computer stays off there, and `nova power undervolt off` forgets it.

```sh
nova power undervolt set -70       # the core and the cache, in mV; asks for your password
nova power undervolt set -80 -70   # the core's offset, then the cache's
nova power undervolt               # what is set, and whether the CPU took it
nova power undervolt off
```

Settings → Performance has a slider for each. Find the depth with a stress test that checks its own results, and stay a step short of the first machine check. The first machine check takes the undervolt off, and so does a start after a crash while it was on; it stays off until `nova power undervolt on`. `nova doctor` says how often the kernel logged machine checks in this start, beside the hold, and names an undervolt that is on as their likely cause.

The kernel marks itself tainted at the first offset written, until the next start (`CPU_OUT_OF_SPEC` in its log), and kernel developers may turn away a bug report from a tainted kernel: before you report a kernel bug, turn the undervolt off and restart.

## What uses the power

`sudo nova power doctor` names what keeps the computer out of its deepest idle state: devices that never sleep, the package C-states (on Intel), how deep the last sleep went (and on AMD what held it back, when it never got there), the panel's self-refresh. `nova doctor` warns when the last sleep never reached the processor's deep sleep, which empties the battery almost as fast as staying awake, and when an NVIDIA card's driver may not put it down for a sleep. `nova sleep report` says how each recent sleep went. `powertop` covers the rest.

| Command | Does |
|---|---|
| `nova power` | the power source (a USB-C charger on the battery policy says so), the discrete GPU and the draw |
| `nova power profile get`, `set <mode>` | the power mode of the power source in use: plugged in, kept; on battery, until the next plug-in |
| `nova power run <program>` | one program on the discrete GPU |
| `nova power gpu toggle`, `mode auto`, `mode off` | the P1's discrete GPU on or off |
| `nova power lid`, `button`, `hibernate` | what the lid and the button do, when it hibernates |
| `nova power undervolt` | the CPU's voltage offset |
| `sudo nova power boost [minutes\|off]` | lift the CPU caps for a while (the P1's governor) |
| `sudo nova power doctor` | what keeps the computer awake |
| `nova battery`, `sessions`, `health` | Battery Life: the time left by what the battery actually gave, past runs, wear |
| `nova sleep report` | how each recent sleep went: how deep, what it cost the battery, what woke it |

Battery Life (`nova battery`, Settings → Battery) keeps its record as it goes: a reading a minute on battery and one every five minutes plugged in, each the charge, the draw and the battery's size. A reading costs under a millisecond of the processor, and but for the first of each start, which reads the journal, starts no other program.
