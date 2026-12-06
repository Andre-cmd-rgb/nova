# Nova's power governor

`nova power` is one system with two halves. `nova-power` is the AC/battery
policy: the discrete GPU off the PCI bus on battery, CPU and platform
tunables, Wi-Fi power save, and the hibernate rescan. `nova-powerd` is the
load-adaptive governor that owns PL1, PL2, the frequency ceiling, the iGPU
ceiling and the fans while it runs.

Both ship in the `nova` package for every machine. Their tiers and limits are
measured on the ThinkPad P1 Gen 4i, so for now they start only there. What users need is
[docs/power.md](../../docs/power.md), and the commands, tunables and the governor are
under [Reference](#reference-moved-from-docspowermd) below;
how they are wired on the P1, and the facts behind every choice, are in
[docs/hardware/thinkpad-p1-gen4i.md](../../docs/hardware/thinkpad-p1-gen4i.md).

```
nova power                     what the governor is doing: power source, GPU, draw
nova power status -v           and the limits, the fans, runtime PM, ASPM, Wi-Fi
nova power gpu                 turn the discrete GPU on or off
nova power gpu mode off        keep it off plugged in too (Settings, Performance); auto undoes it
nova power gpu run <program>   one program on the discrete GPU
nova power undervolt           the CPU's voltage offset (any Intel laptop that allows one)
nova power lid lock            plugged in, a closed lid locks and the computer keeps running
nova power button sleep        the power button sleeps (or menu, the default, or off)
nova power hibernate 4h        asleep on battery, hibernate after four hours (or never)
sudo nova power doctor         what keeps the machine out of deep package states
sudo nova power boost 60       lift the CPU caps for an hour
```

| | |
|---|---|
| `bin/nova-power` | the policy |
| `daemon/` | the governor; std only, built by the workspace at the repository root |
| `systemd/`, `udev/` | units, the sleep hook, the plug rules (a charger, a display on the discrete card, anything on USB-C) and the discrete card's seat rule, each DMI-guarded but the two for displays, which run where the policy has run (`/run/nova-power.source`) |
| `polkit/`, `bin/nova-power-gpu-mode-apply` | lets Settings choose the GPU mode without a password |
| `bin/nova-power-sleep-apply` | the root half of `nova power lid` and `hibernate`, through polkit too |
| `test/roundtrip.sh` | the policy's library half against fixtures; part of `make test` |
| `test/watts.sh` | the measuring stick: average draw on battery over N seconds |

## Reference (moved from docs/power.md)

<!-- RC15 docs rewrite: docs/power.md became a short user page. What follows
     is the old manual's reference for whoever works on the governor, moved
     here as it was; the numbered facts it cites are in
     docs/hardware/thinkpad-p1-gen4i.md. -->

### The command

```
usage: nova power [command] [args]

  status [-v]         power source and discrete GPU, the default; -v adds diagnostics
  status --json       the governor, limits, fans and draw, for Settings
  doctor              what is keeping this machine awake (root)
  switch              turn the discrete GPU on or off, interactively
  run <cmd> [args]    run one program on the discrete GPU
  prefer <cmd> [args] the same while the card is on the bus (plugged in);
                      else as it is, on the integrated GPU; with no NVIDIA
                      card, a laptop's second one by Mesa's DRI_PRIME=1

  boost [min|off]     lift the CPU caps for a while (default 30 min)
  daemon-stopped      restore what nova-powerd owned (systemd runs this)

  auto                apply the policy for the current power source
  post-hibernate      rescan the bus, then apply the policy (resume hook)
  ac, battery         force one side of the policy
  gpu-auto            the GPU half of the policy only
  gpu-on, gpu-off     put the discrete GPU on or off the PCI bus
  gpu-toggle          whichever it is not
  gpu-mode [auto|off] print or set the policy for the card: auto puts it on
                      with AC and off on battery, off keeps it off on both;
                      a display on one of its ports keeps it on in either
  usb-added <dev>     a USB device just bound (udev runs this): on battery
                      alone it may autosuspend (USB_AUTOSUSPEND_ON_BAT=yes),
                      and a hub on a USB-C port that charges runs the policy again
  display-changed     on battery alone, look again at the input at a desk as a
                      display comes or goes (udev runs this)
  look <devpath>      something plugged into USB-C: the GPU's next run looks
                      for a display on the card (udev runs this)
  gpu-wait <pid>      the GPU's run once the desktop holding the card ends
                      (nova-power-gpu-logout@.service runs this)

  -h, --help          this message
```

- **Privileges:** `status`, `switch`, `run`, `prefer` and a bare `gpu-mode` need none; everything else requires root.
- **`status` is side-effect free.** In particular it does not call `nvidia-smi`, which would wake the card out of P8 just to answer.
- **`status` answers in three lines; `-v` adds the diagnostics.** Rows that have nothing to say are left out: `display on it` appears only while a monitor is on one of the card's ports (fact 62), `held by` only when something is actually holding the card, and `left on bus` only if a PCI function of it somehow survived being removed.
- **Off the P1 `status` says what that computer has.** The power source is systemd's answer, logind's (a desktop is plugged in, a charger on a USB-C port's supply counts), since the policy's side is the P1's. A discrete card never leaves the bus there, so its row says whether it sleeps (`asleep` or `awake`), for NVIDIA's and for a laptop's AMD or Intel Arc card alike; a desktop's two cards without NVIDIA show the one the screen did not start on as `second GPU`, and one card shows as `graphics  one card`.
- **The policy is applied** on plug and unplug, at boot and after resume. A card it could not move (held by a program, or not back on a rescan) is tried again two minutes later, and again until it goes, as is one turned on that its driver has not registered, for a display on it (five runs at most), but for one the desktop holds, tried again when the desktop ends (`nova-power-gpu-logout@.service`, fact 62); a charger plugged in or out while a run goes is the next run's, at once, by a file (`/run/nova-power.event`) that `nova-power.path` watches, where the GPU's retry used to run two minutes after every run for it; `nova-power.service` takes the file before the run, and a run that starts within two seconds of the last one's end waits out the rest first, for a charger that renegotiates without end (fact 7). Nothing runs on a clock when the card is where it should be. A display plugged into or out of the discrete card, and anything plugged into USB-C, run the GPU half by a file (`/run/nova-power.dgpu-event`) that `nova-power-gpu.path` watches, so one that lands while a run goes is the next run's, not lost (fact 62).

```
$ nova power status

  power source   battery (balanced)
  discrete GPU   off
  draw           12.94 W

$ nova power status -v

  power source   battery (balanced)
  discrete GPU   off
  draw           12.94 W

  address        0000:01:00.0
  functions      none on the bus
  driver load    blocked
  governor       battery/light, 4% busy, 52 C, fans 0, 9.8 W
  cpu            intel_pstate, powersave, EPP balance_power, boost off
  platform       balanced
  runtime pm     8 devices set to auto
  usb pm         3 devices set to auto
  wifi ps        wlp9s0 on
  pcie aspm      the firmware's
  cpu pl1        12 W over 10s
  cpu pl2        18 W burst
  cpu ceiling    45% no turbo (2.2 GHz)
```

On another computer `governor` says Nova's is the P1's alone, and `cpu` and `platform` are what the power mode set (docs/power.md, "What a mode sets"). The `cpu pl1`, `pl2` and `ceiling` lines are Intel's RAPL limits and intel_pstate's ceiling, and are left out where there are none: an AMD processor's RAPL zone has its energy counter alone, and its power limits are the firmware's.

### Wake

**Wake on this machine is not slow where it looks slow.** Low-level resume to `PM: suspend exit` is **188 ms**, and the lock screen is prompting **1.04 s** after that. What is felt as five seconds is the fingerprint reader, and two separate things happen to it across S3.

**It loses power and re-enumerates.** The lock screen starts its PAM fingerprint session before that finishes and gets `device was disconnected`, so it retries: four times in 900 ms here before the fourth caught a live device.

Marking the reader wake-capable, so its port stays powered, was tried and is **ruled out**:

- It works, in the narrow sense: the retries dropped from 4 to 1.
- It also left the reader in a state fprintd refuses (`Ignoring device due to initialization error: unsupported firmware version`), so fingerprint unlock did not work at all on resume.
- Trading a working unlock for 0.9 s is not a trade worth making, so there is no knob for it.

**It fails to match.** This is the larger half, and no kernel knob touches it. Enrolling one finger means a slightly-off placement fails: the measured resume above spent 4.7 s waiting for a finger and then failed twice before the third attempt authenticated, at 8.0 s. More enrolled fingers is the fix:

```
fprintd-enroll -f left-index-finger
fprintd-enroll -f right-thumb
```

Two other devices resume badly and are worth knowing about, though neither gates the unlock:

- the 5G modem fails with `-22` and does a full recovery cycle;
- the Thunderbolt xHCI controller reinitialises, which makes usb1 and usb2 report `root hub lost power or was reset`.

### Tunables

#### What the battery policy sets by itself

**Runtime power management and the HDA codec.** Beyond the GPU, the battery policy sets runtime power management to `auto` on PCI devices whose drivers left them pinned at `on`, and lets the HDA codec sleep between sounds.

- `auto` grants permission to suspend; whether a device takes it is up to its driver, and a busy one will stay awake.
- Both are reverted on AC. The runtime PM changes are recorded in `/run`, so only the devices the policy actually changed are put back, rather than forcing the whole bus to `on` and overriding choices the drivers made at boot.

**Wi-Fi power save is on, on battery,** and back off on AC.

- Some distributions turn it off for every machine, and their reasons are good ones: 20-300 ms latency spikes on an idle link, and Intel BE200/BE211 firmware that drops the link outright when the radio naps.
- Neither applies on battery on the P1 Gen 4i. The radio is an AX210, which is not one of the parts with that firmware bug, and a page load and a video stream both buffer through the latency.
- The hardware profile installs `/etc/NetworkManager/conf.d/nova-hw-wifi-powersave.conf` with `wifi.powersave = 1` ("ignore"), because NetworkManager otherwise rewrites the flag at every connection activation, and a roam or a resume would quietly undo it.
- Set `WIFI_POWERSAVE_ON_BAT=off` to disagree.

#### Chargers on USB-C

**A charger on USB-C can get the battery's policy while it charges** (fact 59): `USB_C_CHARGER=battery`, which the P1 Gen 4i's hardware profile sets in `/etc/nova/power.conf.d/50-nova-hw.conf`. That is for a brick, a power bank or a travel hub; a desk that charges the laptop, a monitor or a USB-C dock, gets the plugged-in policy. The default, `ac`, is for laptops that charge on nothing but USB-C: under it the ports are not looked at, and the mains supply decides, as before there was a choice.

- The ACPI mains supply (`AC`) is online for any charger here, the slim-tip adapter and USB-C alike. A USB-C charger shows on its port's supply too: `ucsi-source-psy-USBC000:00N`, type `USB`, online while the port takes power in, not while it gives it. UCSI here gives no wattage (`current_max` and `voltage_max` are 0, and the PD objects are not exposed), so the rule goes by the connector, not the watts.
- **`nova-power` alone decides the side** (`power_side`), and applies it (the discrete GPU, the battery extras). USB autosuspend is the exception: it runs on battery alone, and any charger, a USB-C brick under the battery's policy too, keeps every USB device awake (`usb_charger_in`), as a USB device is let sleep for the battery's sake and costs a lag. `/run/nova-power.source` holds the side it last applied, and everything else follows that file: `nova-powerd` for the tiers and the fan curve (`Mains`, read every poll, a file in `/run` that asks the EC nothing), `nova-power-profile` and the shell (`Commons/PowerSource.qml`) for the power mode, and `nova power status` for what it says. So a setting such as `USB_C_CHARGER` is everyone's at `nova-power`'s next run. Until 2026-12-05 `nova-powerd` decided the side again for itself, from the settings it read at its start, and a `USB_C_CHARGER=ac` added under it left it on the battery's limits while everything else was plugged in. The battery's figures (charging, full) stay UPower's, and its time left or to full is Nova's own (`nova battery time`).
- **A desk is told from a brick by its hub and a display** (`usb_c_desk`): a port that takes power in, by its own supply (UCSI names it after the connector, so `port0` is `ucsi-source-psy-USBC000:001` and `port1` `:002`), with a USB hub linked under its partner (`portN-partner/3-4`, the monitor's or the dock's), while a display other than the laptop's panel is connected. The hub and the display are one rule for a desk (`usb_desk_hub`): a hub that says it has its own power (bit 6 of `bmAttributes`) and is not the laptop's (`removable` is not `fixed`), and a DRM connector other than `eDP`, `LVDS` or `DSI` whose status, as the kernel keeps it, is `connected`, with the display's EDID (`external_display_connected`, the one check the discrete card's displays are counted by too); reading them probes nothing and wakes no card. A brick or a power bank has no USB device behind its port. A travel hub that passes a brick through has a hub that says the same, and no display, so it keeps the battery's policy, as its 45-65 W are not enough for the plugged-in one. These are the kernel's records and ask the EC nothing. A monitor without a USB hub counts as a brick (UCSI here lists no DisplayPort mode on the partner), and so does a Thunderbolt dock: its USB devices sit behind its own controller, tunnelled, not under the port.
- **On the P1 Gen 4i a monitor on USB-C is the discrete card's** (`DP-5`, fact 53), and while the battery's policy has that card off the bus its connectors are not there to read. So a desk plugged in on the battery's policy is a desk only once the card is back on the bus for its display; `auto` looks at the side again after each run, so it becomes one in the run that brings the card back. A plug into USB-C brings the card back on the bus to look for a display, and keeps it there for one (`nova-power look`, fact 62).
- The two supplies come online by an event each, in no set order, and `99-nova-power.rules` matches both types. `auto` waits up to 2 s (`USB_C_SETTLE_TENTHS=20`) for what may still show: from the battery's policy, a port, while only the mains supply shows, before putting the card on the bus; and at a port's own plug-in, from either side, a desk behind that port, as a monitor's hub may bind later and its display later still. A charger that was there at the policy's last run is not waited for again (`/run/nova-power.usb-c` holds the ports that took power in then), so a brick's run at a resume or at another charger's plug event is the battery's at once. It logs how long each took. The slim-tip adapter's full power comes that much later, as does a brick's battery policy at its plug-in. Before its first look for a desk it asks the discrete card's connectors, once its driver has registered it: nvidia-drm knows a display there only once something has asked, and at boot nothing has, so every boot at a desk waited the whole 2 s (fact 59).
- **At a desk, its hub or its display away a moment is waited for too.** On the plugged-in policy, while the port a desk was found on still charges (`port0 desk` in `/run/nova-power.usb-c`), a hub or a display missing gets the same 2 s before the battery's policy: the monitor's USB enumerated again after a resume, a KVM monitor switched to another computer, a monitor that turns its USB off in standby. Their return after longer is no plug-in: a choice of the discrete GPU made by hand at the desk stands (`gpu_plug_in`).
- A desk's hub that binds later still runs the policy again: `usb-added` runs at every USB device's bind, and for a hub on the root port of a USB-C connector that takes power in (`/sys/bus/usb/devices/3-4/port/connector`) it starts `nova-power.service` while the battery's policy holds. A USB stick or a key on either port runs nothing, nor does a hub on a port that gives power out.
- With the slim-tip adapter and a brick both in, the port's supply is online, so it is the battery's policy: the port cannot say which one the EC draws from. With a desk beside the slim-tip adapter it is the plugged-in policy, as with the desk alone: the two read the same.
- A port's supply also changes when a USB-C device or display comes or goes; the policy run that follows finds the side where it was and re-applies it, as after a resume.
- Before `nova-power`'s first run at boot there is no side yet, and `nova-powerd` goes by the mains supply alone, read when the udev rule touches `/run/nova-powerd.mains` and every 30 s besides.
- `nova power status` says `USB-C charger, battery policy`; Settings' readout says `on USB-C power`, and gives no battery draw while it charges. While the governor runs, Settings takes the side from the governor's own state, the one its limits are for, so it never says plugged in beside the battery's limits.

#### The opt-in knobs

The tunables are read from the hardware profile's drop-ins in `/etc/nova/power.conf.d/*.conf`, then from `/etc/nova/power.conf`, which wins. `nova-power` reads them at each run, and `nova-powerd` again at its next look after a change to any of those files, a second away while anything moves and five at most once all is still, with no restart (`systemctl reload nova-powerd` asks at once). A side `nova-power` applies ends its wait at once, by the rename that puts `/run/nova-power.source` in place. The remaining knobs are **opt-in**, in `/etc/nova/power.conf`. `PL1_ON_BAT`, `PL2_ON_BAT` and `CPU_MAX_PCT_ON_BAT` do nothing while `nova-powerd` runs, which is the default: its tiers set those registers.

```sh
PL1_ON_BAT=30                # sustained CPU power limit on battery, in watts
PL2_ON_BAT=45                # burst limit; must be at least PL1_ON_BAT
CPU_MAX_PCT_ON_BAT=60        # frequency ceiling, percent of the top turbo clock
ASPM_ON_BAT=powersave        # or powersupersave, which adds the L1 substates
NMI_WATCHDOG_ON_BAT=off      # disable the lockup detector on battery
```

**`PL1_ON_BAT` is the one that changes anything under load.** Firmware here leaves the sustained limit at the AC figure on battery (109 W on the P1 Gen 4i, against a 45 W part), so a busy browser is free to empty the battery as fast as the cooling allows. Capping it is safe in the way undervolting is not: the worst case is a slower CPU, not an unstable one.

PL1 is an *average over a time window*, and the firmware sets that window to 56 seconds, so a burst lasting most of a minute escapes the cap entirely. Setting `PL1_ON_BAT` therefore also shortens the window to 10 s; both values are restored on AC. Check `nova power status -v` afterwards: it prints the limit and the window, and DPTF drives the same registers, so it is worth confirming rather than assuming.

**`PL2_ON_BAT` is the one you feel rather than measure.** PL2 governs the burst before PL1's average catches up: 135 W here against a 45 W part, over a 2.44 ms window, so every page render is allowed a spike at three times TDP.

- The energy in one burst is small; the heat is not, and it is where the fan noise and the warm palm rest come from.
- Capping it makes the machine run cool rather than merely last longer.
- It must be at least `PL1_ON_BAT`. A burst limit below the sustained limit is a contradiction, and it is refused rather than written.

**`CPU_MAX_PCT_ON_BAT` is the answer to "why is it hot when I am only reading a web page".** Under HWP, `intel_pstate` will still walk to the top of the range to scroll, and the last third of the frequency range costs disproportionately more power than it returns in speed.

- This part reaches 4.8 GHz on a 2.5 GHz base clock, so a ceiling below about 52 takes turbo off the table entirely.
- It is a ceiling, not a target: nothing is slower until something actually asks for more than the ceiling.

**`ASPM_ON_BAT` is off by default**, because forcing L0s/L1 on every link can upset a device that is merely ASPM-tolerant, and the symptom is a hang. On the P1 Gen 4i it does nothing at all: the firmware keeps ASPM to itself (the kernel logs "FADT indicates ASPM is unsupported"), and `nova power status` shows the policy as the firmware's.

**`NMI_WATCHDOG_ON_BAT`** saves very little and costs you the hard-lockup detector.

#### Boost, for a compile

What *does* ask for the whole CPU is a compile, which is what `boost` is for:

```sh
sudo nova power boost        # 30 minutes
sudo nova power boost 90     # or as long as the build takes
sudo nova power boost off    # early
```

- It lifts both CPU caps for a bounded stretch (the governor's top tier, while it runs).
- It schedules its own expiry through `systemd-run` before lifting anything, so a boost that fails to schedule leaves the machine capped rather than uncapped forever.
- The marker, `/run/nova-power.boost`, is read by both halves, so it works whichever is managing the CPU, and a resume, a replug or the retry timer cannot end a boost halfway through a build.
- `status -v` says when one is active.

The energy-performance preference and the platform profile are *not* touched by any of this. Those are power-profiles-daemon's, and two things writing them means the last writer wins.

#### thermald

`thermald` is installed on this machine and deliberately not running. It drives the same RAPL constraints the governor does, so leaving it off is what makes `status -v` mean what it says.

### The governor

**`nova-powerd` is the continuous half, and it exists because RAPL gives you the opposite of what a laptop wants.**

- PL1/PL2 is *high briefly, low sustained*: a burst gets 135 W and a long job gets throttled.
- What is wanted is *low briefly, high sustained*: a browser must never reach 4.8 GHz to scroll a page, and a compile must have everything.
- No register does that, because it is a policy about time, and a policy about time needs something awake to watch the clock.

#### The ladder

Four tiers, and a ladder that gets harder to climb. It holds on battery, and plugged in in Balanced or Power Saver:

| tier | PL1 | PL2 | ceiling | iGPU | reached after |
|---|---|---|---|---|---|
| `light` | 12 W | 18 W | 45%, turbo off | free | the default |
| `mid` | 18 W | 28 W | 70% | free | 8 s of load |
| `full` | 28 W | 42 W | 100% | free | 16 s more |
| `turbo` | 40 W | 60 W | 100% | free | 24 s more |

**The dwell is the whole design.**

- Climbing needs sustained load, longer at every rung, so about a minute of unbroken work to reach the top, which nothing but a real job produces.
- Falling needs 25 s of quiet, so the gaps between files in a build do not cost a re-ramp.
- Between the two thresholds nothing moves at all, which is what stops a load hovering on the line from oscillating.
- `iowait` is not counted as busy: a build waiting on the NVMe is not asking for frequency.

#### The mode

**The power mode decides how much of the ladder there is.** The governor reads it from the platform profile power-profiles-daemon sets (the CPU's energy preference where there is none). Each power source has its own mode (`nova-power-profile`):

| mode | tiers | climbing |
|---|---|---|
| saver | `light` only | never: battery first, and `nova power boost` for the job that needs more |
| balanced | `light` to `turbo` | as above, about a minute to the top |
| performance | `mid` to `turbo` | four times as fast: 4 s to `full`, then 6 s more to `turbo` |

- **Saver is where every unplug starts**, and where a restart on battery starts too: a mode chosen on battery lasts until the next plug-in. A performance chosen for one job and then forgotten stayed for a day and a half, and drew about 30 W through a YouTube video (fact 52 in the P1 Gen 4i notes).
- **A change of mode** starts the ladder again at the new mode's bottom, and so does a plug or an unplug.
- **A boost outranks the mode, and temperature outranks both:** a package past 85 °C steps down a tier, below the mode's floor too.

#### Why the ceiling, and why the iGPU

**The ceiling is the lever; PL1 is the safety net.** Power goes roughly as *f·V²* and V tracks f, so the top of the frequency curve costs several times what it returns. 45% of 4.8 GHz is about 2.16 GHz, under the 2.5 GHz base ratio, so turbo is unreachable before `no_turbo` even says so.

PL1 is not set lower on purpose. `intel-rapl:0` is the **package** domain, with `core` and `uncore` beneath it, so the iGPU spends from the same budget. 4K decode plus a 3840x2400 display pipeline is several watts of that, and a PL1 tight enough to look impressive is a PL1 that stutters video.

**The iGPU is the half people miss.** Measured here with a windowed 4K YouTube playing, the integrated GPU sat at 1100-1200 MHz against a 350 MHz floor, to *composite a desktop*, not to decode anything. i915's waitboost is why: a client stalling on a buffer boosts the GPU to `gt_boost_freq_mhz`, which ships at RP0. The governor caps both that and `gt_max_freq_mhz` on the lower tiers.

#### Plugged in

**Plugged in, Performance is everything**, turbo and the whole frequency range, to Nova's own limits of 109 W sustained and 135 W in bursts, held in both copies of PL1 (fact 50 in the P1 Gen 4i notes). It is the mode plugged in until another is chosen there, and a boost plugged in is everything too.

They are the firmware's own figures, and nothing lower would help: under a long load the package reaches its 96 °C at 50-60 W, so its heat is the limit plugged in, and the fans are what is worth having more of.

**Balanced and Power Saver plugged in keep to the ladder**, in the same range as on battery, for a computer that runs cooler and quieter at a desk: saver on `light`, balanced climbing to `turbo` in about a minute. The fans keep the plugged-in curve, and the firmware's second copy of PL1 is not held, since a tier's own limit is lower. `nova power status -v` says `ac/light` and the like, and Settings "Light, plugged in".

The mode read at a plug or an unplug is the other side's for a second or two, until the shell puts this side's back; the ladder starts at the floor of whichever it reads, as at any change of mode. At boot power-profiles-daemon is not running yet when `nova-power` sets the side's mode, so that goes in the state it starts from (`/var/lib/power-profiles-daemon/state.ini`): nothing waits on the daemon, which starts after the boot's own targets, and the login screen has the side's mode. The daemon's very first start has no state yet: it starts in Balanced, and the first plug, unplug or login sets the side's mode. The shell's login puts back a mode chosen plugged in.

#### One writer per register

The governor owns exactly PL1, PL2, `max_perf_pct`, `no_turbo`, the iGPU clocks and the fans.

- EPP and the platform profile stay with power-profiles-daemon.
- The discrete GPU, Wi-Fi, ASPM and runtime PM stay with the edge policy.
- One writer per register is enforced by `/run/nova-powerd.owns-cpu`, which the bash half checks before touching any of them.
- One side for both: the governor's limits and fans are for the side `nova-power` applied (`/run/nova-power.source`), never for one it works out again (see Chargers on USB-C), and its state line names that side, which Settings' readout shows beside the limits. The cost: it follows a plug event only once `nova-power` has applied it, after the side's power mode is set (up to 3 s). A plug event that lands as an `auto` run ends, merged into it by systemd, is the next run's at once (`nova-power.path`), where it waited for `gpu-auto`'s look two minutes on, and before that the governor followed the mains supply at its next poll; working the side out again in the governor would be a second copy of the rule, which could disagree with the first.

#### Fans

**Off by default in the sense that matters.** `FAN_CONTROL` defaults on, but is gated on `thinkpad_acpi` having been loaded with `fan_control=1`, which the hardware profile writes to modprobe.d (`nova-hw-thinkpad-fan.conf`) and which needs a reboot. Until then it is a no-op with one line of explanation.

**The fans follow Nova's own curves, not the EC's.** The EC's stops at about 3,600-4,000 rpm with the package held at its 96 °C, short of what the fans can do, and spins them at about 2,500 rpm on an idle desktop plugged in.

Two curves, a level (0 to 7, then full speed) from the temperature it starts at:

| | still to | 1 | 2 | 3 | 4 | 5 | 7 | full speed |
|---|---|---|---|---|---|---|---|---|
| plugged in | 55 °C | 55 | 62 | 68 | 74 | 79 | 84 | 88 |
| on battery | 70 °C | 70 | 78 | | 84 | | 88 | 92 |

- **Plugged in** there is no battery to spare, and any load that lasts reaches full speed.
- **On battery** a warm chassis is cheaper than a spinning fan, which is most of a watt, and the tiers keep the package cooler anyway.

**The temperature** is the hottest of the package and the EC's own sensors: the board, and the discrete GPU while it is awake. The EC reads the card without waking it, and has nothing for it while it sleeps, when it makes no heat. The EC's own CPU sensor is not read: it follows the package a few seconds behind, and the package's own sensor says the same for nothing.

- The curve reads an average: of the last five seconds or so while the heat rises, the time the heatsink takes to follow, so the fans rise as heat builds and not at each one-second spike; of the last ten while it falls.
- They rise at once and come down slowly, a level at a time, once the average is 3 °C below where the level starts: full speed after 30 s, levels 5 and 7 after 50 s each, the quiet levels after 12 s, counted while the heat falls or holds (up to a degree over the average: a steady 60 °C after a cooler minute stays just over an average closing in on it, and counted only under it, the fans stayed at 7 for good). With 12 s for every level a build's pauses set them hunting: 383 changes in a boot, a typical run 5, 7, 5, 4, 5, full in four minutes.
- Each EC sensor read is two of the EC's interrupts, so they are read as often as the answer can matter. While the discrete GPU is awake (its runtime state in sysfs says so without waking it; the card is the one `nova-power` recorded in `/run/nova-power.nvidia-pci`, which it does at every boot on the P1, so an eGPU or a dock's display controller is not taken for it; with no record, the display controller the screen did not start on is, and looked for again once it is gone) every 3 s: a job on it heats its sensor faster than the board's ever move. Otherwise every 10 s while the board's lead (in the curve's range and within 8 °C of the package, or over it, as after a build) or move (2 °C since the read before), and every 30 s while steady under the package. Measured over 39 minutes of builds plugged in, 313 reads an hour of five sensors, 0.9 interrupts a second, where every 3 s of seven was 1,200 and 4.7 (fact 56). The package's own sensor costs the EC nothing and is read at every look (below).

Four things stand between that and a hot machine, in order:

1. Anything at `GOVERNOR_TEMP_CRITICAL` (92 °C) for three polls, the package or the GPU, has full speed at once, whatever the curve says.
2. With no package temperature to go by, the fans go back to the EC.
3. systemd's `ExecStopPost` runs `nova power daemon-stopped`, for the case where the daemon is killed outright and its own restore never runs.
4. The EC's own watchdog, refreshed every ten seconds or so, takes the fans back about thirty seconds after this process stops existing, needing nobody.

The level is written when it changes; again where the EC may have taken the fans back, after a resume and when a watchdog refresh reached the EC later than the watchdog's thirty seconds; and once a minute all the same, so that fans the firmware took back some other way are Nova's again within the minute. The watchdog is `thinkpad_acpi`'s own timer and asks the EC nothing; a level write is an EC transaction, which every refresh, every 11 s, used to spend on a level that had not moved. A level change is logged at debug priority, the lowest: the journal keeps it as it keeps every line, and `journalctl -u nova-powerd` shows it, but `journalctl -u nova-powerd -p info` leaves the fan steps out, as they were most of the daemon's journal.

#### How often it looks

**A second apart while anything can move, five seconds once nothing does.** Each look is a wakeup, and its read of the package's temperature is two more (the kernel asks a register of one of the package's CPUs, and waits for it): a look every second was 185 wakeups a minute, all day, on battery too (fact 64 in the P1 Gen 4i notes). Five still looks in a row set the next five seconds apart. Still is all of:

- the package held to the mode's lowest tier (`light`, or `mid` in Performance), with no boost: plugged in in Performance, where the package may draw everything, the looks stay a second apart for good;
- no more busy than counts as done (`GOVERNOR_BUSY_FALL`);
- the package, and what the fans go by, 10 °C or more under the lowest heat anything acts at: the fans' first step on the curve in use (70 °C on battery, 55 °C plugged in), or the throttle;
- the fans at rest, or the EC's, and the discrete GPU asleep.

**A long wait ends early for what a second's look was there to see**, each of which the kernel tells:

- a load that makes tasks wait for a CPU: a CPU-pressure trigger (`/proc/pressure/cpu`, 20 ms of waiting in two seconds), seen within about two seconds. Its file is opened with `CAP_SYS_RESOURCE` set aside, so that the kernel weighs it with the averages it works out every two seconds anyway: with the capability, root's, it would poll for it in a thread of its own ten times a window while tasks wait, which cost more wakeups than the long waits saved (fact 64);
- a plug or an unplug, and a boost begun or ended: `/run/nova-powerd.mains` and `/run/nova-power.boost`, watched;
- a change of power mode: the platform profile, which the kernel notifies;
- a resume: the wall clock's jump.

The look then is no still one, so the next is a second later, and the ladder's dwell starts no more than two seconds after where a second's look would have started it: the trigger fires at the kernel's next two-second tick, where a second's look saw the load within one. A look 3 °C warmer or 10 points busier than the one before is looked at again a second later, and stays a second apart while it goes on rising. What is left is a load of fewer threads than the CPU has, which makes nothing wait: it is seen at the next look, up to five seconds later, drawing no more meanwhile than the lowest tier allows (18 W in `light`, 28 W in `mid`), and from then on every second. So is the discrete GPU woken during a long wait: the next look sees it awake, and its heat is read every 3 s from there, so the fans can follow a job on it up to about eight seconds after it began. A stop or a reload signalled just before a long wait begins is seen when the wait runs out, five seconds at most.

The tests in `daemon/src/pace.rs` drive the real governor and fan curve both ways, a look every second and the paced one, over loads and heat steps started at every tenth of a long wait: a load that makes tasks wait climbs each rung no more than two seconds after the second's looks did, heat within 10 °C of acting is looked at every second exactly as before, and a still machine settles to a look every five seconds; `wake.rs`'s tests end a wait with the files watched in `/run`, take a long wait only with all four wakes, and set the trigger as any user's even with the capability (as root with it, or a process with every capability in a user namespace of its own, which the kernel takes for root's; that test fails where it can be neither, so a plain `cargo test` leaves it out, and `cargo test -p nova-powerd -- --ignored` runs it on a Nova machine: CI's container can be neither); the loop's call on whether a look was still is `pace::Since`, tested on its own. Without one of the four wakes (an older kernel, a sandbox) the looks stay a second apart. The state line in `/run/nova-powerd.state` is written only when it changes, whole (a new file renamed over it), where it was truncated and rewritten at every look.

### Finding the rest of the watts

**`sudo nova power doctor` names what keeps the platform out of its deepest idle.** It reads the platform controller's latency-tolerance table and the package C-state residency (Intel's pmc_core; an AMD processor has neither, and skips them), how deep the last sleep went (nova-hw-last-sleep) and, on AMD, when it never got deep, which of the chip's blocks held it awake (amd_pmc's smu_fw_info), whether the panel is self-refreshing (i915's PSR, amdgpu's PSR and Panel Replay), and which PCI devices never sleep.

