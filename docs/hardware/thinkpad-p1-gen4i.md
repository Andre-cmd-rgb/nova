# ThinkPad P1 Gen 4i

What Nova's power governor does on the P1 Gen 4i, the machine its tiers were
measured on, and why: `nova-power`, the policy (bash), and `nova-powerd`, the
load-adaptive governor (Rust), both in `src/power/`. Read this before changing
anything there: most of it was learned the expensive way, twice at the cost of
a login screen.

## At a glance

- **What this is:** the lab notebook of Nova's power work on the ThinkPad P1 Gen 4i (i7-11850H, RTX A2000, a 3840x2400 panel): how Nova wires it, 66 numbered facts, and what was measured.
- **The facts are cited by number** from code comments and commit messages ("fact 54"), so their numbers never change.
- **The discrete GPU off the bus** reclaims about 6.2 W on battery: 3.0 h on a 60.4 Wh charge, where it was about 2.3 h.
- **Sleep** cost 1.26 W in S3 (fact 26), so Nova suspends, then hibernates after 2 h on battery. On 2026-12-03 (BIOS 1.36) the firmware offered only s2idle, where fact 38 found S3: likely its Sleep State setting (Config → Power), which decides. What a night costs, `nova sleep report` says ([Power and battery](../power.md#how-a-night-went)).
- **A monitor on USB-C, Thunderbolt or HDMI is the NVIDIA card's** (`DP-5`, `DP-6`, `HDMI-A-2`). The card stays on the bus for it, on battery too, and goes after the unplug (fact 62). The desktop drives it when the monitor is there as the desktop starts; plugged in later, a notification asks for a new login (fact 63). Apps stay on the Intel GPU either way.
- **The idle desktop** fell from 10.7 W to 8.5 W once two USB devices could autosuspend and the package reached PC10 (fact 54).
- **USB autosuspend is off on this laptop since 2026-12-05**, by its hardware profile: Andre's keyboard and mouse receivers lagged each time they woke, so they now stay awake on battery too, at the cost of those 2 W at idle (fact 54).
- **Three hard lock-ups had one cause**: a PCI access to the discrete GPU's power domain after it was gone (facts 9 and 10).
- **Ruled out, so nobody re-tries them:** keeping the fingerprint reader powered through suspend (25), the 48 Hz mode (39), forcing VP9 or h264ify (31), `thermald`, and `supergfxctl` (6).

## Contents

- [How Nova wires it](#how-nova-wires-it): where each piece installs
- [The machine](#the-machine)
- [Hard-won facts](#hard-won-facts), by topic:
  - the compositor and the discrete GPU: 1-3, 6-10, 12, 15, 29, 37, 44-46, 48, 49, 53, 55, 60-63
  - power profiles and the battery's mode: 4, 5, 52
  - chargers: 59
  - the CPU's limits, the governor and the fans: 13, 16, 34-36, 50, 51, 56, 64
  - the boot: 19-21, 24, 57, 65, 66
  - sleep and wake: 22, 23, 25-28, 30, 38
  - the display, video and the browser: 31, 33, 39, 40, 43, 58
  - idle power and Wi-Fi: 17, 18, 32, 54
  - measuring, and rules for the code: 11, 14, 41, 42, 47
- [Working here](#working-here): conventions and traps
- [Measured](#measured): the results

## How Nova wires it

Everything ships in the `nova` package and is inert on any other computer.

| | |
|---|---|
| `/usr/lib/nova/bin/nova-power`, `/usr/lib/nova/nova-powerd` | the policy and the governor |
| `nova-power.service`, `nova-powerd.service` | enabled by the package, each with `ConditionFirmware=smbios-field(product_version $= "ThinkPad P1 Gen 4i")` |
| `nova-power-gpu.timer` | the GPU retry, started by `nova-power` when there is something to retry (fact 7), and DMI-guarded the same way |
| `nova-power.path` | the policy again for a charger plugged in or out while a run went, while `/run/nova-power.event` is there (fact 7); enabled by the package, DMI-guarded the same way |
| `nova-power-gpu.path` | the GPU half for a display that may have come or gone, while `/run/nova-power.dgpu-event` is there (fact 62); enabled by the package, DMI-guarded the same way |
| `nova-power-gpu-logout@.service` | the GPU half again once the desktop holding the card ends, started by `nova-power` for its PID (fact 62), DMI-guarded the same way |
| `99-nova-power.rules` | plug and unplug re-apply the policy, on the mains supply and on the USB-C ports' (fact 59); a USB device plugged in on battery alone may autosuspend (fact 54), and a display connected or disconnected on any card runs the policy again for the input in a monitor's or a dock's hub (`display-changed`) (both DMI-matched); a display plugged into or out of the discrete card, anything plugged into USB-C, a Thunderbolt device authorised, and what a display came on unplugged, run its GPU half where the policy has run (`/run/nova-power.source`, fact 62) |
| `98-nova-igpu.rules` | `/dev/dri/igpu`, the colon-free name for the integrated card (fact 1) |
| `72-nova-dgpu-no-seat.rules` | the discrete card's node is not the seat's, so the compositor cannot take it on hotplug (fact 53), but for a display `nova-power` found on it, until the card leaves the bus (fact 62) |
| `/usr/lib/systemd/system-sleep/nova-power` | the hibernate rescan (fact 29) |
| `data/hardware/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/` | its hardware profile ([how profiles work](README.md)): `match` (`sys_vendor` LENOVO, `product_version` "ThinkPad P1 Gen 4i"), `packages` (`fprintd`), and the three below |
| `/usr/share/uwsm/env.d/20-nova-thinkpad-p1-gen4i` | the profile's `uwsm-env`: the compositor pin and the hidden NVIDIA EGL vendor and Vulkan ICD (facts 1-3) |
| `wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf` (user) | `nova-hw-desktop-gpus`: the NVIDIA card and its EGL added to Hyprland's own environment, not the session's, when a display is on it as the desktop starts; `nova-desktop-gpus.path` asks for a new login when one comes later (fact 63) |
| the profile's `hyprland.lua` | VA-API and GLX on the iGPU, direct scanout, the panel at 2x (facts 31, 58); none on the NVIDIA card's monitor, by Nova's Hyprland (fact 63) |
| the profile's `etc/` | copied into `/etc` by `nova-hw-apply` from a pacman hook: `modprobe.d/nova-hw-thinkpad-fan.conf` (fan control), `modprobe.d/nova-hw-nvidia-fbdev.conf` (`nvidia-drm fbdev=0`), `modprobe.d/nova-hw-nvidia-sleep.conf` (the card's runtime sleep, fact 61, and its S0ix sleep in a suspend, fact 67), `modprobe.d/nova-hw-btusb.conf` (Bluetooth autosuspend off, on battery too with the setting below, fact 54), `modprobe.d/nova-hw-xe.conf` (`blacklist xe`, fact 49), `NetworkManager/conf.d/nova-hw-wifi-powersave.conf` (NetworkManager's hands off the Wi-Fi power-save flag), `nova/power.conf.d/50-nova-hw.conf` (a USB-C charger on the battery's policy, but a desk, fact 59; USB autosuspend off on battery, fact 54) and `limine-entry-tool.d/80-nova-hw.conf` (`rtc_cmos.use_acpi_alarm=1`); the `modprobe.d` and `limine-entry-tool.d` files take effect at the restart after the update that brings them, as every update of `nova` builds the boot entries again after `nova-hw-apply` |
| `/usr/lib/systemd/{logind,sleep}.conf.d/10-nova.conf` | suspend-then-hibernate on the lid, never hibernating on AC (facts 26, 30, 38), for every Nova machine |
| `nova-power-profile` | the power mode of each power source (fact 4): every unplug starts in saver, a mode chosen on battery lasts until the next plug-in; plugged in, performance unless another is chosen, which is kept; by the side `/run/nova-power.source` says, so a USB-C charger has the battery's mode (fact 59) |
| `nova power gpu` | the switch, `status` and `run` |

`/etc/nova/power.conf` is optional and holds the tunables below
(`PL1_ON_BAT`, the governor's tiers, `FAN_CONTROL`, ...), over the hardware
profile's in `/etc/nova/power.conf.d/`. The dGPU's address
is found at boot, when firmware has always enumerated it, and kept in
`/run/nova-power.nvidia-pci` for the rest of the boot (fact 15).

The numbered facts were learned while the governor was being built, first
with an installer of its own. Where Nova now does something differently, the
fact says how; the findings and the measurements stand.

## The machine

ThinkPad P1 Gen 4i, i7-11850H. The facts below were measured on Hyprland 0.56
and aquamarine 0.14, under uwsm.

| | |
|---|---|
| iGPU | `0000:00:02.0`, i915 — **drives eDP-1 and every connected output** |
| dGPU | `0000:01:00.0`, RTX A2000 Mobile, nvidia 610.57.04 |
| dGPU outputs | DP-1, DP-2, HDMI-A-1 — **none connected** while measuring |
| Idle cost of the dGPU | ~6.2 W at P8 while merely bound; battery is 74.5 Wh of 90 Wh design |

Because the panel is on the iGPU, the discrete card renders nothing on the
desktop and can be removed from the PCI bus outright. That is the whole idea.

## Hard-won facts

**1. `AQ_DRM_DEVICES` must not contain a colon.** It is a `:`-separated list,
so `/dev/dri/by-path/pci-0000:00:02.0-card` is torn into three nonexistent
paths; aquamarine matches none, logs *"Found no gpus to use"*, and throws
`CBackend::create() failed!`. The session dies and the greeter silently clears
the password field. Hence the `/dev/dri/igpu` udev symlink
(`98-nova-igpu.rules`), which is also stable across boots where
`cardN` numbering is not.

**2. Pinning the DRM device is not enough.** It decides which card *draws*, not
which driver the graphics libraries *load*. GLVND loads every EGL vendor it
finds (`10_nvidia.json` sorts before `50_mesa.json`), so `libEGL_nvidia` lands
inside Hyprland; the Vulkan loader loads every ICD, so any GTK4 app (GTK4
renders with Vulkan) opens `/dev/nvidia0`, `/dev/nvidiactl` and
`/dev/nvidia-modeset` just by starting. Measured: 9 NVIDIA libraries and three
device nodes on a bare `vkCreateInstance`; zero once filtered. Hence
`__EGL_VENDOR_LIBRARY_FILENAMES` and `VK_LOADER_DRIVERS_DISABLE=*nvidia*` in
`/usr/share/uwsm/env.d/20-nova-thinkpad-p1-gen4i`.

**3. uwsm sources that file with `/bin/sh`** (`/usr/lib/uwsm/prepare-env.sh`,
`. "${1}"`), for every session on every machine. A file that does not parse
costs the login. The governor's first installer generated it, and once left a
dangling `if` with its `fi` deleted. Nova's is a fixed file in the package: it
reads the model before doing anything else, runs no programs, and the unit
tests parse it and source it under `sh`. Keep it POSIX.

**4. Power profiles have one owner, and it is not the governor.** The desktop
once remembered a profile per power source and set it on every plug event,
and the governor set profiles too; the last writer won, and the profiles were
lost. Now `nova-power-profile` keeps performance plugged in, or the mode
chosen there (since 2026-12-03, in `~/.local/state/nova`), and saver on
battery, a mode chosen on battery lasting until the next plug-in (fact 52) in
`$XDG_RUNTIME_DIR/nova/power-profile`, and the shell's battery service puts
the right one back at login and on every plug and unplug (since fact 59, at
each change of the side `nova-power` applied, so a USB-C charger leaves the
battery's mode in force). **nova-power never sets a profile**, and leaves EPP and the
platform profile to power-profiles-daemon; nova-powerd only reads it (fact 51).

**5. Do not order the unit `After=power-profiles-daemon.service`.** PPD is
itself `After=multi-user.target`, so it closes a cycle and systemd breaks it by
*deleting PPD's start job* — PPD then does not start at boot. Nor may
`nova-power` call PPD before it is up: the bus would start it, behind this
very unit, and the call would hold the boot its whole timeout for nothing.
Not running yet, PPD has the side's mode written in the state it starts from,
its `[State]` `Profile=`. Before its first start there is no state, and that
one start is in Balanced.

**6. supergfxctl is left out on purpose.** Reboot per switch, `hotplug_type: None`
on non-ASUS hardware, and its `Integrated` leftovers
(`/usr/lib/systemd/system-sleep/force-igpu`, `supergfxd.service.d/delay-start.conf`)
run `supergfxctl -m Vfio/-m Integrated` on **every resume**. The switch is
`nova power gpu`, which is also the menu's Discrete GPU entry. That entry is
shown by the model (`nova-hw-detect`), not by counting GPUs: a count with
`lspci` would hide it exactly when the card is off, and wakes the card to ask.

**7. The policy is edge-triggered and can legitimately decline.** `gpu_off`
refuses while anything holds the card, rather than pulling it from under a
running program. A plug event is one edge that never repeats, so
`nova-power-gpu.timer` retries 2 min later, GPU only, never touching the
profile, and again after each retry that fails. So it does for a card
turned on that its driver has not registered (udev's queue not settled, a
failed `modprobe`), five runs at most: no display on it is recorded, the
desktop starts without it (fact 63), and a monitor there stays dark until
the retry finds it. It used to fire every 2 min all day, the card in place
or not, and later once 2 min after every run of the whole policy, for a
plug event merged into that run (twice on 2026-12-05 it found the side
never applied). That one is `nova-power.path`'s now, at once: the udev
rule puts down `/run/nova-power.event` before it starts the run,
`nova-power.service` takes the file before the run, and the path unit
starts the policy again when a run ends with the file there. A run that
failed before it took the file had the path unit start it some 200 times
in 2 s and then fail for the boot; the unit's take, ahead of anything that
can fail, is why. For a charger that renegotiates without end, a run that
starts within 2 s of the last one's end waits out the rest of the 2 s
first (`/run/nova-power.ran`, by `/proc/uptime`), the events of the wait
its own, so the policy runs every 2 s or so rather than back to back; any
other plug runs at once. Not by systemd's start limit: a start refused for
it stops the path unit too, and every charger after it would go unseen
(`tests/unit/cli/doctor-units.bats` holds every unit a path unit starts to
`StartLimitIntervalSec=0`).

**8. Use `nova power run`, not `prime-run`.** The session hides the NVIDIA
EGL vendor and Vulkan ICD; `prime-run` does not know to restore them. Steam
launch options: `nova power run %command%`.

**9. The card is more than one PCI function.** `0000:01:00.0` is the GPU;
`0000:01:00.1` is its HDA controller for HDMI/DP audio, bound to
`snd_hda_intel` and registered as ALSA `card0`. `echo 1 > .../remove` takes
**one function**. Removing only the GPU left the audio controller on a bus
that was losing power: its registers read back `0xffffffff` and the next
access killed the machine with *"Timeout: Not all CPUs entered broadcast
exception handler"* — `mce_timed_out()`, a broadcast machine check, not
anything a compositor can survive. On battery `extras` sets `snd_hda_intel
power_save=1`, so that driver suspends and resumes the controller on its own
schedule and the freeze arrived with nobody touching the machine. Remove
**every** function, highest first, so function 0 — and with it the card's
power — goes last.

**10. `nvidia-modprobe` is setuid root and will undo the unload.** Any process
that opens a `/dev/nvidia*` node gets the module back, and those nodes outlive
the unload. `btop` does it every couple of seconds through NVML. Loading the
driver while the card is off the bus reaches the same machine check: card
removed 11:09:05, `nvidia` loaded 11:09:18, panic 11:09:42. `gpu_off` now
writes `install <module> /bin/false` into
`/run/modprobe.d/nova-power-nvidia.conf` **before** unloading — the gap
between unload and block is enough on its own — and deletes the nodes once the
functions are gone. `gpu_on` keeps the block through the rescan, which makes
udev try the driver before the card can take it, and loads the modules itself
once the card is back. udevd sees the block only after a reload (fact 55).
`/run` is a tmpfs, so a block can never survive into a boot where the card is
back.

**11. `run` had no `die`.** It was called twice and never defined, and there is
no `set -e`, so `nova power run` on battery printed `die: command not
found` and then `exec`ed the program anyway with the NVIDIA EGL vendor and
Vulkan ICD restored — a third route to fact 10's panic. Defined now.

**12. Two units can run at once, and the loser must not clean up.** The udev
plug rule and the 2 min retry timer both fire `gpu_off`. At 11:35:09 the udev
run removed the card and installed the modprobe block; the timer, 81 ms
behind, found the functions already gone, called its failure path, and
*deleted the block the winner had just installed* — card off the bus, driver
free to load. Three guards now: `flock` on `/run/nova-power.lock` around
every state-changing subcommand (the `NOVA_POWER_LOCKED` export keeps the
nested `auto -> ac|battery` call from deadlocking on its own lock),
`remove_gpu_functions` treating a vanished function as success and testing the
postcondition instead of the write, and `unblock_if_gpu_present` so no failure
path can ever lift a block while the card is off the bus.

**13. The tunables are not where the watts are.** `extras` now also parks
runtime PM on PCI devices the drivers left pinned (recorded in
`/run/nova-power.runtime-pm` so AC restores exactly those, rather than
forcing the whole bus to `on`). Real but small. The measured budget on this
machine at 15.7 W, dGPU already off: the 3840x2400 panel and the browser
dominate, the connected 5G modem is next, and every kernel knob together is
worth about a watt. PCIe ASPM is deliberately **opt-in** — `ASPM_ON_BAT=powersave`
in `/etc/nova/power.conf` — because forcing L0s/L1 on every link can hang
an NVMe that is merely ASPM-tolerant, and this machine has had enough hangs.

**14. An unquoted heredoc runs the backticks in it.** The governor's first
installer appended config with `cat >>"$HYPR_CONF" <<LUA`, unquoted so its variables
would expand. A comment written as `` `nova power run` `` was therefore
command substitution: it ran mid-install, printed `error: run needs a program`,
and spliced its empty output into the user's Hyprland config. Nova ships those
files as files and generates nothing at install time, but the rule holds for
every script here: quote the delimiter (`<<'EOF'`) unless the body must expand,
and then put no backticks in it.

**15. Bringing the card back has to work when it is already off the bus.**
Once the policy has done its job there is nothing in sysfs for `detect_nvidia`
to find, so the governor's first installer concluded the machine had no discrete GPU
and refused, on every second run. Firmware always enumerates the card at boot,
so `nova-power` records its address then, in
`/run/nova-power.nvidia-pci`, and reads it back for the rest of the boot.
`NVIDIA_PCI` in `/etc/nova/power.conf` still wins when it is set, and is
recorded the same way, as nova-powerd goes by the file (fact 56).

**16. The OC mailbox is locked as shipped, and the firmware can open it.**
With the BIOS's defaults, writing −5 mV to the CPU-core plane through MSR
`0x150` command `0x11` and reading it back returns **+0.0 mV**. It does not
fault; it accepts the write and discards it. Plane 3 answers command `0x10`
with status `0x5`, so the mailbox is alive and responding, it just will not
take offsets. `MSR_PLATFORM_INFO` bits 28 and 29 are *set* (programmable ratio
limit and TDP), which is misleading — they do not imply the voltage mailbox is
open. AC loadline is a different command to the same mailbox behind the same
lock.

The lock is **Overclocking Lock**, in a hidden Advanced menu (BIOS N40ET53W
1.35, EC 1.19): F12 at power-on, Tab to the App Menu, Setup, then Left Ctrl +
Left Shift on the Main tab, Restart → Exit Discarding Changes, and Setup again
without rebooting. It is under Advanced → Intel Advanced Menu → Power &
Performance → CPU - Power Management Control → CPU Lock Configuration. Only
that one was changed; CFG Lock and the rest were left alone. Linux sees it in
`MSR_FLEX_RATIO` (`0x194`) bit 20: `0x110000` locked, `0x10000` open. Opened
(2026-10-23, i7-11850H, microcode `0x58`), the mailbox keeps what it is given:

| core + cache | result |
|---|---|
| −25 to −50 mV | passed, on battery and at capped power on AC |
| −70 mV (−70.3) | passed the long AC qualification: a stock control, 5 mV steps, verified arithmetic, single- and all-core stress-ng |
| −75 mV | short screens only |
| −80 mV | **rejected**: two bank-12 machine checks in the all-core phase, though every calculation came out right |

The machine checks are the warning: −80 mV logged them and kept running.
`nova-undervolt` therefore takes the offset off at the first one, and holds it
at the boot after one that ended without shutting down while it was on
(`nova power undervolt`). At −70 mV since 2026-10-24 the P1 has logged no
machine check; sleep and resume at that depth are not qualified yet. The
overclocking ratio stays closed: `0x194` bits 19:17 (OC bins) are 0, and
`CAPID0_B` bit 29 (OC enabled) is 0.
Every start that applies the offset taints the kernel (`msr: Write to
unrecognized MSR 0x150 by nova-undervolt ... tainting CPU_OUT_OF_SPEC`), so a
kernel bug is reported from a start with the undervolt off.

**Test it correctly or not at all.** The first probe wrote a *zero* offset,
read zero back, and concluded "unlocked" — which is worthless, because a
locked mailbox that silently discards writes returns the identical result. It
also masked off bits 63:32 of the response, which is where the status code
lives. Only a **non-zero** round trip distinguishes accepted from discarded.

With the lock on, the safe lever is the RAPL sustained limit instead. Firmware
leaves PL1 at 109 W and PL2 at 135 W **on battery** — the AC figures, against
a 45 W part. `PL1_ON_BAT` caps it, and also shortens the averaging window from
the
firmware's 56 s to 10 s: PL1 is an average, so without that a burst lasting
most of a minute escapes the cap entirely. Measured under 16 threads of load
with PL1 already at 30 W, draw was past 31 W and still climbing at t+20s.

**17. What is left is in use, not misconfigured.** `nova power doctor`
reads the PMC latency-tolerance table, which names whatever forbids the deep
package states. Here: xHCI at 499712 ns (about 500 µs) — the Bluetooth mouse
(`8087:0032`, `btusb`, USB `3-14`) — and HD audio at 363520 ns, but only while
something plays; `00:1f.3` is suspended otherwise. Neither is reclaimable
without giving up the device. Package C2 sits above half of cumulative
residency for that reason, not because something is set wrong. *(Wrong about
xHCI, see fact 54: the LTR was not what kept the package out of PC10. The
controller never sleeping was, and it can.)*

Ruled out, so nobody re-tries them: **PSR is already on** (PSR1 enabled, IDLE;
the panel reports `PSR = yes [0x01]` and no Panel Replay, so PSR2 is not
available — `enable_psr=-1` is already doing the right thing). **VRR does not
exist on this panel** (`vrr: false`, no `vrr_capable`). **The Tiger Lake GBE
LTR erratum does not apply** — there is no Ethernet controller. **Hardware
video decode already works** (iHD installed, `LIBVA_DRIVER_NAME=iHD`, Chrome
holding `renderD129`, ~40% of *one* core for 4K-panel YouTube where software
decode would be 300%+).

The one untried lever: EDID declares `Monitor ranges: 48-60 Hz V`, so a fixed
48 Hz mode is within spec even though only `3840x2400@60` is advertised. It is
a display-mode change, which is the single class of change that can cost a
login, so it belongs in Hyprland's config where it can be tested live and
reverted — **not** in the governor. *(Derived in fact 33; and see fact 31 — the
decode was fine, the composite pass was not.)*

**18. `doctor` shipped broken because "it errored out" was mistaken for
"it ran."** Its LTR column read `$(NF-1)`, which is `LTR_IGNORE`, not the snoop
time, so every row printed `PMC0:XHCI  LTR_IGNORE: ns`. It survived two commits
because the only invocation during development hit the root guard, and that was
treated as having exercised it. A guard firing tests the guard. Anything with
an `awk` program in it gets run against a fixture of real input —
`test/roundtrip.sh` is where that goes.

**19. The initramfs was carrying the NVIDIA driver, and the driver drags 109 MB
behind it.** mkinitcpio pulls in the firmware a module *declares*, and
`nvidia.ko` declares four GSP blobs under `nvidia/610.57.04/` — a 109 MB
directory. The usual NVIDIA setup writes `MODULES+=(nvidia nvidia_modeset
nvidia_uvm nvidia_drm)` into `/etc/mkinitcpio.conf.d/nvidia.conf`, which is
right on a machine whose displays hang off the NVIDIA. Here the panel is on the
iGPU and the policy removes the card entirely, so the driver was being loaded
early, at maximum cost, for a device that renders nothing. The boot loader reads
the whole UKI off vfat before the kernel starts, so it is paid every boot:
**9.1 s in Limine against 11.5 s of firmware POST**, with the ESP 76% full.
Nova's initramfs (`data/boot/mkinitcpio/10-nova.conf`) never loads NVIDIA early,
and nothing in Nova writes that file. If one ever appears, a backup of it must
not end in `.conf`: mkinitcpio sources every `*.conf` in that directory.

`kms` **stays**: it early-loads i915, so the firmware logo hands straight over
to the compositor. `nouveau` is already blacklisted by `nvidia-utils`, and
autodetect cannot see the card while it is off the bus, so nothing pulls its
firmware in either.

**20. 4 s of every boot was provisioning a TPM key nothing reads.**
`systemd-tpm2-setup-early` (2.10 s) and `systemd-tpm2-setup` (1.99 s) sit on the
critical chain — `sysinit.target` waits for them, and together they are 4.1 s of
a 6.0 s userspace. They provision the SRK for TPM-bound disk unlock. There is
**no LUKS volume on this machine** (`nvme0n1p2` is plain btrfs), no pcrlock
policy, and the SRK has been cached since install, so this was not first-boot
generation — it was 4.1 s per boot for a key with no consumer. Nova skips both
with a drop-in, `ConditionKernelCommandLine=nova.tpm2`
(`data/systemd/system/tpm2-setup.conf`), so adding `nova.tpm2` to the command
line brings them back for TPM-bound disk unlock (and, since fact 66, systemd's
PCR measurements with them). They are `static` units:
`disable` is a no-op, so a condition or a mask is the only thing that works.

**21. `systemd-analyze`'s boot split does not add up here — use the loader's own
numbers.** It reported `11.4s (firmware) + 14.7s (loader)`, but
`LoaderTimeExecUSec - LoaderTimeInitUSec` is 9.1 s. The kernel's printk clock
starts at ~6.7 s on this machine rather than 0, which skews everything
`systemd-analyze` derives from it. The two efivars are written by Limine itself
and reconcile exactly with a stopwatch: 11.5 + 9.1 + ~5.7 + 6.0 ≈ 32 s. `doctor`
prints the two trustworthy ones. They are ASCII decimal behind the four
attribute bytes every efivarfs file carries.

**22. The slow wake is not the kernel.** Low-level resume to `PM: suspend exit`
is **188 ms**. The ~5 s is three devices failing to resume, and the lock screen
waiting behind them:

| | |
|---|---|
| `mhi-pci-generic 0000:08:00.0` | `failed to resume device: -22`, then a full `device recovery` and power-on cycle; the wwan ports disconnect and re-register |
| `xhci_hcd 0000:00:0d.0` | `xHC error in resume, USBSTS 0x401, Reinit` — the Thunderbolt controller reinitialises, so usb1/usb2 report `root hub lost power or was reset` |
| Synaptics `06cb:00f9` | the fingerprint reader drops off the bus and takes ~500 ms to re-enumerate; `fprintd` then logs `Device reported an error during verify: device was disconnected` and the lock screen's PAM conversation fails with `code 9` and restarts |

The one that is actually *felt* is the fingerprint reader, because it gates the
unlock. The modem is background unless something is waiting on the network.

**23. The slow wake is the fingerprint reader, and mostly not the kernel's
fault.** Measured on resume 2 of boot `aea39391`:

| offset from `PM: suspend exit` | |
|---|---|
| +0.13 s | PAM attempt 1, `device was disconnected` |
| +0.42 s, +0.69 s | attempts 2 and 3, `code 9` |
| **+1.04 s** | attempt 4 catches a live device — **the system is done here** |
| +5.76 s, +7.07 s | `Failed to match fingerprint`, twice |
| +7.96 s | `Authenticated successfully` |

So there are two problems and only the first is ours. The retry storm is the
reader losing power in S3 and re-enumerating (~650 ms) while the lock screen
is already asking for it. Marking it wake-capable keeps the port powered, but
breaks fprintd (fact 25). The match failures are
the bigger half and no knob touches them: **only `right-index-finger` was
enrolled**, so a slightly-off placement fails. `bmAttributes` is `0xa0`, bit 5
set, so the device does advertise remote wakeup — that is what makes the
attempt worth making rather than obviously futile.

Also on every resume, neither gating the unlock: the 5G modem
(`mhi-pci-generic 0000:08:00.0`) fails with `-22` and does a full recovery
cycle, and the Thunderbolt xHCI (`0000:00:0d.0`) reinitialises with
`USBSTS 0x401`, so usb1/usb2 report `root hub lost power or was reset`.

**24. Theming the boot path is not the governor's job.** Limine and Plymouth used
to drift from the desktop theme, and fixing that was never power management.
Nova settles it by drawing no boot surfaces at all: Limine is
quiet with a 1 s timeout and there is no Plymouth. The split the user drew still
holds: sleep and boot *timing* belong here because they are time and power;
*colours* do not.

**25. Keeping the fingerprint reader powered through suspend is measured
harmful. Do not re-try it.** `bmAttributes` is `0xa0`, bit 5 set, so the reader
advertises remote wakeup, and enabling `power/wakeup` did cut the PAM retry
storm from 4 to **1**. It also broke the reader outright. Over a 63 min S3
suspend on 2026-08-28:

```
14:09:44.503  fprintd: Ignoring device due to initialization error:
                       unsupported firmware version
```

fprintd rejected the device, so fingerprint unlock did not work at all on
resume — the user fell back to a password 40 s later. The reader is fine again
once fprintd restarts (it is D-Bus activated), which is what makes this look
intermittent rather than caused. Trading a working unlock for 0.9 s is the
wrong trade at any price, so the knob and its udev rule are **removed**, not
defaulted off. `power/wakeup` resets to `disabled` on re-enumeration, so a live
test never survives a reboot and cannot strand the machine.

**26. The first real sleep measurement: S3 costs 1.26 W.** 63 min suspend,
52.22 Wh to 50.38 Wh, minus 3.6 min awake at ~11 W:

| | |
|---|---|
| asleep | 1.05 h |
| used asleep | 1.33 Wh |
| **S3 drain** | **1.26 W** |
| a full battery at that rate | 74.5 Wh / 1.26 W ≈ **59 h**, call it 2.5 days |

That is worse than the 0.8–1 W this was guessed at, and it makes the case for
`suspend-then-hibernate` **stronger**, not weaker: a closed lid flattens the
battery over a long weekend. Caveat, so the number is not over-trusted: the
fingerprint `power/wakeup` experiment was live for this measurement, so 1.26 W
is an upper bound.

**27. Wake to a *lit screen* is not the same as wake to a working session.**
The kernel is done fast — `PM: suspend exit` at +0.21 s — and the journal then
goes quiet for two seconds. Panel power-on and the compositor's first frame are
not logged anywhere, so the 3–4 s before anything appears cannot be attributed
from the journal and was not, in fact, measured by the +1.04 s figure in fact
23. That figure is time-to-PAM-prompt, which is a different thing from
time-to-visible.

The modem's `mhi_wwan_ctrl mhi0_MBIM: Failed to queue buffer` is loud — 114
lines — but takes 90 ms, so it is noise, not latency.

**28. The lock screen blanked after 5 s, by design, until 2026-12-03.**
`src/shell/plugins/lock/Service.qml` had `blankTimer` at `interval: 5000`,
which runs `nova-brightness-display off` (and the same for the keyboard
backlight). It re-armed once across a resume, so it read as ~10 s after
opening the lid, and it was a constant in that file, not a setting. Five
seconds turned out too short to read the screen by, plugged in above all:
now it is five minutes after the last key plugged in and one on battery, for
every lock, set in Settings → Lock Screen or with `nova idle screen-off`
(`Commons/IdleTimes.js`). A dark lock screen is still only ever a puzzle
when unlocking is *already* broken, so fix the unlock first.

**29. Hibernate resume leaves the discrete card powered and invisible, and
nothing reports it.** A hibernate is a full power cycle: firmware enumerates
`01:00.0` again on the way back up, but the image being restored was taken with
the card off the bus, so the restored kernel has no record of it, never touches
it, and it sits in D0 drawing the ~6 W the policy exists to save. `gpu_off` sees
no device and reports "already off the bus" — exactly the reassuring message it
prints when everything is fine. `post-hibernate` rescans first so the policy has
something to remove. The modprobe block lives in `/run`, which is tmpfs and
therefore *inside* the hibernation image, so it is still in force at that point
and the rescan cannot pull the driver in — which is what makes this safe against
fact 10 rather than another route into it.

It fires only on the hibernate half. `SYSTEMD_SLEEP_ACTION` is the only thing
that distinguishes them: with `suspend-then-hibernate` the machine may have
woken from either half, `$2` says `suspend-then-hibernate` either way, and
`hibernate.target` is never separately activated, so no unit ordering can tell.
NVIDIA's own `/usr/lib/systemd/system-sleep/nvidia` keys on the same variable.
`suspend-after-failed-hibernate` is deliberately *not* matched: it means the
hibernate did not happen, so there was no power cycle. On an ordinary S3 resume
a rescan would bring the card back only to take it away again, on every resume,
adding a second or two to a resume already complained about.

**30. `HibernateOnACPower` defaults to yes, which is wrong here.** Left alone,
systemd would hibernate a machine sitting on a charger — paying a full POST to
resume in order to save power that is not being drawn from anything. Set to
`no`, so plugged in stays an ordinary suspend.

**31. The video lever was compositing, not decoding.** Fact 17 recorded that
hardware decode already works and left it there, which was half the picture: the
decode was free and the *presentation* was not. With `render:direct_scanout` at
Hyprland's default of `0`, a fullscreen video is composited into a fresh
3840x2400 buffer and blitted every frame — the largest single thing the iGPU
does during playback, for a surface that could have gone straight to the display
controller. `hyprctl monitors` names it: `directScanoutBlockedBy: user settings`.

It has to be `1`. `2` is "auto", which engages only for surfaces whose content
type is `game`; a video is tagged `video` and would never qualify. Hyprland
drops back to compositing on its own the moment anything must be drawn over the
fullscreen surface — a notification, the bar, a screencopy client — so there is
no correctness cost to leaving it on. It is set in Nova's Hyprland module for
this model, its hardware profile's `hyprland.lua`. *(Right that it
has to be on, wrong that this was enough: at the panel's scale of 1.6 it never
engaged, fact 58.)*

Decode itself was re-verified rather than trusted, because there is no `vainfo`
on this machine: a ctypes probe on `libva.so.2` + `libva-drm.so.2`
(`vaGetDisplayDRM` on `renderD128`, then `vaQueryConfigProfiles`) reports iHD
26.2.4 with `VLD` on H264, VP9 profiles 0-3, the HEVC family and **`AV1Profile0`**,
and `iHD_drv_video.so` is mapped in Chrome's GPU process. So AV1 from YouTube is
hardware-decoded here and h264ify-style codec forcing would cost power, not save
it. Write the probe, do not assume — this is the same rule as the EGL/Vulkan
probes.

**32. The usual argument against Wi-Fi power save is about a different chip.**
Some distributions turn it off for every machine (`wifi.powersave = 2`), for
two reasons: 20-300 ms latency spikes on an idle link, and Intel
**BE200/BE211** firmware that drops the link when the radio naps. The radio
here is an **AX210** (`8086:2725`, Typhoon Peak) — not one of those parts — and
the latency is only felt by interactive traffic, which a page load and a video
stream are not. So the policy sets it on for battery and off on AC.

The trap is that NetworkManager writes the flag at **every connection
activation**, so a roam, a reconnect or a resume silently reverts it and
`nova power status` would be the only place it showed.
`/etc/NetworkManager/conf.d/nova-hw-wifi-powersave.conf` sets
`wifi.powersave = 1` ("ignore") to stop that. conf.d is read in plain
alphabetical order and the last file wins, so another file that sets the flag
and sorts after it would undo it; Nova ships no other.

`WIFI_POWERSAVE_ON_BAT` is the one tunable here that defaults to **on**. Its
failure mode is latency, not a hang, which is what separates it from `ASPM_ON_BAT`.

**33. The 48 Hz mode has to stretch blanking, not slow the clock.** Fact 17
called this the one untried lever and it is now derived, though still untried.
The EDID says `Display supports continuous frequencies`, `48-60 Hz V`,
`148-148 kHz H`, max dotclock 600 MHz; the DTD is 3840x2400 at 592.56 MHz,
htotal 4000, vtotal 2469. Because the horizontal rate is **pinned** at
148.14 kHz, the only in-spec 48 Hz mode keeps the pixel clock and extends
vertical blanking to 148140 / 48 = 3086 lines — the vertical back porch going
from 60 to 677. Slowing the pixel clock instead, which is the obvious way to do
it, drops the horizontal rate to 118 kHz and outside what the panel declares.
That gives:

```
modeline 592.56 3840 3888 3920 4000 2400 2403 2409 3086 +hsync -vsync
```

It is worth ~20% of every per-frame cost while anything animates, and 24 fps
video lands in a 2:2 cadence. It also makes scrolling visibly less smooth, and
it is still a display-mode change, so it was tried as a key binding that writes
nothing: live-only is what makes a mode change safe to try, because if the
panel refuses it, a reload or a logout is already the fix. Fact 39 measured it,
and Nova does not ship the binding.

**34. PL1 was half the CPU story, and the ceiling was none of it.** Fact 16
capped the sustained limit and stopped there. Two things were left:

*PL2.* Firmware sets the burst limit to 135 W against a 45 W part, over a
2.44 ms window. The *energy* in one such burst is trivial — 135 W for 2.44 ms is
0.33 J — so it never showed up in a watt-hour measurement, and it is exactly
where the fan noise and the hot palm rest come from. `PL2_ON_BAT` caps it. A
value below PL1 is refused rather than written, and PL1 is still applied when
PL2 is refused: dropping the knob that matters under load because the other one
was mistyped is the wrong failure.

*The frequency ceiling.* Under HWP with EPP already at `power`, `intel_pstate`
still walks to the top of the range to scroll a page — `max_perf_pct` was 100.
It is a percent of the top turbo clock, 4.8 GHz, and the base clock is 2.5, so
anything below 52 removes turbo outright. With turbo off, the clock the hardware
guarantees caps it as well, and that drops with PL1: 2.1 GHz at 12 W. `CPU_MAX_PCT_ON_BAT` is a ceiling, not a target;
nothing gets slower until something asks for more than the ceiling.

*And therefore `boost`.* A ceiling is only tolerable with an escape hatch,
because the thing that genuinely wants 4.8 GHz is a compile. `boost [minutes]`
lifts both CPU caps and schedules its own expiry with `systemd-run` **before**
lifting anything, so a scheduling failure leaves the machine capped rather than
uncapped forever. The marker is `/run/nova-power.boost` and *both* CPU
tunables check it before their battery branch — without that, the resume hook,
a replug or the retry timer would re-apply the caps in the middle of a build
and print nothing. That guard is the interesting part and is what the round-trip
test covers; the dispatch around it is not testable from the library half.

EPP and the platform profile are still left to power-profiles-daemon (fact 4),
and `thermald` is installed but not running — it drives the same RAPL
constraints, so leaving it stopped is what makes `status -v` mean what it says.

**35. The CPU wanted a daemon, and this is why.** RAPL gives you the exact
opposite of what a laptop wants. PL1/PL2 is "high briefly, low sustained": a
burst gets 135 W and a long job gets throttled. What is wanted is "low briefly,
high sustained" — a browser must never reach 4.8 GHz to scroll, a compile must
have everything. No register does that, because it is a policy about *time*,
and a policy about time needs something awake to watch the clock. Hence
`nova-powerd`, in `daemon/`, Rust, std only.

Four tiers on battery (PL1/PL2 in watts and the frequency ceiling: light
12/18/45% with turbo off, mid 18/28/70%, full 28/42/100%, turbo 40/60/100%), a
dwell above 65% busy before climbing that grows with each rung (8, 16 and 24 s)
and 25 s below 30% before falling. The dwell is the whole design: it is longer
than any interaction, so a spike cannot buy a tier, and a build's gaps between
files cannot lose one. The band between the two thresholds is dead on purpose —
a load hovering on the line would otherwise oscillate. `iowait` is not counted
as busy: a build waiting on the NVMe is not asking for frequency.

What it owns is exactly PL1, PL2, `max_perf_pct`, `no_turbo`, the iGPU clocks
and the fans. EPP and the platform profile are still power-profiles-daemon's
(fact 4). The bash half stands down on all of them while
`/run/nova-powerd.owns-cpu` exists, so there is one writer at a time — that
marker is the whole coordination protocol.

**Fans, and the lines of defence.** `FAN_CONTROL` defaults on but is
gated on `thinkpad_acpi` having been loaded with `fan_control=1`, which
`/etc/modprobe.d/nova-hw-thinkpad-fan.conf` sets and which is read only when
the module loads; until then it is a no-op with one line of explanation rather
than a knob nobody finds. The curves are Nova's, plugged in and on battery
(fact 51). Then: anything at `GOVERNOR_TEMP_CRITICAL` for three polls gets full
speed before the curve is consulted at all, so no arrangement of curve entries
can hold a low level on a hot package; with no package temperature the fans go
back to the EC; systemd's `ExecStopPost` runs `nova power daemon-stopped` for
the kill -9 case; and the EC's own watchdog, refreshed every ~10 s, takes the
fans back about thirty seconds after this process stops existing, needing
nobody. The level was re-asserted on every watchdog refresh, because the EC
takes the fans back across a resume; since 2026-12-03 it is written on a change,
after a resume and after a refresh that reached the EC too late, which is when
the EC can have them, and once a minute besides, should the firmware take them
some other way (fact 56).

**36. The first firmware capture recorded the cap.** `nova-powerd` reads
PL1 at startup to know what to restore on AC. Run for the first time on battery
with the bash half's `PL1_ON_BAT=30` already applied, it recorded **30 W** as
"what the firmware wanted" — after which plugging in would "restore" to 30 W,
and there is no route back short of a reboot. Its first log line, read
against `/etc/nova/power.conf`, is what shows it.

The fix is that the bash half already saves the true values, in
`/run/nova-power.rapl` and `/run/nova-power.cpupct`, for exactly this
purpose — so those are consulted first and the live registers only when neither
exists. The capture is then persisted to `/run/nova-powerd.firmware` so a
daemon *restart* does not repeat the mistake against its own tiers. Three files,
one question: what did this machine look like before anything here ran.

**37. A manual GPU switch-on used to last two minutes.** `gpu-auto` runs every
2 min and did `if on_ac; then gpu_on; else gpu_off; fi`, so turning the card on
by hand on battery was undone by the retry timer — `switch` even said so, which
made it documented rather than fixed. There is now
`/run/nova-power.gpu-manual`, and the detection needs no flag: **the policy
only ever calls `gpu_on` while on AC**, so a `gpu_on` that happens on battery
can only be somebody asking for it. An explicit `gpu-off` cancels it, plugging
in cancels it, and /run means a reboot forgets it.

**38. Sleep is correct, and hibernate has now actually run.** Fact 26 left this
open and the journal closes it: suspended 18:18:38, held S3 for exactly the
configured 2 h, `Performing sleep operation 'hibernate'` at 20:18:42, resumed
21:11:14. `suspend-then-hibernate` works end to end, `HandleLidSwitch` is live
over D-Bus, `mem_sleep` is `deep`, and `resume=`/`resume_offset` match
`/sys/power/`. zram sits at priority 100 above the swapfile, which is right for
ordinary swap and irrelevant to hibernation because `/sys/power/resume` names
the file explicitly.

One thing found and **not** changed, because it is a judgement call:
`nvidia-utils` ships a `10-nvidia-no-freeze-session.conf` drop-in for
`systemd-{suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.service`,
setting `SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=false`. systemd warns about this on
every single sleep, and names suspend-then-hibernate as the case it is most
likely to break. On this machine the argument for the drop-in is thin —
`HibernateOnACPower=no` means hibernation only ever happens on battery, and on
battery the card is off the bus with the driver unloaded, so it is disabling a
systemd safety for a driver that is not there. Overriding it back to true is one
drop-in of our own. It was left alone because plain suspend *on AC* can happen
with the driver loaded, which is the case the NVIDIA file is actually for.

**39. 48 Hz is measured and it is not worth it. Do not re-try it.** Fact 33
derived the mode; this measured it. Paired, alternating samples on battery:

| | 60 Hz | 48 Hz |
|---|---|---|
| round 1 | 20.46 W | 19.83 W |
| round 2 | 19.36 W | 19.67 W |
| mean | **19.91 W** | **19.75 W** |

0.16 W apart, against 1.1 W of spread *within* a single mode. That is not a
result. It is also the expected one in hindsight: a compositor only redraws on
damage, so on a static desktop the refresh rate costs almost nothing, and the
20% saving is 20% of the frames that are actually drawn — which is nearly none
while reading. It may still be worth something during continuous animation, but
that has not been measured; the command below sets it live for anyone who wants
to try.

**`hyprctl keyword` does nothing under the Lua parser.** It answers *"keyword
can't work with non-legacy parsers. Use eval."* and changes nothing, which is
indistinguishable from a panel refusing a mode. The bindings shipped broken for
exactly this reason and were only caught because the measurement showed
`refreshRate: 60.00000` after the command reported success. Use:

```
hyprctl eval 'hl.monitor({ output = "eDP-1", mode = "3840x2400@48", position = "0x0", scale = 2 })'
```

Asking for plain `3840x2400@48` and asking for the full modeline both land on
**47.958 Hz**, so the driver derives the same timing either way and the short
form is the one worth keeping.

**40. The backlight is not the problem, which is worth knowing before chasing
it.** Measured on battery, everything else held: **5% → 16.68 W, 15% (the usual
setting here) → 18.58 W, 100% → 20.90 W.** The entire range is 4.2 W and the
usual setting is already near the bottom of it. A 4K panel's backlight is the
first thing everyone blames; on this machine there is about a watt left in it.

**41. Two measurement traps, both self-inflicted, both silent.**

`pkill -f "/opt/google/chrome/chrome"` **matches the shell running it**, because
that string is in its own command line. `pkill -STOP` with that pattern
therefore SIGSTOPs the measuring script along with the target, which looks
exactly like a hang, and the tool times out with the browser still frozen. Take
the PIDs first (`PIDS=$(pgrep -f ...)`) and then `kill -STOP $PIDS`, which
cannot match by name. Do not SIGSTOP a live browser to measure it at all —
doing so here cost a Chrome session and produced a nonsense result (21.45 W
frozen against 20.70 W running) because the window was polluted by the
measuring itself.

`read -t N </dev/null` returns **immediately** — /dev/null is instant EOF, not
an idle fd. A sampling loop built on it runs every iteration inside one second
and prints a column of identical numbers that reads like a stable measurement.
Use `sleep`, and distrust any sample where every row is identical.

**42. What the machine actually costs, and what 12 W means here.** Measured
with the dGPU off the bus, backlight at 90/600:

| | |
|---|---|
| quiet desktop, little running | **15.3 W** |
| Chrome open and idle | **16.4 W** |
| Chrome busy, ~29 renderers, plus a coding agent in a terminal | **19-21 W** |

The figures this machine was known by before agree: ~12 W coding, ~19 W
browser. **12 W is the coding number and it is already met; 12 W while browsing
is not reachable on this hardware.** Chrome's GPU process alone measured 24.4%
of a core presenting a windowed video, with Hyprland a further 9.4% — that is
watts, and no kernel knob touches it. The levers that remain are all in the
browser: fewer tabs, Memory Saver discarding the idle ones, and Energy Saver
throttling what is left. Everything this repository manages below the browser
is already spent.

**43. The Chrome policy works, and `chrome://policy` is the only honest
check.** Verified on this machine: `BatterySaverModeAvailability: 2` and
`HighEfficiencyModeEnabled: true` both report **OK / Platform / Machine /
Mandatory**. So 2 really is "enabled whenever on battery" and the value is
accepted — that was documented behaviour being trusted until this, not
something measured. Nova does not pin them: a mandatory policy takes both
switches away from the user, and both are two clicks in
`chrome://settings/performance`.

Two things that look like failures and are not. First, `Local State` keeps
showing `"battery_saver_mode":{"state":0}` *after* the policy is live: a
mandatory policy lives in the managed pref store and overrides the user pref
without rewriting it, so reading Local State can never tell you whether a policy
is in force. Only `chrome://policy` can. Second, platform policy files are read
at **startup** — Chrome had been running 26 minutes since before the file was
written and had simply never seen it.

**A policy file must contain nothing but policy names.** Chrome validates every
key against its policy list and gives an `Error` row to anything it does not
recognise. The first version of this file carried a `"_comment"` key explaining
itself, which earned a permanent red row in the user's `chrome://policy` next
to two OK ones. There is no comment syntax in JSON and no comment key in
Chrome's schema; the explanation belongs in the filename and in whatever writes
it. Nova's own policy file, the theme colour, holds one key for this reason.

**44. The GPU policy was half-blind, and it is why "turn it off" mostly did
not.** `gpu_users` scanned `/dev/nvidia*` and nothing else. But with
`nvidia-drm modeset=1`, which PRIME offload needs, the card *also* registers a
DRM device. An open fd
on that node pins `nvidia_drm` exactly as hard as an fd on `/dev/nvidia0`, and
the policy could not see it. So it reported nothing holding the card, tried the
unload anyway, and failed with a message that named nobody.

The fortnight in the journal, which is what turned this from a hunch into a
count:

| | |
|---|---|
| `nvidia_drm would not unload` | **96** |
| `dGPU in use by ... (btop)` | 85 |
| `dGPU in use by ... (nvidia-powerd / nvidia-smi)` | ~120 |
| `dGPU removed from the PCI bus` | **15** |

Proved without needing the card back on the bus, by pointing `gpu_drm_nodes` at
the *iGPU* — which is on the bus — and running the real `fuser`: it names
Hyprland, Xwayland, `xdg-desktop-portal`, quickshell and two Chrome processes.
Under the old code all seven were invisible. The nodes are read off the device
(`$SYS_PCI/$NVIDIA_PCI/drm/`) rather than assumed to be `card0`, because DRM
numbering is probe order and does not survive a reboot.

`modeset=1` was **not** removed, and should not be. It is what makes DRM PRIME
buffer sharing work, which is what `nova power run` needs on Wayland. The
blind spot was the bug; the option is not.

**45. Two of the three failure modes were reachable without any of that.**

*The boot race.* `nova-power.service` runs about a second into boot, loses
to whatever still has the card open that early, and then hands the question to
a timer that comes back in **two minutes** — with the card powered for the
whole gap, every boot. The holders that early are transient by nature, so
`unload_nvidia_modules` now retries six times a second apart before declining.
On the 2026-09-04 boot the timer's first retry succeeded at 11:35:47, 118 s
after the failure at 11:33:49, and 30 s after the login that released it.

*`nvidia-powerd` counted as a holder.* `stop_nvidia_services` skipped the stop
whenever `is-active` said inactive — but the unit is `Restart=on-failure` with
`RestartSec=10`, so a unit caught between a crash and its restart reports
inactive while its process is alive and still holding the card. It has appeared
**twice in one holder list**, which is what that looks like from outside. The
stop is now unconditional; it is a no-op when there is nothing to stop.

*What is left is btop, and it is genuinely the user's call.* 85 declines in a
fortnight. It reads NVML every couple of seconds through `dlopen`, which opens
`/dev/nvidia*`, so unplugging with btop open leaves the card powered until it
is closed — the policy declining correctly rather than pulling the card from
under a running program. `shown_gpus = "intel"` in `~/.config/btop/btop.conf`
stops it touching NVML at all, at the cost of GPU stats on AC. Not changed
here; fact 42's rule holds — the browser and the user's own programs are not
the governor's to decide.

**46. The awk in `module_refs` is covered, and so is the removal path.** Field
3 of `/proc/modules` is the reference count and field 4 the *modules* holding
those references; a count above zero against `-` means the holders are open
file descriptors, which is the case worth naming. `test/roundtrip.sh` drives it
against a fixture of real `/proc/modules` output, and drives the retry with
`modprobe` and `sleep` shadowed — including the partial-unload state, where one
module survives and `gpu_off` must not conclude it is finished. 84 checks.
`SYS_PCI`, `DEV_DRI` and `PROC_MODULES` are overridable globals now, for the
same reason every `/run` path already was.

A trap in the test, not the tool: `grep -v` exits **1** when it filters out
every line, which is exactly what removing the last
module looks like. The shim's `&& mv` therefore never ran and the fixture kept
the module, which reads as the unloader failing.

**47. A per-user step run under `sudo` configures root, and still reports
success.** The governor's first installer wrote four session files — the compositor's
GPU pin, a Hyprland block, a menu entry and a remembered battery profile —
under `$HOME`, which under `sudo` is `/root`. Nothing reads `/root/.config`, so
the session half of the install did nothing at all while printing a tick for
every step:

```
  ✓ /root/.config/uwsm/env-hyprland (pins the compositor to /dev/dri/igpu)
```

Nova has no such step: the session files are system files in the package (the
uwsm `env.d` file and the Hyprland hardware module), and the one piece of
per-user state, the remembered power profile, is written by the session itself.
The rule stands for anything here that writes into a home while running as
root: recover the account from `SUDO_USER`, and chown back what is created
there, since a root-owned file in the user's home breaks the next run as the
user.

**48. Fact 44's fix inverted itself: the DRM card node is held by logind
forever, so the policy declined every single time.** Adding the DRM nodes to
`gpu_users` was right about the blind spot and wrong about which half of it
matters. The *card* node is the KMS node, and on any logind system it is open
for the life of the session by processes that are not using the GPU at all:
`systemd-logind` opens every DRM device on the seat so it can revoke and
restore them across VT switches, PID 1 inherits it, and aquamarine opens each
card once to ask whether it supports KMS **before** it applies
`AQ_DRM_DEVICES`, then drops the rejected ones without closing them —

```
libseat: Device /dev/dri/card0 supports kms
drm: Explicit device list /dev/dri/igpu
drm: Found 1 GPUs
```

— so pinning the compositor to the iGPU cannot prevent it; the open happens
before the filter. `fuser` on the card node therefore returns `1 (systemd) 814
(systemd-logind) 1393 (Hyprland)` on a completely idle card, forever. Every run
from 11:33 to 16:49 on 2026-09-04 declined with that exact list — the timer
failing every two minutes for five hours, card powered throughout.

The method error in fact 44 was proving it against the **iGPU**: the seven
holders that turned up there hold the *integrated* nodes because they render on
it, which says nothing about the discrete card. Pointed at the real dGPU node,
the answer is infrastructure, not users.

And those fds block nothing, which the arithmetic settles: **four** fds were
open on `card0` — Hyprland twice, PID 1, logind — while `nvidia_drm` sat at
`refs: 1`. Opening the card node contributes no module reference at all. The
card node *explains* a failed unload; it never *predicts* one.

So the two questions are split. `gpu_consumers` — `/dev/nvidia*` plus the DRM
**render** node — is the only thing that may veto a switch-off, and it is what
`status`, `switch` and `gpu_off` now ask. `gpu_users` keeps the wide list and
is used in exactly one place: naming holders after `unload_nvidia_modules` has
actually failed. The unload is the authority on whether the card can go; it
fails safely with `EBUSY`, and gating it on a test that is permanently true
only meant never asking.

**49. The reference nothing holds is `nvidia_drm` holding one on itself, and
`fbdev=1` is why.** Fixing fact 48 got the policy as far as *attempting* the
unload, and it still failed on a completely idle card:

```
nvidia_drm would not unload (refs: 1, held by -)
held by 1 (systemd) 814 (systemd-logind) 1393 (Hyprland)
```

`held by -` means the references are open file descriptors rather than another
module — but there were four fds on `card0` against a refcount of 1, so they
were not it. The refcount is a *self*-reference. With `nvidia-drm fbdev=1`, the
driver registers a DRM fbdev client at load, and `drm_client_init()` does
`try_module_get(funcs->owner)` where the owner is nvidia_drm. The card is
pinned from the instant the driver loads, and no process is ever named because
none is involved.

The boot log is the clean proof, because it brackets the compositor:

```
11:33:48 kernel: [drm] [nvidia-drm] [GPU ID 0x00000100] Loading driver
11:33:49 nova-power[830]: nvidia_drm would not unload
11:35:13 Hyprland starts
```

The unload failed 95 seconds before Hyprland existed. Every "in use by
Hyprland" line the policy ever printed was a misattribution twice over — the
wrong holders, for a reference none of them held.

`fbdev` is the framebuffer console on the discrete card, and this laptop wires
no displays to it: the kernel says so in the same breath, `nvidia 0000:01:00.0:
[drm] Cannot find any crtc or sizes`. It defaults on in 610.57.04 (the driver
default since 560) and EnvyControl's generated `nvidia.conf` sets only
`modeset=1`, so nothing here ever turned it off. `modeset` stays — fact 44 is
right that PRIME needs it; the two are unrelated options.

Nova's hardware profile installs `/etc/modprobe.d/nova-hw-nvidia-fbdev.conf`
with `options nvidia-drm fbdev=0`, in a file of its own because modprobe merges
options across files and `nvidia.conf` may belong to something else.
`unload_nvidia_modules` also names the condition when it sees it, since
`refs: 1, held by -` on an idle card is otherwise unactionable. **A change to it
needs a reboot** — the parameter is read when the driver loads, and the driver
is exactly what cannot be unloaded.

The profile's `/etc/modprobe.d/nova-hw-xe.conf` keeps the `xe` driver from
loading. `xe` names the Tiger Lake GPU among its cards, so the kernel loads
it beside `i915`, which is the one that binds: on 2026-11-21 (kernel 7.2.11)
`lsmod` had `xe` at 4.6 MB, used by 0, with no device under
`/sys/bus/pci/drivers/xe`, and five helper modules only it uses, 4.8 MiB of
kernel memory together. It is this model's file because on a newer Intel GPU
`xe` is the driver. The initramfs carries `modprobe.d` and leaves out the
modules it blacklists: the file takes effect at the restart after the update
that brings it, as every update of `nova` builds each kernel's image again
once `nova-hw-apply` has put it in `/etc` (the initramfs' pacman hook, for
the package's own initramfs hook). What it frees shows as `VmallocUsed` in
`nova-doctor-memory` then; not yet measured on the machine.

**50. On AC the firmware drops PL1 to 30 W behind the governor's back, in the
second copy.** The package's limits live twice: in the MSR, which
`intel-rapl:0` exposes and nova-powerd has always set, and in a memory-mapped
copy, `intel-rapl-mmio:0`. The lower of the two is the one in force. Both boot
at 109 W. Measured on 2026-11-03, plugged in, 16 threads of load:

| t | package | clock | MMIO PL1 |
|---|---|---|---|
| 2 s | 83 W, 95 °C | 4.0 GHz | 109 W |
| 30 s | 57 W, 94 °C | 3.5 GHz | 109 W |
| 54 s | 47 W, 96 °C | 3.3 GHz | 109 W |
| 60 s | 28 W, 79 °C | 2.7 GHz | **30 W** |

Until the drop, heat is the only limit: the package sits at its TCC point (a
TCC offset of 4, so 96 °C) with the EC's fans at about 3,940 rpm. The drop
came at about the PL1 window (56 s), and the copy stayed at 30 W for minutes
after the load had gone. A test suite and a smoke run were enough to set it
off. `status -v` said 109 W throughout, as it read the MSR copy alone.

So on AC nova-powerd now holds the MMIO copy at its own AC PL1, the
firmware's boot figure of 109 W, checked every poll and written only when
lowered; the package still guards itself at its TCC temperature. On battery
the MSR tiers sit below it and it is left alone. `status -v` and Settings show
the lower copy, and say when it is the firmware's.

**51. The EC's fan curve stops short, plugged in, and the fans are now Nova's.**
With the package held at 95 °C under a minute of full load on AC, the EC's
curve topped out at **3,989 rpm** (and at **3,620 rpm** after a repaste, with
the package just as hot): it does not take the fans to full speed while the
package sits at its TCC limit, where more air is the only thing left that buys
clock. Idle on AC, at 47 °C and 1% busy, it spins them at about **2,500 rpm**.
The platform profile was already `performance`, which is the EC's most
generous mode. So nova-powerd now drives the fans on AC as on battery, with a
curve of its own for each: still to 55 °C plugged in and full speed from
88 °C, still to 70 °C on battery (src/power/README.md has both).

The temperature it reads is the hottest of the package and the EC's own
sensors (`thinkpad` hwmon). `temp2` there is the **discrete GPU**: it reads the
card while it is awake (35 °C, as `nvidia-smi` said at the same moment), and
fails with `ENXIO` while it sleeps, **without waking it** — runtime status
stayed `suspended` across the reads. That is the one safe way to watch the
card: `nvidia-smi` and NVML wake it, which costs about 11 W while it stays up.
A sleeping card makes no heat, so a failed read is nothing to cool. The EC is
asked for each read, so they are made every 3 s.

Not yet measured: the rpm of each level and of full speed, and what full
speed buys over the EC's ~3,600-4,000 rpm in sustained clock. The kernel's
own documentation warns that full speed (`disengaged`) is unregulated, as fast
as the fan goes, so the curve reaches it only under load that lasts.

The three modes are the ladder's range (docs/power.md): saver stays on
`light`, balanced climbs it all, performance starts at `mid` and climbs four
times as fast. Every unplug starts in saver (fact 52). Plugged in, performance
is everything, and since 2026-12-03 balanced and saver chosen there keep to
the ladder as on battery. The governor reads the mode from the platform profile
power-profiles-daemon writes, so the menu and Settings set it with nothing in
between; fact 4 still holds, as it reads and never writes.

The 5G modem is already as off as it goes unless mobile data is set up: the
bar's mobile data widget parks a modem with no SIM, or stops one that cannot be
turned on, and soft-blocks its radio, and its PCI function runtime-suspends — 63 minutes of a
64-minute boot. `lspci -vv` wakes it to read its config space, which is worth
knowing before reading `runtime_status` after it.

**52. A battery mode outlived the job it was picked for, and every unplug
read performance first.** On 2026-11-10 the battery drew about **30 W**
through a fullscreen YouTube video (UPower's 30 s rate, 17:30-17:54), and
17-20 W before it. The governor's log said why: `mid` from the first second
of the boot and never `light`, and a 4 s climb to `full` the day before,
which only performance does. The battery's mode had been set to performance
around 14:40 on 11-09, and the remembered mode put it back at every unplug
and boot for a day and a half, until it was changed by hand. Now every unplug,
and every start on battery, begins in saver, and a mode chosen on battery
lasts until the next plug-in or restart.

The same video, windowed, with only the profile changed (on AC, so the
governor's AC limits held throughout; package power from RAPL, 25 s each):
performance (EPP `performance`, EPB 0) **9.6 W**, balanced
(`balance_performance`, EPB 6) **8.3 W**, power-saver (`power`, EPB 15,
platform profile `low-power`) **6.4 W**, settling to 5.7 W. The panel, the
memory and the rest come on top of that, and the tier's ceiling and PL1 on
battery cut it further.

The second half was the governor's. Plugged in the profile is performance,
and power-profiles-daemon saves it, so at every unplug, and at a boot on
battery, the first reading is performance until the shell puts the battery's
mode back a second or two later. The governor entered at performance's floor,
`mid`, and then clamped it into the new mode's range: saver's is `light` alone,
so it fell at once (2 s on 11-08), but balanced's includes `mid`, which stayed
until 25 s in a row under `busy_fall`. A change of mode now starts the ladder
at the new mode's floor, as an unplug does.

**53. After a plug-in in a session that started on battery, every later
unplug left the card powered: the compositor took it on hotplug.** On
2026-11-10 the session started on battery at 17:21, so the card was off the
bus at login and aquamarine found only the iGPU. Plugged in at 18:50,
nova-power rescanned it back. Unplugged at 20:10, every attempt since, every
two minutes, has ended the same way:

```
nvidia_drm would not unload (refs: 1, held by -)
held by 1 (systemd) 689 (systemd-logind) 1031 (Hyprland)
leaving the dGPU powered
```

This time the holders are real. aquamarine's udev handler
(`CSession::dispatchUdevEvents`, 0.15.1 and 0.16.0 alike) answers an `add` for
a DRM card it does not know with `CBackend::onNewGpu`. That goes straight to
`CDRMBackend::fromGpu` → `openIfKMS` → libseat → logind `TakeDevice`, and
registers the card as a secondary GPU for the rest of the session. The path
applies neither `AQ_DRM_DEVICES` nor the `ID_SEAT` check that the login-time
enumeration does. With `fbdev=0` (fact 49) nothing else references
`nvidia_drm`, so `refs: 1` is this open: logind opened the node once, and the
four fds (Hyprland twice, logind, PID 1's fd store) are copies of that one open
file. A module reference is per open file, not per fd, which is what fact 48's
count of fds against the refcount missed.

That is why it "worked before". Every mid-session removal in the journal
(11-04 15:20 and 18:28, for instance) follows a login with the card already on
the bus. There the login-time enumeration rejects it and lets it go. Every
streak of declines (327 on 10-28, 165 on 11-09) follows a `dGPU back on the
bus` inside a running session.

`72-nova-dgpu-no-seat.rules` takes the `seat` and `master-of-seat` tags off the
card node. Without the current `seat` tag logind does not track the device,
and `TakeDevice` fails with `ENODEV` (`session_device_verify` →
`manager_process_seat_device`, systemd 262). aquamarine then logs
`libseat: Couldn't open device`, `onNewGpu` gives up, and the login-time
enumeration skips the card the same way. The render node and `uaccess` are
untouched, and PRIME offload uses those. The cost is that the compositor can
never drive an output wired to the dGPU (`card0-DP-5`, `DP-6`, `HDMI-A-2`), which
the `AQ_DRM_DEVICES` pin had already decided at every login. The hotplug was
the only way that ever happened. `udevadm test` with the rule in `/run`:
`card0` `CURRENT_TAGS=:uaccess:`, `card1` unchanged. It applies to a card node
created after it is installed; a card already held stays held until logout.
Since fact 62 the tags stay for a display `nova-power` found on the card, and
fact 63 is how the desktop then takes it.

A card held this way still sits in runtime D3 while nothing renders on it (82
min suspended against 4.5 active). So the cost is smaller than it looks,
except when something reads its config space: `lspci` resumes it, and the
first reading after this unplug, 18.6 W, was taken with it awake.

**54. Package C10 had never been reached, and the blocker was two USB devices
pinned awake, not the LTR table.** On 2026-11-10 the desktop sat idle on an
empty workspace, on battery, in power-saver, backlight 180/600.
`package_cstate_show` had PC10 at 0 since boot. Over 60 s: PC0 16%, PC2
31%, PC8 50%, PC9 0.6%; the battery at 10.7-10.9 W (mean `power_now`), psys
6.1-6.4 W, package 0.8-0.9 W. Fact 17 put it down to the LTRs, and
`ltr_ignore` disproves that. Ignoring XHCI (500 µs), SOUTHPORT_B (646 µs) or
both left PC10 at 0.

What blocked it was the xHCI controller never suspending: `00:14.0` active,
and `pch_ip_power_gating_status` showed `XHCI State: On`. Two devices on it sat
at `power/control = on`, each with interrupt endpoints polled every 1 ms:
`3-14` (8087:0032, the AX210's Bluetooth, pinned by this profile's
`btusb enable_autosuspend=n`) and `3-1` (046d:c539, the G603's Lightspeed
receiver, the kernel's default for a HID device).

| idle, 50 s each | xHCI | PC10 | psys | battery |
|---|---|---|---|---|
| both pinned | active | 0% | 6.1-6.4 W | 10.7-10.9 W |
| receiver allowed to sleep | active | 0% | 6.1 W | 10.7 W |
| receiver and Bluetooth | suspended | 69% | 2.7 W | 8.5 W |

Either one alone does nothing: the controller sleeps only once every device
on it does. On battery nova-power now lets each USB device the kernel left at
`on` autosuspend (`usb_pm_battery`), records it, and puts it back on AC. HID
and Bluetooth get a 10 s delay instead of 2 s, because their cost is lag on
the first movement after a pause. Audio is never touched. A device plugged in
on battery is handled when it binds (`99-nova-power.rules`).
`USB_AUTOSUSPEND_ON_BAT=no` turns it off. The btusb option stays, so on AC a
Bluetooth mouse still never lags.

**This laptop's profile turns it off since 2026-12-05**
(`USB_AUTOSUSPEND_ON_BAT=no` in `50-nova-hw.conf`). It was Andre's decision:
his keyboard's 2.4 GHz dongle (19f5:2620, an Air75) and his mouse's receiver
(046d:c539) lagging as they woke from autosuspend was the most annoying thing
on the laptop. It applied at his desk too, where his USB-C monitor charges
the laptop and was then the battery's policy (fact 59). With the setting off,
nothing USB is changed on battery: no device's `power/control` or delay, no
`usbhid` ignoreled, and a device plugged in on battery is left as the kernel
set it. What the policy had let sleep before the setting came (the state file
of a boot that began with the old one) is woken at the next run, once, as on
AC (review 172). The Bluetooth controller stays awake on both sides, by the
btusb option. The cost is the table above: with any device awake the xHCI
controller and the package stay out of PC10, about 2 W more at idle on
battery. `USB_AUTOSUSPEND_ON_BAT=yes` in `/etc/nova/power.conf` lets them
sleep again. The USB controllers' own runtime PM, as PCI devices, is still
set on battery (`runtime_pm_battery`); a controller sleeps only once every
device on it does, so it never makes a device wait.

With PC10 working, the backlight is most of what is left, and psys does not
see it:

| idle, PC10 ~70% | psys | battery |
|---|---|---|
| backlight 180/600 | 2.3 W | 7.7 W |
| 60/600 | 2.2 W | 7.0 W |
| 0/600 | 2.1 W | 5.2 W |

About 3 W at zero backlight is the 3840x2400 panel and the rest of what psys
does not cover. That is the floor; PSR1 is already on (fact 17).

**55. udevd never saw the modprobe block, and a hand's choice lasted two
minutes.** udevd loads modules through a libkmod context made at its start,
which watches only the config folders that existed then; `/run/modprobe.d` is
made later, by `gpu_off`, so `install nvidia /bin/false` stopped `modprobe`
and nvidia-modprobe but never udev. On 2026-11-10 the plug-in's rescan loaded
`nvidia` twice with the block in force ("NVRM: No NVIDIA devices probed",
22:41:07), and a udev worker still loading the softdeps at boot could put the
driver back after `gpu_off`'s unload. The block, and its removal, now end with
`udevadm control --reload`, which makes udevd build that context again.

It did not. On 2026-12-03 the plug-in at 17:08:46 loaded `nvidia` twice during
the rescan, at .33 and .54, with the block in force, before the card's BARs
were even assigned. udevd (systemd 262) rebuilds a builtin's state at a reload
only when that builtin says it must, and the kmod builtin asks libkmod's
`kmod_validate_resources()`, which compares the stamps of the folders the
context read at its start. A folder that was not there then has no stamp, so
nothing written into it ever counts as a change. Now a drop-in for
`systemd-udevd.service` makes `/run/modprobe.d` before udevd starts
(`src/power/systemd/udevd-modprobe.conf`); the block's file changes the
folder's stamp, and the reload after it builds the context with the block.
`src/power/test/roundtrip.sh` holds the drop-in's folder to the block's.

So the journal has a new error line at a plug-in, and it is the block at work:
each load udev tries while the block is in force runs `/bin/false`, and udevd
passes on libkmod's own error for it, `Error running install command
'/bin/false' for module nvidia: retcode 1` (kmod 34's `command_do`, at `err`;
systemd's "Failed to insert module" after it stays at debug, as the kmod
builtin is not verbose). One for each load during the rescan, where "NVRM: No
NVIDIA devices probed" stood before: twice on 2026-12-03. It is harmless; the
driver is loaded by name once the card is back and the block is lifted.

The same review found that a card turned off by hand on AC came back within
two minutes (the retry timer) or at the next resume, and one turned on by
hand in Always Off went off at the first resume on AC, though power.md promised
both would last until the next plug-in. `ac` runs on every resume and on any
Mains uevent, and cleared the hand's marker each time. `/run/nova-power.source`
now records the source last applied, so only a real plug-in clears the markers,
and `/run/nova-power.gpu-manual-off` keeps an off by hand. The retry timer also
applies the whole policy when the recorded source is not the present one: a
plug event landing as an `auto` run finishes is merged into it by systemd and
was never applied. Smaller ones: `nvidia-powerd` allows five starts a boot, so
from the sixth plug-in Dynamic Boost was refused (`reset-failed` first now);
`usb-added` died on every root hub's bind; a device bound as the charger went
in could be left at `auto`; and the end of a boost on battery kept its turbo
tier in Balanced and Performance while the load sat between `busy_fall` and
`busy_climb`.

**56. The governor was most of the EC's interrupts.** The EC's GPE
(`/sys/firmware/acpi/interrupts/gpe6E`) counted about 10 a second at idle,
and the kernel's `irq/9-acpi` thread had 268 s of CPU in 22 h. Every read
that asks the EC costs interrupts, measured on 2026-11-14 over 50 reads each:
`AC/online` 2, each `thinkpad` hwmon `tempN_input` 2, `fan1_input` 9 (the
audit's figure), a `stat` of a file in `/run` none. A temperature that fails
costs the same: `temp8` answers `ENXIO` always, `temp2` (the discrete GPU's)
for as long as the card sleeps. nova-powerd read the charger every second
(2 a second) and all eight temperatures every 3 s (5.3): about 7 of the 10.

Now the charger is read when the udev rule touches `/run/nova-powerd.mains`
at a plug or unplug, after a resume, and every 30 s besides, so a plug still
takes effect at the next poll. (Since 2026-12-05 the daemon follows the side
`nova-power` applied, a file in `/run`, and reads the charger this way only
before `nova-power`'s first run at boot; fact 59.) The EC's temperatures are read every 15 s
while nothing is warm (the fans still, and the package and the last EC
reading more than 5 °C under where the curve starts) and every 3 s
otherwise, and one with no name that answers `ENXIO` at the start (`temp8`)
is not read at all; `temp2` has a name and stays. The package's own
temperature, which costs the EC nothing, is still read every second. Idle
and cool, that is about one a second from the governor where it was seven.

On 2026-12-03 the GPE counted 19 a second over 7 h, and its kernel thread had
160 s of CPU. Plugged in the package sits at 50 °C or more, 5 °C from where
the plugged-in curve starts, so "warm" was most of the day: seven sensors
every 3 s, 4.7 a second, and a fan level written every 11 s for nothing.
Measured that day, at 50 reads each: `acpitz` 6, the DPTF zones `SEN1`-`SEN6`
2 each and `TCPU` 6, `/proc/acpi/ibm/fan` 11, `BAT0/power_now` under 1 (the
driver caches it), `x86_pkg_temp` none. A system monitor left open reads most
of those every update; btop had been, since the boot.

A first answer (read every 3 s only while the sensors lead, in the curve's
range and within 8 °C of the package or over it, else every 10 or 30 s) was
to save nine reads in ten, and saved one in seven: the EC's own CPU sensor,
`temp1`, follows the package a few seconds behind, 53-95 °C over the trace
below with a median of the package's own figure and over it 41% of the time,
so it led 87% of the time. Now it is not read at all, as the package's own
sensor says the same for nothing. The GPU's, `temp2`, is read only while the
card is awake, which its runtime state in sysfs says without waking it (the
card `nova-power` recorded, fact 15, as it does at every boot, and not the
first display controller the screen did not start on: on battery the card is
off the bus, and an eGPU's or a dock's would be taken for it. With no record
that first one is the card, looked for again once it is gone; with no card
known, `temp2` is read with the board's); and
while it is awake every sensor is read every 3 s, as a job on the card heats
its sensor faster than the board's ever move. Otherwise the five board
sensors are read every 10 s while they lead or move 2 °C between reads, and
every 30 s while steady under the package. The board sensors follow the
package's heat averaged over some 40 s, 5 °C under (to within about 3 °C),
and move at most 14 °C in 30 s.

Measured on 2026-12-04: a read-only trace, 39 minutes plugged in with other
agents' builds running and the card off the bus (the package and the card's
state every second, the EC every 3 s, the daemon's busy figure), replayed
through each rule. Every 3 s while warm, as before: 1,200 reads an hour, 4.7
interrupts a second. The first answer: 1,026 and 4.0. Now: 313 and 0.9; 326
an hour in the quiet stretches between builds (under 15% busy, the board
still warm and over the package), 261 through builds. No true rest came in
the trace; with the board cool and steady it is one read in 30 s, 120 an hour.
A fan level is written when it changes, after a resume or a watchdog refresh
that reached the EC too late, and once a minute besides.

**57. Where a cold boot's seconds go, and the image that grows with the card
on.** The firmware's own record (`/sys/firmware/acpi/fpdt/boot/`, readable
without root) adds the hand-over to fact 21's two efivars. The boot of
2026-11-13 16:41: POST to Limine 0.70 to 9.10 s, Limine to the UKI 9.15 to
12.46 s (its 1 s `timeout` included), the stub and the kernel's EFI stub to
`ExitBootServices` 12.46 to 16.19 s. `systemd-analyze`'s "loader" 6.5 s is
those last two together. After the kernel: graphical.target 6.30, uwsm's
1 s poll of it noticed at 6.94, Hyprland's first line 7.44, its
`hyprland.start` handlers at about 10.2 and its event loop (the lock file,
the watchdog's event) at 11.36, the lock secure at 12.45. In seven boots
Hyprland took 2.2 to 3.9 s from its first line to its loop, the start
handlers ran 1.1 to 1.2 s before the loop every time, and the shell's
first line to its log line took 1.3 to 1.5 s against 0.1 s for a shell
restarted later: at boot the shell waits for Hyprland, it is not slow.

The initramfs is small only while the card is off the bus. With it on,
`autodetect` resolves its modalias to `nouveau` through `modprobe -R`,
which ignores `nvidia-utils`' `blacklist nouveau` (only `-b` honours it),
and `kms` then brings in nouveau's firmware for every generation: the same
config built 141.5 MB (118.5 MiB early CPIO, 107 MB of it
`firmware/nvidia/`) where it builds 29.6 MB with nouveau left out
(2026-11-14, `mkinitcpio --nopost -g` into `/tmp`, card on). Fact 19's
"nothing pulls its firmware in" held only for an image built with the card
off; a kernel update run while it was on gave Limine about 110 MB more to
read at every boot, until the next image built with it off.

Nova's `nova-blacklist` hook (`data/boot/mkinitcpio/install/`) now runs right
after `autodetect` and takes the blacklisted modules out of what it found.
With the card on, the same build is 29.6 MB, and its list of files differs
from the 141.5 MB one by `nouveau.ko`, `mxm-wmi.ko` (which only nouveau
needs) and `firmware/nvidia/`, nothing else. The initramfs never loaded
nouveau anyway: `modconf` carries the same blacklist into the image. An
install gets the small image at the update that brings the hook: the hook is
a file the initramfs' pacman hook watches, and that hook builds every
kernel's image again for it (as it does in every update of `nova`).

**58. Direct scanout never engaged, and the reason was in Hyprland.** On
2026-11-25, a YouTube video in Chrome drew about 10 W over an 8 W idle. Fact
31's setting was on, and `hyprctl monitors -j` gave the fullscreen video
`solitaryBlockedBy: OPAQUE`: Hyprland did not take Chrome's window for
opaque, so it composited every frame. Measured on battery in saver (`light`),
backlight 20%, a throwaway Chrome profile with Nova's flags, Big Buck Bunny
at 1280x720, 60 fps, AV1, muted, with a coding agent running (11.3 W with no
Chrome), 30-40 s each:

| | battery | Hyprland render engine | Chrome render / video | iGPU in RC6, average clock |
|---|---|---|---|---|
| windowed, playing | 13.7 W | 9.6% | 7% / 6% | 72%, 82 MHz |
| fullscreen, playing | 16.3 W | 59% | 21% / 4% | 16%, 690 MHz |
| paused | 12.1 W | 0.4% | 0 / 0 | 98%, 14 MHz |
| fullscreen, 3840x2160 forced | 18.0 W | 61% | 24% / 31% | |

Decode is not the problem: Chrome reports `VaapiVideoDecoder` with
`kIsPlatformVideoDecoder` true (CDP's `Media` domain), and the video engine
does it (`drm-engine-video` in its DRM fdinfo). Fullscreen adds Hyprland
drawing a 3840x2400 frame 60 times a second, the largest GPU load, and
Chrome's own composite of its frame, which triples. Sound adds about 0.7 W
(PipeWire with the speaker tuning, `pw-play` of silence).

Why not opaque: `CWindowPresentation::opaque()` held the window's opaque
region, which is in the surface's own coordinates (2400x1500 here), against
the buffer's size in pixels (3840x2400). At any scale above 1 a window counts
as opaque only if its pixel format has no alpha, and Chrome and mpv draw in
ARGB8888 with all of the window marked opaque (a viewport that enlarges a
smaller buffer passed). mpv fullscreen was refused the same way. `opaque-region-surface-size.patch` (packaging/hyprland) holds
the region against the surface's size; `tools/scanout-check` shows the
refusal on a stock build and checks it is gone on a patched one. In a nested
Hyprland, Chrome fullscreen at the default text size was then solitary and
taken for direct scanout. What that saves on this panel is not measured yet:
the earlier figure, for mpv at scale 1, the only way past the check then, was
0.3 W (src/power/README.md, "What a page costs"), with mpv's own scaling
keeping the GPU busy.

A second thing stands between Chrome and the display. At a GTK
`text-scaling-factor` other than 1 (Nova's `nova display text-size`; 1.0909
here, for 13 px), Chrome on Wayland zooms its whole window by that factor:
its device scale is 1.75 instead of the display's 1.6 (`devicePixelRatio`).
In fullscreen it then draws 3842x2401 pixels, shown at 2401x1500 through a
viewport (`WAYLAND_DEBUG=1`), not the panel's 3840x2400, and Hyprland
scans out only a buffer of the display's own size. So at that text size
Chrome's fullscreen video is still composited, patch or no patch. YouTube
also asks for 3840x2160 in fullscreen (`getStatsForNerds()`'s optimal
format), as it would on Windows. A monitor on the NVIDIA card's ports gets no
direct scanout at all (fact 63).

**59. A USB-C charger can be told from the slim-tip adapter, though not by
its watts.** On 2026-11-26 Andre asked for USB-C charging (a 140 W brick, a
145 W power bank holding 90 Wh) to count as battery, the discrete GPU off and
the battery's limits, and for the 170 W slim-tip adapter to give full power.
The ACPI `AC` supply (type `Mains`) is online for both. A USB-C charger also
shows on its port's UCSI supply, `ucsi-source-psy-USBC000:001` or `:002`,
type `USB`, `usb_type` PD, online 1; on the slim-tip adapter both ports read
online 0. What the charger offers is not there: `current_max` and
`voltage_max` read 0, and the ports' `usb_power_delivery` objects carry no
source capabilities, so the rule goes by the connector. A port's `online` is
the connector status UCSI last reported, with no EC read (fact 56).

Nova's: `USB_C_CHARGER=battery` from the hardware profile
(`/etc/nova/power.conf.d/50-nova-hw.conf`), applied by both halves;
`99-nova-power.rules` matches the ports' supplies as well as the mains one;
the power mode follows the side `nova-power` applied, in
`/run/nova-power.source`, while the battery's figures stay UPower's
(src/power/README.md, "Chargers on USB-C"). Not measured yet: which supply
comes online first on a USB-C plug-in. `nova-power` waits up to 2 s for a
port before it puts the card on the bus, and its journal line "its port
showed it after" will tell.

On 2026-12-05 Andre found the laptop on the battery's policy with both the
slim-tip adapter and his USB-C monitor (a Lenovo L27h-4A) plugged in. Read
live then: `AC` online 1; `ucsi-source-psy-USBC000:001` type `USB`, online 1,
`usb_type` `C [PD] PD_PPS`, and `:002` online 0;
`/sys/class/typec/port0`'s `power_role` `[sink]` (it takes power in) and
`data_role` `[host]`; `port0-partner` with no alternate modes listed (UCSI
here does not list the monitor's DisplayPort mode), `usb_power_delivery`
carrying no source capabilities, and a link `3-4` to the monitor's USB 2.1
hub, which carries the keyboard's and the mouse's receivers. The monitor
itself is `DP-5`, on the discrete card. So the monitor alone and the monitor
beside the slim-tip adapter read the same, as before; what does tell apart is
a desk from a brick or a power bank, which has no USB device behind its port.

Now a monitor or a dock that charges the laptop over USB-C is the desk, and
the plugged-in policy whatever else is in (decided on 2026-12-05):
`usb_c_desk` in `nova-power` looks for a port that takes power in whose
partner has a USB device linked under it, as the kernel links one. These are the kernel's own records, with no EC read.
A brick or a power bank keeps the battery's policy, and so does a monitor
without a USB hub, which this cannot see. Its hub may bind after its port's
supply comes online, so the policy run coming from the battery's waits up to
the same 2 s for it ("a USB device showed behind its port after" in the
journal says when it did), and the hub's bind runs the policy again
(`usb-added`, for a device on a USB-C connector's own port, while the
battery's policy holds with a charger on USB-C). Still not measured: which
comes first at a plug-in, the hub or the port's supply.

The same evening the two halves disagreed. At 17:46 Andre added
`/etc/nova/power.conf.d/90-usb-c-ac.conf` (`USB_C_CHARGER=ac`) and ran
`nova-power auto`: `/run/nova-power.source` said ac and `nova power status`
"AC (performance)", but `nova power status -v` had the governor at
`battery/turbo`, PL1 30 W and PL2 60 W, and Settings said "Plugged in: 30 W
sustained, 60 W in bursts", where plugged in in Performance is 109 W and
135 W. `nova-powerd`, running since 12:46, worked out the side again for
itself, from the `USB_C_CHARGER` it had read at its start. Now `nova-power`
alone decides the side, and `nova-powerd` follows the one it applied, in
`/run/nova-power.source`, as the shell's power modes already did; it falls
back on the mains supply only before `nova-power`'s first run at boot.
`nova-powerd` also reads its settings again at its next look after a change
to `/etc/nova/power.conf` or a drop-in (a stamp of the files, polled), five
seconds at most once all is still (fact 64), wakes at the rename that puts
the side `nova-power` applied in place, and `nova power status` says the
side applied rather than the one it would apply now. Settings' readout takes the side from the governor's own state
while it runs, so its words and the limits beside them are for one side.

Review 172 (12-05) found the hub alone too wide. A travel hub that passes a
45-65 W brick through has a USB hub behind the port as a monitor has, and
had the plugged-in policy (the discrete GPU on the bus, 109/135 W limits) on
a supply that is not enough for it, the case `USB_C_CHARGER=battery` is for.
A desk is now one rule, the one for USB autosuspend at a desk too: a hub
behind the port that charges, found by that port's own supply (UCSI names
it after its connector, counted from 1: `port0` is
`ucsi-source-psy-USBC000:001`, `port1` `:002`; before, a hub on a port that
said `[sink]` with its supply off counted for a brick on the other), which
says it has its own power and is not part of the laptop (`bmAttributes` bit
6, here `e0`; `removable`), while a display other than the panel is
connected. The display is the status the kernel keeps for each DRM
connector, which probes nothing and wakes no card. A Thunderbolt 3 dock's
USB devices sit behind its own controller, tunnelled, so nothing is linked
under the port and it counts as a brick; so does a monitor without a hub.
The limit: this laptop's USB-C ports carry the discrete card's outputs, and
the battery's policy has that card off the bus, its connectors with it. A
desk plugged in on the battery's policy is a desk only once the card is
back on the bus for its display (`auto` looks at the side again after each
run). Nothing did that then; since both landed on 12-05, a plug into USB-C
brings the card back to look for a display (`nova-power look`, fact 62),
and `auto`'s next look at the side finds the desk.

The same review found the 2 s wait for a hub on every run with a brick in,
each resume's included, and the policy run again for any USB device's bind
on a USB-C port, a stick's too (P4). Each run now puts down the ports that
take power in (`/run/nova-power.usb-c`), and the wait for a desk is at a
port's own plug-in alone, from either side: one plugged in beside the
slim-tip adapter is waited for too, where it had the battery's policy until
its hub's bind. A bind runs the policy again only for a hub on a port that
takes power in.

And at the desk, a hub away a moment while its port still charged (the
monitor's USB enumerated again after a resume, a KVM switch, a monitor's USB
off in standby) gave the battery's policy at once: the discrete card, which
drives the monitor (`DP-5`), taken off the bus, 30/60 W limits, and the
hub's return cleared a choice of the card made by hand, as a plug-in does.
A desk found on a port is now put down as one (`port0 desk`) for as long as
that port charges, and on the plugged-in policy its hub and its display get
the same 2 s to come back; their return after longer is no plug-in.

Every boot at the desk still waited the whole 2 s (2026-12-06, read from
the journal): `nova-power.service` ran 2.83 s, from 5.21 s to 8.03 s, and
uwsm waited from 6.24 s to 8.24 s for `graphical.target`, which waits for it.
nvidia-drm had registered the card at 5.19 s, but with `fbdev=N` nothing
probes its connectors before a desktop does, so `DP-5` read `unknown` for
the whole wait and no desk was found. The battery's policy came first
("starts in power-saver" at 7.71 s); its own look at the card, which asks
each connector, found `DP-5`; and the next round of `auto` found the desk
at once and applied the plugged-in policy. Now the wait asks the card's
connectors once itself, as root, as soon as the driver has registered the
card (`gpu_displays`), and a desk is there at its first look. It waits for
no driver: a card not registered yet is asked when it is, within the 2 s,
and its run's own look waits for udev as before. The wait is kept for a
brick at boot, and for a desk's hub or display that is late: the desktop
starts once the policy has run (`uwsm` waits for `graphical.target`), and
takes the discrete card only if a display was found on it by then (fact
63), so a decision made sooner could leave the monitor dark until the next
login.

Left as it is: the governor follows a plug event only once `nova-power`
has applied it. A plug event that lands as an `auto` run ends, merged into
it by systemd, left it on the old side until `gpu-auto`'s look two minutes
on, where before 12-05 it read the mains supply at its next poll; since
12-07 the run after it comes at once (`nova-power.path`, fact 7). Reading the supplies again in the governor
would be a second copy of the rule, and the two copies are what disagreed
that evening.

**60. On this panel the desktop in motion is bound by memory, not by the
GPU's shaders.** Measured on 2026-11-30 in a nested Hyprland at the panel's
3840x2400 and 1.6 on this iGPU (GL timer queries for every frame and every
draw; the nested session in a headless labwc, as `tools/straight-check`
runs one). The machine has one DDR4-3200 stick (slot 1 is faulty), so the
iGPU shares about 25.6 GB/s with the CPU, and a frame of the screen is
37 MB. A frame of a window animation over Nova's
see-through blurred terminals took 12.2 ms of GPU time on average, a
quarter of them over 16.7 ms, about 1.8 ms a megapixel redrawn. Each
blurred terminal cost 0.3 to 0.95 ns a pixel against 0.065 for an opaque
window: the clear, the background, the blur and the terminal were each
drawn over the same pixels, and the frame copied into the display's buffer
(2.3 ms alone). Shaders made no difference: three blur passes or two,
colour management on or off, square corners, all within the noise; the
blur itself off halved the time. And the shell's background and bar shade
drew a new frame whenever any animation of the shell started (Qt asks
every window then), and each made Hyprland blur the whole screen again: a
frame of 28 to 67 ms at the start of a menu, a panel, a workspace switch.

Nova's: the shell's two layers draw only when what they show changes
(`src/shell/Ui/DrawOnChange.qml`), and Hyprland 0.57.2-1.9 draws a
terminal's blur without a stencil, over nothing it hides, and straight into
the display's buffer (`packaging/hyprland`, three patches): 6.8 ms a frame
on average, 6% over 16.7 ms, 1.0 ms a megapixel, the same picture.
Still over: a closing window's live blur, 20 ms a frame when it was the
only one, which Nova keeps for the look (`fadeout-blur-like-window.patch`).
Not readable here without root: the memory controller's counters
(`perf_event_paranoid` 2), so the bytes are counted from the draws. The
same session drawn on the NVIDIA card instead (the nested compositors both
on it, so without the copy to the iGPU a real session would need for the
panel): 3.0 ms a frame on average, the card at P0, 1207 MHz and about
12 W while it drew, against 6.2 W idle at P8.

**61. Plugged in, the card never slept: driver 620 leaves its runtime sleep
off.** On 2026-12-03, on AC since the fresh install of the day before
(driver 620.73.04, kernel 7.3.6), the card at `0000:01:00.0` read
`runtime_status` active, with 0 ms suspended against 4.5 h active, while its
sound function beside it was suspended; nothing held it, and the health check
put the cost at about 6 W of heat and fan. The driver's own word,
`/proc/driver/nvidia/gpus/0000:01:00.0/power`, was `Runtime D3 status:
Disabled by default`, with `NVreg_DynamicPowerManagement` at 3, NVIDIA's
default. Its README says 3 means fine-grained sleep "for Ampere or later
notebooks with supported configurations"; this driver does not count the P1
as one. With an earlier driver the card did sleep (fact 53: 82 min suspended
against 4.5 active).

Nova's: `NVreg_DynamicPowerManagement=0x02` from the hardware profile
(`/etc/modprobe.d/nova-hw-nvidia-sleep.conf`), the fine-grained sleep asked
for rather than left to the driver's judgement. It takes effect at the next
restart, as the boot entries are built again after `nova-hw-apply`. On battery
nothing changes: the card is off the bus. `nova doctor` now reads that
`/proc` file, which does not wake the card, on every laptop with an NVIDIA card
beside an iGPU, this one included, and warns when the driver has the sleep
off. Not tried yet: the restart, after which the file should read `Enabled
(fine-grained)` and `runtime_status` suspended within seconds of the card
going idle; and whether `nvidia-powerd`, which `gpu_on` starts plugged in and
which wakes 10-13 times a second, keeps the card awake (stopping it for a
minute and watching `runtime_status` would tell).

To undo it, should the card misbehave: deleting the file lasts only until
the next update, which puts it back. What lasts is a file of the same name
in the owner's profile, which replaces Nova's
(`/etc/nova/hardware/lenovo/thinkpad/thinkpad-p1-gen4i/etc/modprobe.d/nova-hw-nvidia-sleep.conf`,
holding only a comment for the driver's default), then `sudo nova hw apply`,
`sudo limine-update` and a restart ([how](README.md#a-profile-of-your-own)).

**62. A monitor on USB-C is the NVIDIA card's, and the battery's policy
pulled the card out from under it.** On 2026-12-04 a monitor on one of the
Thunderbolt/USB-C ports came up as `card0-DP-5`: the laptop's external ports
carry the discrete card's outputs (`DP-5`, `DP-6`, `HDMI-A-2`), not the Intel
card's, so a monitor there is lit by the NVIDIA card or not at all. That
monitor also charges the laptop over the same cable, which on this machine is
a USB-C charger and the battery's policy (fact 59): `gpu_off` every two
minutes, each time stopping `nvidia-powerd` (about a second of CPU) and then
declining, as the desktop Andre had set up by hand held the card.

`nova-power` now asks the card's connectors before it takes the card off
(`gpu_displays`: as root, `detect` into each `status` first, as `nvidia-drm`
learns a connector's state only when something probes it; a writeback
connector has no monitor). A connector counts as a display with the
display's EDID too, by the one check a desk's input is kept awake by as well
(`external_display_connected`, src/power/README.md): a travel hub's HDMI
converter on USB-C can say `connected` with nothing in its port, and no EDID
comes through it. At boot `nova-power.service` can start while udev
is still loading the driver (on 2026-12-05 `nvidia-drm` registered the card
1.1 s after the service started), so a card on the bus with no DRM card yet
is given udev's queue first (`udevadm settle`, 10 s at most). A queue that
does not settle in that time leaves the connectors unknown, and the card
stays on, for the retry timer to look again, five runs at most
(`/run/nova-power.dgpu-unsettled` counts them): a queue that never settles,
a rule hanging on some other device, would otherwise keep the card on for
good, each run waiting its 10 s. One that settles with no DRM card is a card
without its driver, and goes, as does the card after those five runs. A
card turned on that its driver has not registered counts there too, and
asks the retry timer to look for a display on it again (fact 7). A display there keeps the card
on the bus on either power source and in either GPU mode, and by hand too:
`nova power gpu-off` fails and says why, before it sets anything a hand's off
leaves behind (the off kept until the next plug-in would otherwise take the
card off on AC after the unplug). That is no failure of the policy: nothing
of taking the card off is begun, and NVIDIA's daemons stay up, and nothing
is tried again for it. What it found goes in `/run/nova-power.dgpu-display`,
the connectors on one line, emptied at the unplug, and `nova power status`
shows it. Plugging in or out is an event: `nvidia-drm` sends a `change` of
the card node with `HOTPLUG=1`, and `99-nova-power.rules` touches
`/run/nova-power.dgpu-event` for it, so the unplug lets the card go as any
battery run would (unless something holds it, as ever). That rule, and the
USB-C one below, name no model: they follow the policy by its own record,
`/run/nova-power.source`, which only a run of the policy writes, and the
policy runs only where its units start.

An event is a file, not a start of a unit. The rules started
`nova-power-gpu.service` alone at first, and an unplug that landed while a
run of it went had its start merged into that run by systemd: the run had
asked the connectors already, kept the card, and nothing came again, so the
next login took the card with nothing plugged in (recheck163). Now
`gpu-auto` takes the file as it starts, and `nova-power-gpu.path`
(`PathExists=`) starts the run while the file is there, and again when a run
ends with it there, so an event that lands during a run is the next run's.
The rules still start the unit too, for the boot that installed them, before
the path unit runs.

The card off the bus hears of no monitor. Anything plugged into a USB-C port
is a `typec_partner` (UCSI reports no alternate modes here, so a monitor
cannot be told from a charger or a dock), and the rule runs `nova-power look`
with the partner's path in sysfs, which it puts in `/run/nova-power.look`,
with the event's file: the next run that finds the card off the bus brings
it back, asks its connectors up to five times, a second apart, while
DisplayPort settles, keeps it for a display, and takes it off again
otherwise. Once per plug: the file goes either way. A Thunderbolt dock's
video can come up only once bolt has authorised the dock, after that look
found nothing, so its authorisation (a `change` with `AUTHORIZED=1`, which
no `udevadm trigger` sends) is a look of its own. An HDMI monitor plugged in
on battery gives no event at all, and stays dark until the next plug-in to
the charger, the next boot, or `nova power gpu`.

What a display was found on at a look, the partner or the dock, goes in
`/run/nova-power.dgpu-devices`, and while one of those is still plugged in
the card stays on the bus with no display answering: a monitor nobody drives
(the desktop started before it was plugged in, the notice not acted on) can
drop its hotplug signal in its standby, and a card taken off then would hear
nothing when it wakes, nor come back for it (recheck163). The unplug of such
a device is an event (`99-nova-power.rules`, while the record is there), and
lets the card go. A device plugged in at a look that finds no display, a
charger in the port the monitor was in, is taken out of the record. A
monitor on HDMI, or one plugged in before the boot, has no such record, and
goes as before.

The first display found since the card came onto the bus also makes the
card's node the seat's: the record is written, then `udevadm trigger
--settle --action=change` on the node, and `72-nova-dgpu-no-seat.rules`
leaves the tags on while the record exists (`TEST!=`). logind then lets the
desktop that starts next take the card. The record, and with it the seat's
tags, go only when the card leaves the bus: logind would revoke the node from
a desktop holding it.

A desktop that took the card holds it until logout (fact 63), so after the
unplug the card stays. On 2026-12-05 this P1 still had the card's
runtime sleep off (`DynamicPowerManagement` 3, without fact 61's
`nova-hw-nvidia-sleep.conf`), so a card held so was fully on, about 6 W. The
decline is said once for each set of holders, and put down with the policy's
side in `/run/nova-power.dgpu-held` ("battery 1393"), for the session's
notice (fact 63). The retry timer's run every two minutes all session cost
about three journal lines each, some 90 an hour, for a card that goes only
at logout (recheck163): with Hyprland among the holders, `nova-power` starts
`nova-power-gpu-logout@<pid>.service` instead, which waits for that process
to end (`nova-power gpu-wait`, util-linux's `waitpid` on a pidfd) and then
puts down an event, so the GPU's run comes as the desktop ends; a program
alone (btop, a game) is still tried every two minutes, as it can close the
card and go on. While the holders stay those, the retry timer's runs do not
ask the connectors again, which wakes a monitor each time. Every other run
does, as what the kernel has of a connector nobody asked can be old: one for
an event (anything plugged into or out of the card, or into USB-C), and the
policy's at a plug-in or a resume.

**63. The desktop takes the NVIDIA card for a display, and keeps it to
itself.** A monitor on the card's ports (fact 62) needs Hyprland to open the
card and NVIDIA's EGL to draw for it. Andre's hand-made setup of 2026-12-04
did that for the whole session: `AQ_DRM_DEVICES=/dev/dri/igpu:/dev/dri/card0`
and NVIDIA's vendor file first in `__EGL_VENDOR_LIBRARY_FILENAMES`, in
`~/.config/uwsm/env-hyprland`, with `72-nova-dgpu-no-seat.rules` masked, and
`DP-5` came up at 2560x1440, 100 Hz. But uwsm hands its `env.d` and
`env-hyprland` values to the user's systemd (its `prepare-env`), so every app
started by systemd or D-Bus, Chrome among them, would load NVIDIA's EGL,
which opens `/dev/nvidia*` (fact 2) and keeps them open: the card held by
every app, and never off the bus.

So the values are Hyprland's alone. A drop-in for uwsm's unit for Hyprland
(`wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf`) runs
`nova-hw-desktop-gpus env` just before Hyprland starts. For the card
`nova-power` manages (`/run/nova-power.nvidia-pci`), where the session leaves
it out (`AQ_DRM_DEVICES`), with a display on `nova-power`'s record of it
(fact 62) as well as by the kernel's last word (a `status` kept from before
could take the card with nothing on it), and whose node is the seat's, it
writes the card into `AQ_DRM_DEVICES` and the card's EGL vendor file ahead
of the session's list, in `$XDG_RUNTIME_DIR/nova/desktop-gpus.env`, which
the unit reads (`EnvironmentFile=`) and no other unit does. A unit's file is
above the manager's environment for that unit only. The session's own values go
beside them (`NOVA_APPS_AQ_DRM_DEVICES`, `NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES`),
and Hyprland hands them back to what it starts: `autostart.lua` puts them
back first thing at `hyprland.start`, before the session's environment is
imported into systemd, and `nova-xwayland`, which Hyprland starts earlier,
gives them to Xwayland. glvnd reads the vendor list once, at the first EGL
call, so Hyprland itself keeps NVIDIA's. Vulkan is not added: neither
Hyprland 0.57 nor aquamarine 0.16 uses it.

A session that names the card itself, as the hand-made `env-hyprland` above
still does, is treated the same way: Hyprland keeps the list it was given,
and the apps' values are that list without the card and the vendor list
without NVIDIA's file. Before this, on 2026-12-06 with that file in place,
the shell, Xwayland and Chrome's GPU process each had NVIDIA's EGL
libraries loaded (`libnvidia-gpucomp`, `libnvidia-eglcore` and the rest):
39 MiB resident in each, 13 MiB of it each one's proportional share, read
from `/proc/<pid>/smaps`. The list is left whole where the card is its only
one, and NVIDIA's file where it is the only vendor named. Both are left whole
where the card is the list's first: aquamarine draws on its first card and
tells apps to draw there too, and with Mesa's EGL alone they could not, and
would draw in software (zink or llvmpipe).

At boot the first login can start while `nova-power` still looks at the card,
so the helper waits for `nova-power.service` and `nova-power-gpu.service`
while they are starting, 10 s at most. Nothing else waits: with no pin (any
other computer, the X13 Gen 4 AMD with its one card) it writes an empty file
and asks nothing.

A monitor plugged in after the desktop started is not taken: aquamarine
takes a GPU added while it runs only at its udev `add` (fact 53), and the
card node is not the seat's then. Taking it at every login instead, monitor
or not, would hold the card from login to logout, as Hyprland with NVIDIA's
EGL keeps `/dev/nvidia*` and the render node open for its life. So
`nova-desktop-gpus.path` watches `/run/nova-power.dgpu-display`, and a display
on a card this desktop did not start with brings a notification with Log
Out. The same holds the other way: once the desktop has the card, an unplug
does not free it until logout, when `nova-power` looks again (fact 62). On battery
that is the card's full draw while its runtime sleep is off (fact 62), so
`nova-power`'s record of the decline (`/run/nova-power.dgpu-held`, watched by
the same path unit) brings "Log out to turn the discrete GPU off", with Log
Out, once for each record, when this user's Hyprland is among the holders on
battery. Programs of this user's alone holding it on battery are named
instead ("The discrete GPU stays on", "In use by btop (4242): it goes off
once that is closed"): one that opened the card in the seconds it was on the
bus to look for a display (NVML in btop, a CUDA probe) keeps it on as surely,
and `nova-power` says so in the journal with why the card was on ("since it
came on the bus to look for a display"). Until then
the desktop drives the card's ports itself: a monitor unplugged and plugged
in again, or another on the card's other port, comes up at once, as on any
card Hyprland has (aquamarine's own hotplug).

Nothing of this knows the P1. `nova-hw-desktop-gpus` reads the session's
`AQ_DRM_DEVICES`, sysfs and udev's current tags (`CURRENT_TAGS`: udev's
`TAGS` keep the seat's tag that `72-nova-dgpu-no-seat.rules` takes away), so
any profile that pins the desktop to some cards gets the same for the card
`nova-power` takes off the bus, and a session that pins none (a computer with
one card, the X13 Gen 4 AMD, a hybrid laptop without a profile) is left
alone: Hyprland then takes every card itself. So is a list an owner pinned
on a computer where `nova-power` does not run. A
card whose EGL driver has no vendor file is left out, where the session names
its EGL drivers, as Hyprland could not draw on it and would only hold it.

Direct scanout (fact 58) does not reach the card's monitor: a fullscreen
YouTube video flashed pink there with the profile's `direct_scanout = 1`,
and was right with 0. aquamarine copies each frame for a second card's
display, and the copy of a window's own buffer, made for the Intel card, in
place of Hyprland's frame is what went wrong. Nova's Hyprland now blocks a
scanout on a second card's display (`direct-scanout-own-card.patch`;
`hyprctl monitors` says "another card's display", `MGPU` in JSON), and the
panel keeps its own. Whether the installed Hyprland has it is in the binary,
not in its version: the release builds it with Arch's pkgrel in front
(`0.57.2-2.11` from a snapshot at Arch's 2), and `vercmp` puts an older
build of a higher Arch pkgrel above it (`2.8` above `1.11`). `grep -qa
"another card's display" /usr/bin/Hyprland` succeeds with it.

What replaces the hand-made setup, and how to take it away once a Nova with
this is installed, and a Hyprland with the patch: `grep -qa "another card's
display" /usr/bin/Hyprland` succeeds, or `hyprctl monitors -j` gives the
monitor's `directScanoutBlockedBy` `MGPU`. Delete
`~/.config/uwsm/env-hyprland`; delete the mask
`/etc/udev/rules.d/72-nova-dgpu-no-seat.rules` (a link to `/dev/null`, with
sudo); take the `direct_scanout = 0` line out of
`~/.config/hypr/monitors.lua`; then restart. With the monitor plugged in,
it lights at login.

The login screen has none of this: the greeter's Hyprland reads the
session's `env.d` and stays on the Intel card, so a monitor on the NVIDIA
card's ports is dark until the desktop starts. The password goes in on the
laptop's own screen, with the lid open.

**64. A look every second was most of the governor's own wakeups.** Counted
on 2026-12-04 with the idle-cost audit's sampler, as voluntary context
switches a minute of nova-powerd run unprivileged in a sandbox of its own:
185 on this machine as it was (the audit's run). Each look is a sleep, and
a read of the package's temperature (`x86_pkg_temp`) two more, as the kernel
reads that register on one of the package's CPUs and waits for it; reading
all of `/proc/stat` (11 reads), the platform profile, and the state file
truncated and written again at every look, none.

Now the looks are five seconds apart once the machine has been still for
five (src/power/README.md, "How often it looks"), a wait cut short by a
CPU-pressure trigger, a plug, a boost, a change of mode or a resume;
`/proc/stat` is one read of its first 4 KB, and the state line is written
only when it changes. Before and after, side by side:

| inputs | before | after |
|---|---|---|
| plugged in, Performance, under a load of 14 (a look every second, both) | 163 | 169 |
| a still machine: on battery, Power Saver, `/proc/stat` unmoving, no CPU pressure, the package's reading a file at 45 °C | 59.8 | 12.0 |
| the same with the package's real sensor, under a load of 15 to 25 and taken for cool up to 90 °C (2 min) | 157.5 | 73.5 |

The still machine's figures leave out the sensor's two each: with them, about
180 a minute and 36. On the machine under load the package's reading jumps,
and each jump of 3 °C costs a look a second later; with the machine's own CPU
pressure (some 11% then), every wait was cut short, and the looks stayed a
second apart (60 and 52.6, the sensor a file).

Those runs were unprivileged, and so was their CPU-pressure trigger: two
seconds, which the kernel weighs with the averages it works out every two
seconds anyway. Root may set any window, and the daemon first asked for
one second; but a trigger set on a file opened with `CAP_SYS_RESOURCE`, as
root's is, the kernel polls for in a thread of its own (`psimon`), a tenth
of the window apart for as long as tasks keep waiting for a CPU. Counted on
2026-12-05, as `psimon`'s voluntary switches in 30 s on this machine at work
(a load of 5 to 8): 86 and 157 with no trigger of ours, before and after,
338 with a one-second trigger opened with the capability, 311 with a
two-second one, and 148 with the two-second one opened without it, within
what none gave. The triggers on `/proc/pressure` share one such thread,
which nova-memory-pressure's (memory, one second) keeps in being; each kind
of pressure watched adds its own reasons to wake it. So nova-powerd opens
the file with the capability set aside (`open_pressure` in `wake.rs`) and
asks for two seconds: a load from rest is seen within about two seconds,
not one, and the ladder's first rung, eight seconds of load later, comes up
to two seconds later than it did (the kernel's next two-second tick, where a
look every second saw the load within one). Heat is no part of it: the long
wait is only at the lowest tier and 10 °C under anything that acts.

**65. `/boot` took a second to mount, waiting for the NVIDIA driver's load.**
In the eight boots of 2026-12-02 to 12-06 (the journal, read-only), `boot.mount`
took 0.82 to 1.10 s, median 1.01 s, and `local-fs.target`, so everything after
it, waited for it; the other mounts of the same moment took 20 ms. In all eight
`Mounted /boot` came 5 to 18 ms after `NVRM: loading`. The mount needs the
`vfat` module, which `autodetect` leaves out of the initramfs (it keeps the
root's filesystem only), so the real root loaded it as `/boot` was mounted,
while udev was loading the 18 MB `nvidia` module, and it finished only once
that had: `/proc/modules` has `fat` added after `nvidia` and `vfat` after
`nvidia_modeset`. Nova's initramfs now loads `vfat` itself
(`data/boot/mkinitcpio/10-nova.conf`), where nothing else is loading. An
automount (`x-systemd.automount`) would not have helped:
`systemd-boot-random-seed.service`, ordered before `sysinit.target`, opens
`/boot` right after `local-fs.target`, and so would have waited for the same
mount.

**66. systemd's TPM measurements cost about 0.18 s of every boot, for nothing
that reads them.** systemd extends PCRs in the initramfs (the OS separator,
the NvPCR separator, the `enter-initrd` and `leave-initrd` phases) and after it
(the machine ID, the product ID, `sysinit`, `ready`, each login). Three sit on
the path to the desktop, medians of the same eight boots: `leave-initrd`
before the switch to the real root (77 ms), `sysinit` between
`sysinit.target` and `basic.target` (38 ms), and the login's NvPCR before the
user's runtime folder (61 ms). They are for TPM-bound secrets, which Nova
gives nothing (fact 20), so they run only with `nova.tpm2` too
(`data/systemd/system/tpm2-measure.conf`). So a disk is tied to the TPM with
`nova.tpm2` already on the command line: the PCR values it is sealed to then
hold these measurements, as every later boot's do. One enrolled the other way
round no longer matches and asks for its passphrase, which always works,
until it is enrolled again.

**67. In a suspend with the card on the bus, the driver kept the platform
out of S0ix: NVIDIA's S0ix sleep was off.** Read on 2026-12-06, plugged in
(driver 620.85.02, the open kernel modules, kernel 7.3.6),
`/proc/driver/nvidia/gpus/0000:01:00.0/power` said `Runtime D3 status:
Enabled (fine-grained)`, `Video Memory Self Refresh: Supported` and `S0ix
Power Management: Platform Support: Supported, Status: Disabled`;
`/proc/driver/nvidia/params` had `EnableS0ixPowerManagement: 0` (the
driver's default), `S0ixPowerManagementVideoMemoryThreshold: 256` and
`PreserveVideoMemoryAllocations: 1` (from gpu-screen-recorder's
`/usr/lib/modprobe.d/gsr-nvidia.conf`), and `/sys/power/mem_sleep` was
`[s2idle]`. NVIDIA's README asks four things of its S0ix sleep (the card's
own low-power state through a suspend, its memory kept in self-refresh when
no more than the threshold, 256 MB, is in use, and copied out otherwise):
the platform's support, s2idle, the memory's self-refresh, and runtime D3,
which is on here by fact 61's line alone. All four hold, and nothing in the
profile's history kept it off on purpose: `nova doctor`'s warning (since
fact 61's change) names this very state, "Platform Support: Supported,
Status: Disabled", as the one that keeps a docked suspend out of S0ix. On
battery nothing changes, as the card is off the bus.

Nova's: `NVreg_EnableS0ixPowerManagement=1` beside fact 61's line in the
profile's `nova-hw-nvidia-sleep.conf`, from the restart after the update.

Not tried yet, and only the P1 can try it (never with the card held by a
game or a render). How each suspend is run and read:
- Docked (the monitor on USB-C, so the card stays on the bus), logind
  ignores the lid (`HandleLidSwitchDocked`), so the suspend is asked for
  (`systemctl suspend`, or the power menu). With a display connected,
  `nova-sleep` leaves the USB wake-ups on, so a touch of the dock's mouse
  or keyboard ends the 15 minutes early: leave them be, or unplug them.
- Undocked, on battery: the lid shut.
- After each, `nova sleep report` gives the sleep's share in S0ix and the
  hardware's sleep. By hand: the difference across the suspend of
  `/sys/devices/system/cpu/cpuidle/low_power_idle_system_residency_us` (µs
  in S0ix) and of `sudo cat /sys/kernel/debug/pmc_core/slp_s0_residency_usec`;
  `/sys/power/suspend_stats/last_hw_sleep`, which is the last suspend's
  alone, as it is; and `sudo cat /sys/kernel/debug/pmc_core/substate_residencies`
  for which S0ix depth it reached.

1. The baseline, with S0ix off: three suspends of 15 minutes docked and
   three undocked. Before the update is simplest. After it, the same holds
   for one boot with `nvidia.NVreg_EnableS0ixPowerManagement=0` added to
   the entry's command line at the boot menu (E edits it), so the order
   does not matter.
2. Update and restart. A docked sleep's `nova sleep report` no longer gives
   the card's S0ix support being off as a likely cause, and its entry's
   `NOVA_SLEEP_NVIDIA_S0IX` is `1` (`journalctl -b -t nova-sleep -o
   verbose | grep NVIDIA_S0IX`). The driver's own word:
   `cat /proc/driver/nvidia/gpus/0000:01:00.0/power` says `Status: Enabled`
   under S0ix.
3. The same six suspends. After each, `journalctl -b -k | grep -iE
   'NVRM|nvidia'` should show no `Xid` and no error about video memory or
   the procfs suspend interface; the external monitor and the windows on it
   come back whole, and so does a program on the card (`nova power run
   glxgears`, started before the suspend).
4. The moves that take the driver down other paths, each once, docked,
   checked as in step 3:
   - Unplugged while asleep: unplug the dock and the charger during the
     suspend, then wake it on battery. The governor takes the card off the
     bus just after the driver's S0ix resume, the same race of governor and
     card as fact 62's. The card should go (`nova power gpu status`) with no
     `Xid` and no hang.
   - The hibernate half of a suspend-then-hibernate with the card on the
     bus, where NVIDIA's own hook (`/usr/lib/systemd/system-sleep/nvidia`)
     asks the driver to hibernate. For this one try, a file
     `/etc/systemd/sleep.conf.d/90-s0ix-test.conf` holding `[Sleep]`,
     `HibernateDelaySec=10min` and `HibernateOnACPower=yes`; then
     `systemctl suspend-then-hibernate`, and after 10 minutes it
     hibernates. Wake it with the power button, check, and delete the file.
   - More than 256 MB of video memory in use, which the driver copies out to
     `/var/tmp` (`TemporaryFilePath`) instead of keeping it in self-refresh:
     a browser full screen on the external monitor, with a few videos open,
     until `nvidia-smi --query-gpu=memory.used --format=csv` says more than
     256 MiB, then a suspend.
5. It works if docked S0ix residency goes from about none to most of each
   sleep, the undocked ones stay as they were, the wake is no slower, and
   none of step 4's moves leaves an error or a hang.

To undo it: a file of the same name in the owner's profile,
`/etc/nova/hardware/lenovo/thinkpad/thinkpad-p1-gen4i/etc/modprobe.d/nova-hw-nvidia-sleep.conf`,
holding only `options nvidia NVreg_DynamicPowerManagement=0x02` (fact 61's
line, kept), then `sudo nova hw apply`, `sudo limine-update` and a restart
([how](README.md#a-profile-of-your-own)). For one boot,
`nvidia.NVreg_EnableS0ixPowerManagement=0` added to the entry's command
line at the boot menu (E edits it) does the same.

## Working here

- **CLI conventions.** What it says on stdout carries no `nova-power:` prefix:
  systemd already stamps the unit name. `log` for things that happened, `note`
  for things that did not need doing (the retry timer sets `QUIET=1`, so a
  no-op every two minutes is not 720 journal lines a day), `die` for
  `nova-power: ...` on stderr with exit 1, as every Nova program names its
  errors, which also reach a terminal. State-changing subcommands refuse up front without root
  instead of letting a dozen sysfs writes fail one at a time. No power figures
  in the CLI: they are approximate and machine-specific. `status` is three
  lines, with diagnostics behind `-v`, and must stay side-effect free: it used
  to call `nvidia-smi`, which wakes the card out of P8 just to answer.
- **Use `sudo nova power status`** when chasing what holds the card.
  `fuser` reports only processes the caller may see, so unprivileged, the
  root-owned holders are invisible and the list looks reassuringly empty.
- **Prove a driver leak, do not guess it:** a few lines of Python that load
  `libEGL.so.1` or `libvulkan.so.1` through ctypes, then read
  `/proc/self/maps` and `/proc/self/fd`, show exactly what opened the card.
- **The uwsm `env.d` file is sourced by `/bin/sh` at every login.** The unit
  tests parse it and source it; on the machine itself, source it under `sh` to
  see the exported values before anyone logs out: a file that fails there costs
  the login.
- **Sample with `sleep`, never `read -t N </dev/null`,** which returns at once
  (`/dev/null` is instant EOF). A loop built on it runs every iteration inside
  a second and prints a column of identical numbers that look like a stable
  measurement; it produced two bogus results here. Distrust any sample where
  every row is the same.

## Measured

**The dGPU off the bus** on battery: no `0000:01:00.0`, no nvidia modules,
the Intel card the only DRM card. About **6.2 W reclaimed** (19.93 W against
~26 W with the card bound), 3.0 h on a 60.4 Wh charge where it was ~2.3 h.
What finally did it, after three false starts, was NVIDIA's own daemons
holding the card: `nvidia-persistenced` (enabled by the driver package, so
disabled here) and an `nvidia-powerd` started by `gpu_on` itself.

**The governor**, under 16 threads of load on battery:

| | tier | PL1 | ceiling | draw |
|---|---|---|---|---|
| 0 s | light | 12 W | 45%, turbo off | 17.5 W |
| 13 s | mid | 18 W | 70% | 25.4 W |
| 29 s | full | 28 W | 100% | 33.6 W |
| 53 s | turbo | 40 W | 100% | 34.3 W |

Climb intervals of 8 / 16 / 24 s, the progressive dwell; falling took 25 s per
rung. The package went 51 → 59 C and never approached the 85 C throttle. Under
the same full load, light draws 25.4 W where turbo draws 34.3 W: the same
work, gated. The firmware's PL1 was captured as 109 W and restored, and
`gt_max`, `gt_boost` and `no_turbo` followed the tier.

**Sleep:** S3 drains 1.26 W, so a full battery lasts about 59 h asleep; a 63
minute suspend on battery resumed cleanly. **Wake:** the kernel is done 0.21 s
after resume and the lock screen prompts at 1.04 s; the rest of what feels
slow is the fingerprint reader (facts 23 and 25).

**Three hard lock-ups, one root cause.** An idle freeze on battery, a freeze
during `pci/rescan` on plugging in, and a kernel panic when `nvidia` loaded
13 s after the card was removed were all facts 9 and 10: a PCI transaction to
a device inside the dGPU's power domain after that domain is gone, escalating
to a broadcast MCE. Since the fix, removal takes both functions (`01:00.0` and
`01:00.1`), leaves no `/dev/nvidia*`, and bars the driver from loading until
the card is back; `sudo nova power status -v` shows both.

**Ruled out, so nobody re-tries them:**
- keeping the fingerprint reader powered through suspend: it breaks the reader
  outright (fact 25);
- forcing VP9 or h264ify: AV1 is hardware-decoded here (fact 31);
- `thermald`: it fights the RAPL limits the policy sets;
- turning the 5G modem off on battery automatically: the bar's mobile-data
  switch is the user's call, not a policy to make behind their back.