The LTR table is the useful part: an IP block advertising a short latency tolerance forbids the platform from entering its deep package states, and the table names it.

**On the P1 Gen 4i the table pointed at the right device for the wrong reason.**

1. xHCI advertises 500 µs, and the first reading of that was "the Bluetooth mouse, in use, nothing to do".
2. But ignoring the LTR changes nothing: the package still never reaches PC10.
3. What blocks it is the USB controller never sleeping, because two devices on it were pinned awake and polled every millisecond: the Bluetooth controller (autosuspend off in the hardware profile, for mouse lag) and a mouse receiver (the kernel's default for HID).
4. Let both autosuspend and the controller sleeps: PC10 goes from 0% to about 70%, and the idle desktop drops from 10.7 W to 8.5 W.
5. On battery `nova-power` now does that for every USB device the kernel left awake, with a 10 s delay for input devices, and leaves audio devices alone. It puts them back on AC.
6. A USB keyboard with a light on was still awake: the kernel's `usbhid` will not suspend one while any of its LEDs is lit, and Nova turns Num Lock on. A NuPhy keyboard's 2.4 GHz dongle never slept in hours on battery, with PC10 at 0%. On battery `nova-power` sets `usbhid.ignoreled`, and the dongle slept 9 s later. A wired keyboard may put its lights out while it sleeps; AC puts the kernel's rule back.
7. On 12-04 a mouse's receiver and a keyboard's dongle in a USB-C monitor's hub slept ten seconds after each use at a desk: the monitor charged the laptop over USB-C, which on the P1 is the battery's policy, and USB autosuspend followed the policy. AC had put nothing back because nothing had run on AC. Now any charger keeps USB devices awake, and a device bound as its charger comes (a monitor brings both, in no set order) looks at the side again once it is written down, so one of the two runs puts it back (`usb_pm_added`), and its line in `/run/nova-power.usb-pm` with it, so that `status` does not go on to say "1 devices set to auto" (review 137).
8. On battery alone, input behind a hub that has its own power and is not part of the computer (self-powered in its descriptor, on a port the firmware calls removable: a monitor's or a dock's) stays awake too while a display other than the laptop's panel is connected, its EDID read through (`usb_behind_desk_hub`): a travel hub's HDMI converter can say "connected" with nothing in it, but no EDID comes then. That is a desk, where a lag at every first movement is felt all day, and the display there keeps the package from its deepest states anyway. A travel hub the port powers, and the hubs inside the laptop, do not count, nor does a self-powered one with no display: a USB-C travel hub that can pass a charger through says it is self-powered with no charger in it too (review 137). A display connected or disconnected runs the policy again (`display-changed`, from the card's change event with HOTPLUG set), on battery alone and with input behind such a hub only: input let sleep before the display came is awake again (`usb_pm_desk_awake`), whichever cable went in first, and the input there sleeps once no display is connected (recheck 168).
9. **The P1 Gen 4i's own hardware profile turns USB autosuspend off** since 2026-12-05 (`USB_AUTOSUSPEND_ON_BAT=no` in `50-nova-hw.conf`): Andre's keyboard and mouse receivers lagging each time they woke was the most annoying thing on that laptop. With it off nothing USB is changed on battery, neither a device's `power/control` and delay nor `usbhid.ignoreled`, and a device plugged in on battery is left as the kernel set it, with no read of the mains supply at its bind. What an older policy let sleep before it was turned off is woken at the next run, once, as on AC. The cost is the PC10 above, about 2 W at idle on battery. `USB_AUTOSUSPEND_ON_BAT=yes` in `/etc/nova/power.conf` lets the devices sleep again, on any computer the policy runs on.

`nova power doctor` lists the USB devices that are awake too, as it was a USB device each time.

Panel Self Refresh was already enabled (PSR1; the panel does not support PSR2 or Panel Replay, so there is nothing further to switch on). Hardware video decode was already working.

That is the usual shape of this exercise:

1. the large win is the discrete GPU;
2. the second is the power limit under load;
3. after that, whichever single device keeps the platform out of its deepest idle state.

The table names a suspect; `ltr_ignore` and the package C-state counters say whether it is really the culprit.

### Browsing and video

Two of the levers are not the governor's at all, because they belong to the compositor. The first is in the P1's hardware profile, its `hyprland.lua` (`data/hardware/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/`).

#### Direct scanout

**With it off (Hyprland's default), a fullscreen video is composited into a fresh full-resolution buffer and blitted to the panel every frame.** On a 3840x2400 display that is the largest single thing the integrated GPU does during playback, and none of it is necessary: the client's own buffer can go straight to the display controller.

- `hyprctl monitors` says `directScanoutBlockedBy: user settings` while it is off.
- `render:direct_scanout` has to be `1`; `2` engages only for surfaces tagged `game`, and a video is tagged `video`.
- The compositor falls back to compositing by itself the moment something has to be drawn on top, so a notification or a screen recorder costs correctness nothing.

#### 48 Hz

**The panel can run at 48 Hz, by stretching vertical blanking; Nova does not ship it.**

- The panel advertises one mode, `3840x2400@60`, but its EDID also says `Display supports continuous frequencies` with ranges `48-60 Hz V, 148-148 kHz H`.
- The horizontal rate is pinned, so the way down is to keep the 592.56 MHz pixel clock and stretch vertical blanking (3086 total lines instead of 2469), rather than slowing the clock, which would drop the horizontal rate to 118 kHz and out of spec.
- That is 20% off every per-frame cost while anything animates, and it puts 24 fps video in a clean 2:2 cadence.
- It also makes scrolling visibly less smooth, and a mode change is the one class of change here that can cost a login, so Nova sets nothing.

#### What was already right

What was *already* right, so nobody re-tries it: **hardware video decode.** There is no `vainfo` on this machine, so it was checked by calling `libva` directly: `vaQueryConfigProfiles` on the iGPU's render node returns `VLD` decode for H264, VP9 profiles 0-3, HEVC and `AV1Profile0`, and Chrome's GPU process has `iHD_drv_video.so` mapped. YouTube's AV1 is being decoded in silicon; forcing VP9 or h264ify would make things worse, not better.

#### What a page costs

**The browser itself is still the largest term.** Chrome's GPU process alone held 7.6% of a core continuously across six hours with 23 renderers open, before anything was playing.

**What a page costs is mostly whether anything on it moves.** The panel does PSR1, self-refresh of the whole frame or nothing, so a single animated pixel takes it out of self-refresh, and the display engine reads the full 3840x2400 frame from memory sixty times a second.

Measured on 2026-11-10, battery, power-saver, backlight 180/600, PC10 working (fact 54):

| | battery |
|---|---|
| idle desktop | 7.7-8.5 W |
| Chrome, a page of text | 8.7 W |
| the same page with one 48 px spinner | 13.4 W |
| the spinner, Energy Saver on (30 fps) | 12.7 W |
| video, 2160p30 AV1, fullscreen | 15.0 W |
| video, 1080p60 or 2160p60 AV1 | 17.0-17.7 W |

**Frame rate costs more than resolution:** 1080p60 draws more than 2160p30, because each frame is composited twice at panel resolution, once by Chrome and once by the compositor.

Tried during playback and worth nothing measurable:

- direct scanout itself (mpv at scale 1, the only way past the opaque check: 17.6 W with it, 17.9 W without);
- Chrome's `WaylandOverlayDelegation` (it does clear Hyprland's `SURFACES` blocker);
- the iGPU cap at 500, 600 or 1100 MHz instead of 800 (lower drops frames and keeps the package awake longer);
- the uncore capped at 2.0 or 1.4 GHz.

That 0.3 W was mpv's case, whose own scaling keeps the GPU busy anyway. Chrome fullscreen at 1.6 keeps Hyprland's render engine 61% busy for the compositing alone, so Nova now carries the opaque check's fix (`packaging/hyprland/opaque-region-surface-size.patch`, fact 58 in the P1 Gen 4i notes); what it saves on the panel is to be measured with it installed.

`WaylandOverlayDelegation` could not have helped, and a newer Hyprland will not change that. Chrome turns overlay delegation off whenever the compositor offers `wp_fractional_scale_v1` (`WaylandConnection::ShouldUseOverlayDelegation()`: sub-pixel viewport sizes and subsurface positions would be needed, "which currently isn't present on any non-exo Wayland compositors"), and Hyprland offers it, at 1.6 as at any scale. So Chrome composites the video into its own window every frame. Checked on Hyprland's main of 2026-11-25, which does take YUV buffers (added 2026-11-19, after 0.57.2, with `wp_color_representation_v1`): with the flag and `--enable-hardware-overlays`, Chrome 158 still sends only its RGBA window buffers (a `WAYLAND_DEBUG` trace: no NV12 buffer, one subsurface, the full-screen notice), and its GPU time per frame is the same with and without the flag. 0.57.2 offered no YUV buffers to clients at all ("Do not advertise YUV until the renderer supports it" in `initDRMFormats`).

#### YouTube's Ambient mode

**The glow YouTube draws around the player in its dark theme costs more than the video.** Measured on 2026-11-25 in a nested Hyprland at the panel's size and scale, a throwaway Chrome playing a 2160p60 AV1 video in a window, the GPU time read from the DRM clients' `fdinfo`:

| | Chrome, GPU per frame | Chrome, CPU | dropped frames | Hyprland, GPU per frame |
|---|---|---|---|---|
| Ambient mode on | 12.6 ms | 93% of a core | 13 a second | 6.4 ms |
| Ambient mode off | 3.0 ms | 45% | under 1 a second | 3.4 ms |

On the panel that same windowed video drew 21 W against 8-9 W with it stopped, with the iGPU 94% busy at its 800 MHz ceiling, Chrome's share (57%) matching the Ambient mode case above. It is YouTube's own setting, in the player's gear menu, which Nova cannot reach from outside the page.

#### Hyprland's own copy

**Hyprland drew every frame twice:** into a work buffer, then a copy of what changed into the display's buffer. The work buffer is for what reads back what has been drawn (blur, zoom, a screen shader, a capture), and Nova blurs only behind terminals, so most frames had the copy for nothing. Nova's Hyprland draws such a frame straight into the display's buffer (`packaging/hyprland/draw-straight.patch`, checked by `tools/straight-check`). Measured the same way as Ambient mode above, with a 2160p60 video filling a window, on battery (the GPU held at 800 MHz): Hyprland's GPU time 6.4 ms per frame with the copy and 4.0 ms without, its render engine 38% busy against 23%. Drawn straight, the pixels along each window's edges are cleared first, as the work buffer was, because a window's opaque region, rounded to pixels, can claim a pixel at its edge that the window does not draw; that costs about 0.1 ms per frame, where clearing everything that changed cost 1.3. What it saves on the panel's battery is not measured yet.

#### Chrome's Energy Saver

**Chrome's Energy Saver does work on Linux, and Nova turns it on.** "Turn on when the computer is unplugged" (`performance_tuning.battery_saver_mode.state = 2` in Local State) sees the battery with no flag at all:

- started on battery, a page's `requestAnimationFrame` runs at 30 instead of 60, and plugged in at 60;
- it follows the power source while Chrome runs: unplugged at 21:38:27, the page was at 30 within ten seconds, with no restart;
- video is untouched.

Chrome hides the section in its settings on Linux all the same, because it does not think the computer has a battery, so the setting has to be written into Local State. Nova turns it on once per profile at login (`nova-chrome-energy-saver`), while Chrome cannot yet be open to write its own copy back. After that it is Chrome's setting.

### Undervolting

**The undervolt is `nova power undervolt`, and works only where the firmware lets it.**

Undervolting an 11th-gen mobile part goes through the overclocking mailbox at MSR `0x150`, gated after Plundervolt (CVE-2019-11157) and locked by vendor firmware on business laptops. As shipped, a P1 Gen 4i (i7-11850H, microcode `0x58`) takes a −5 mV offset to the CPU-core plane and reads back **+0.0 mV**: the silent-ignore form of the lock.

Its firmware's hidden Advanced menu has the switch, **Overclocking Lock**. The way in, and what an opened one took (−70 mV passed, −80 mV logged machine checks), are fact 16 in [thinkpad-p1-gen4i.md](../../docs/hardware/thinkpad-p1-gen4i.md).

- **The AC/DC loadline trick**, often suggested as a way around a locked undervolt, is not one: it is a *different command to the same mailbox*, behind the same lock.
- **Test it correctly.** A zero-offset write that reads back zero proves nothing, because a locked mailbox returns exactly that. Only a non-zero round trip distinguishes "accepted" from "silently discarded", which is why `nova-undervolt` reads every offset back.

With the lock open:

```sh
nova power undervolt set -70      # core and cache; asks for your password
nova power undervolt set -80 -70  # the core's, then the cache's
nova power undervolt              # what is set, and whether the CPU has it
sudo nova power undervolt         # plus the CPU's own registers
nova power undervolt compare -80 -70
nova power undervolt off
```

Settings → Performance has the same, with a slider each for the core and the cache.

An AMD processor has no such mailbox, and the undervolt is Intel's alone: `nova power undervolt` says so, `set`, `on` and `compare` stop before the password, Settings shows no sliders, and no register is read for it, as root either. An offset that came with the disk from an Intel computer is held at boot (it is that CPU's, not this one's); status and `nova doctor` say it is set and that `nova power undervolt off` forgets it.

#### Core and cache

**On some of these CPUs the core and the cache share one voltage**, at the higher of what the two offsets ask for: a core offset deeper than the cache's changes nothing there, and a core alone nothing at all. On the P1 Gen 4i the core's is its own: at 4.4 GHz, -80 mV on the core with -70 on the cache ran 10 mV below -70 on both.

`compare` measures it on yours, with the undervolt set now on:

1. it runs one core flat out (every core, with `--all`);
2. it reads that core's voltage from IA32_PERF_STATUS (MSR `0x198`), twenty times with the offset set now and twenty with the one given, twice over in turns;
3. it compares the readings at the clock both have;
4. it puts the offset set now back.

The machine-check watch is on throughout. The answer holds for the load it ran: which of the two asks for more can change with the clocks.

#### When it is applied, and held

- It is applied at boot and again after every sleep.
- The first machine check takes it off, and so does the boot after one that ended without shutting down while it was on.
- Either way it stays off ("held", with the reason, in Settings → Performance and `nova doctor`) until `nova power undervolt on`.

Find the depth with a stress test that checks its own arithmetic, and stay a step short of the first machine check: a CPU that logs them is already wrong.

### What to expect

**Numbers depend entirely on the machine, the panel and what is running**, so treat the following as one worked example rather than a promise. On the ThinkPad P1 Gen 4i (RTX A2000, 3840x2400 panel), with the screen at 30% and a light desktop:

| | draw |
|---|---|
| discrete GPU bound and idle | ~26 W |
| discrete GPU off the bus | ~20 W |

- The card is worth about 6 W of that, which on that 74.5 Wh battery is roughly the difference between 2.3 and 3.0 hours.
- The tunables are worth a fraction of a watt between them.

They are also not where the remaining watts are. On that machine the panel and the browser dominate, and a connected 5G modem costs more than every kernel knob here put together. `powertop` will tell you which of those applies to yours; Nova deliberately does not guess.

Asleep, on the same machine, see the sleep facts in [the P1's notes](../../docs/hardware/thinkpad-p1-gen4i.md): S3 at 1.26 W with the awake time subtracted, about 59 hours for a full 74.5 Wh battery, and RTC only once hibernated, which is the whole argument for suspend-then-hibernate.

### Tests

```bash
src/power/test/roundtrip.sh
```

**No root and no sysfs.** It extracts the library half of the script, points the tunables at temporary files and drives each battery -> AC round trip. It checks that the firmware's value is saved and restored, and that a nonsense wattage is refused rather than written to a register that governs package power. A state file truncated on the way to battery, which leaves AC nothing to put back, is the class of bug it catches.

It also covers the things that are not tunables but go wrong as silently:

- **`doctor`'s boot figures**, against fixture efivars, including a half-recorded pair, a garbage value and a backwards one. `doctor` runs as root, so a run by hand stops at its root guard: anything with `awk` in it is driven against real input here instead.
- **Wi-Fi power save**, against a stub `iw` that records its arguments. There is no file to inspect afterwards (the flag lives in the driver), and an inverted on/off mapping would look exactly like a working one.
- **The boost guard**, because the failure it prevents is a build losing its headroom on a resume with nothing said about it, and because the guard is the only reason a frequency ceiling is tolerable in the first place.
- **A RAPL state file written before PL2 existed**, which has two fields where the restore now reads three.
- **The handoff to the governor**, because two writers on one register is the easiest of these mistakes to make.

Every `/run` path the library consults is redirected into the fixture directory first. On a machine running `nova-powerd`, the real `/run/nova-powerd.owns-cpu` would otherwise have the library stand down from the registers a check asserts on. A test that reads host state is not a test.

```bash
src/power/test/watts.sh [seconds]
```

**Not a test: the measuring stick the numbers above come from.** It needs a battery and refuses to run on AC. It reports two figures:

- `energy_now` differenced over the window, which is the honest one;
- the mean of `power_now`, which settles faster but is the firmware's estimate.

Hold everything else still between two runs; the panel backlight alone outweighs every tunable here.
