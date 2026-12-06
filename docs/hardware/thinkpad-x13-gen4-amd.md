# ThinkPad X13 Gen 4 (AMD)

Nova's profile for the ThinkPad X13 Gen 4 with an AMD processor, written before one was in Nova's hands: what the profile does, what Nova does for it without one, and what to try on the machine. **Nothing here has been tried on an X13 yet.** Each part says where its facts come from; [Sources](#sources) lists them.

## At a glance

- **The machine:** Ryzen 7 PRO 7840U or Ryzen 5 PRO 7540U/7545U (Zen 4, "Phoenix"), Radeon 780M or 740M, 16 or 32 GB of LPDDR5X soldered, a 13.3" 1920x1200 panel, Qualcomm or MediaTek Wi-Fi, a fingerprint reader in the power button. Machine types 21J3 and 21J4.
- **The profile** is `data/hardware/profiles/lenovo/thinkpad/thinkpad-x13-gen4-amd/`: it matches the machine type, adds `fprintd`, and sets the panel's scale to 1.25. It puts nothing in `/etc` and no kernel parameter: none of those has been measured on the machine.
- **Everything else is Nova's general support**, which already covers this machine's parts: amd-pstate and power-profiles-daemon, the Radeon's drivers, s2idle with its depth checked, the charge limit, the keyboard light, the microphone's mute light.
- **External displays** (up to three, through HDMI 2.1 and two USB4 ports) are Nova's general plug and play: [External displays](#external-displays).
- **To do on arrival:** [the checklist](#to-try-on-the-machine) below, starting with a firmware update.

## The machine

| | |
|---|---|
| Machine types | 21J3, 21J4 (the Intel X13 Gen 4 is 21EX, 21EY, with the same name in `product_version`) |
| Processor | Ryzen 7 PRO 7840U (8 cores, 16 threads, 3.3-5.1 GHz, Radeon 780M, an NPU); Ryzen 5 PRO 7540U or 7545U (6 cores, Radeon 740M) |
| Memory | 16 or 32 GB LPDDR5X, soldered, dual channel; the parts are rated 7500 MT/s and run at 6400 |
| Display | 13.3", 1920x1200, 16:10, 60 Hz, IPS: 300 nits (touch or not) or 400 nits "low power", 100% sRGB |
| Wi-Fi and Bluetooth | Qualcomm NFA725A (WCN6855, `ath11k_pci`, PCI `17cb:1103`) or MediaTek RZ616 (MT7922, `mt7921e`), Wi-Fi 6E and Bluetooth 5.3, by model |
| Fingerprint reader | in the power button, match-on-chip: Goodix `27c6:6594` |
| Touchpad, camera | Synaptics `06cb:ce67` with the TrackPoint; Chicony `04f2:b7c0` (UVC), 720p, 1080p or 5 MP with IR |
| Sound | AMD's HD Audio controller, `1022:15e3` |
| Battery, charger | 41 or 54.7 Wh; 45 or 65 W, USB-C only |
| Ports | 2 USB4 (40 Gbps, charging, DisplayPort 1.4a), 2 USB-A 5 Gbps, HDMI 2.1, a headset jack; a 4G modem (Quectel EM05-G or Fibocom L860) on some |

The PCI and USB IDs are the Arch wiki's; the rest is Lenovo's specification (PSREF).

## How Nova wires it

| | |
|---|---|
| `data/hardware/profiles/lenovo/thinkpad/thinkpad-x13-gen4-amd/match` | `sys_vendor` LENOVO, `product_version` starting "ThinkPad X13", and `product_name` starting 21J3 or 21J4, as the kernel's own quirk for this model matches it |
| its `packages` | `fprintd`, for the fingerprint reader |
| its `hyprland.lua` | the panel, `eDP-1`, at scale 1.25 |
| general support | `amd-ucode` and `vulkan-radeon` from the hardware scan (`nova-hw-packages`); power-profiles-daemon; zram for the 16 GB ([Memory](#memory)) |

## Power: amd-pstate and the power modes

The 7840U runs `amd-pstate` in its active mode (`amd-pstate-epp`), where the processor picks its own clocks from an energy preference (EPP). power-profiles-daemon sets that preference, boost and the governor, and the ThinkPad's platform profile through `thinkpad_acpi`, as [Power and battery](../power.md#what-a-mode-sets) lists for every AMD laptop: in Power Saver boost is off, so no core goes above 3.3 GHz; in Performance no busy core goes below it.

`nova power status -v` shows which is in force. Nova's rule is the general one: Power Saver at every unplug, Performance plugged in. The X13 charges over USB-C only, so a USB-C charger counts as plugged in here; the P1's rule that a USB-C charger keeps the battery's policy is the P1's alone. Fn+L, Fn+M and Fn+H set the firmware's platform profile directly (low, balanced, high), and power-profiles-daemon should follow it.

Nova's power governor (`nova-powerd`) starts only on models whose tiers have been measured, the P1 today, so it does not start here; the firmware and EPP do that job. Nova's undervolt is Intel's alone; AMD's Curve Optimizer is not offered.

**Untested:** whether Power Saver without boost feels slow, how hot and loud Performance is plugged in on a 15 W chassis, and whether the menu's power mode follows Fn+L, Fn+M and Fn+H. If Performance plugged in turns out loud for nothing, Balanced plugged in is the thing to choose, once a mode can be chosen plugged in.

## Graphics, video and dictation

The Radeon 780M is the only GPU: no NVIDIA, no switch, nothing to hide. The hardware scan installs `vulkan-radeon` (RADV); Mesa's `radeonsi` decodes video through VA-API. Dictation hears on the integrated GPU through ggml's Vulkan backend, as on the P1's Iris Xe, and picks it by itself (`src/dictation/src/engine.rs`). Its memory is the system's: see [Memory](#memory) for the firmware's share.

**Direct scanout is off** here, Hyprland's own default, until it has been tried on this machine. With it on (`render:direct_scanout = 1`, as on the P1), a fullscreen window the display can read goes to it without a frame of Hyprland's. It was tried only in a nested Nova Hyprland on an Intel GPU, at this panel's 1920x1200 and 1.25, where a fullscreen window in a GPU buffer went to direct scanout under Nova's `0.985 0.96` as without it (Nova's window opacity does not block it: a fullscreen window keeps an opacity of 1). Nothing has run on the Radeon, and amdgpu has open reports of black screens and flicker in fullscreen games and video with it, so Nova does not turn it on. Step 5 below is the opt-in, with its undo.

**Untested:** that dictation's log names the Radeon 780M and not the CPU, VA-API decode in Chrome and mpv, and direct scanout on the Radeon itself, which is off until then (step 5 below).

## Sleep: s2idle

Phoenix has no S3: the only sleep is s2idle (Modern Standby), where the processor must reach its hardware sleep state to save the battery. Nova's general sleep applies: suspend, then hibernate after two hours on battery, and `nova doctor` warns when the last sleep never reached hardware sleep (`/sys/power/suspend_stats/last_hw_sleep`), with `sudo nova power doctor` naming what held it (`amd_pmc`'s blockers).

What is known of this model:

- **Wi-Fi and suspend:** since kernel 6.10 the Qualcomm card's driver suspends some Lenovo machines wrongly, and the kernel keeps a list of models that suspend it with Wake-on-WLAN instead. 21J3 and 21J4 are on it (`ath11k_pm_quirk_table`), so nothing is needed from Nova.
- **A charger plugged or unplugged may wake it:** a kernel patch (August 2024) proposed `acpi.ec_no_wakeup` for this model, untested by its author on this machine, and was deferred, not merged. If it happens, that parameter is the thing to try, with a check that opening the lid still wakes it.
- **A USB-C device left plugged in** drained a 7840U heavily in s2idle in one report (drm/amd #3147).

**Untested:** how deep and how long it sleeps, whether the touchpad or the lid wakes it in a bag, and how hibernation resumes.

## The fingerprint reader

A Goodix `27c6:6594`, match-on-chip, in the power button, which libfprint's `goodixmoc` driver lists (libfprint 1.94.10's hardware database names it). The profile adds `fprintd`, and Nova offers to enrol a finger as for any reader it drives.

**Untested:** enrolling, unlocking, and whether pressing the power button to wake the computer also reads the finger.

## The display

All three panels are 13.3" at 1920x1200, 170 pixels to the inch. The profile sets **1.25**: the desktop is 1536x960, 136 to the inch.

- **Why 1.25:** text and controls are then the size they are on the P1 Gen 4i, whose 16" 3840x2400 panel at 2x is 141 to the inch, so nothing changes size between the two laptops; a 13" MacBook's default is about 128. Nova's windows (Settings, the App Center) were laid out on the P1's 1920x1200 desktop and fit 1536x960 with room to spare.
- **Why not 1.5:** Hyprland's own choice for this density (above 140 to the inch) and Windows' default. It makes everything a quarter larger than on the P1, and the desktop 1280x800.
- **Either way** the scale divides the panel into whole pixels. Super+/ and Super+Alt+/ step between the two, and so does Settings → Displays, where what is kept wins over the profile.

Brightness is `amdgpu`'s own backlight; Fn+F5 and Fn+F6 step it.

**Untested:** 1.25 against 1.5 on the real panel, at arm's length.

## External displays

What Lenovo gives for it (PSREF): **up to four independent displays**, the panel and three external ones, through HDMI and the two USB4 ports. HDMI 2.1 goes up to 4K at 60 Hz. Each USB4 port carries DisplayPort 1.4a and Power Delivery 3.0, so one USB-C cable can carry the picture, a monitor's USB hub and the charge; over USB4, up to 4K at 60 Hz with four displays in all, 5K at 60 Hz with three, or 5K at 120 Hz with two. Rates above 60 Hz are supported at lower resolutions. Docks are any USB-C one.

What Nova does with them is its general support, the same on Intel, AMD and NVIDIA ([Displays](../hardware.md#displays)); the profile adds nothing for them, as a test holds every profile's display rules to the laptop's own panel:

- **Plugged in**, a display comes up at its own resolution and the best refresh rate it has there, at a scale for its size: a Lenovo L27h-4A on USB-C at 2560x1440, 99.95 Hz, scale 1. Its workspaces and its place in the arrangement come back with it on either port or a dock.
- **A Thunderbolt or USB4 dock** gets its PCIe (its USB, network, drives) as it is plugged in where the IOMMU fences it in, which Phoenix should report (`iommu_dma_protection` 1: step 11 below). Its displays need none of it.
- **The lid shut** with a display plugged in keeps the computer running on it, the panel off; unplugged with the lid still shut, it sleeps.

The display driver, `amdgpu`, as Nova leaves it (the kernel's defaults; nothing here is set by Nova or tried on this machine):

| | |
|---|---|
| Display engine | DCN 3.1.4 (the kernel's table for the Ryzen 7x40 series, Phoenix) |
| Panel Self Refresh, Panel Replay | The panel keeps showing a still picture by itself while the GPU rests. On by default from DCN 3.1 (PSR) and 3.1.4 (Replay), where the panel supports them. If the panel flickers, or freezes for a moment, `amdgpu.dcdebugmask=0x10` turns PSR off and `0x400` Panel Replay, as a kernel parameter. |
| Variable refresh (FreeSync) | For a fullscreen game or video only, on any machine (`misc:vrr` 3, `data/hypr/behavior.lua`), on a display that has it; the desktop and other windows keep the display's fixed rate. The panel's own (if it has one) is untried. |
| 10 bits per channel | No: Hyprland asks for 8 unless a display's rule sets `bitdepth = 10`, and Nova sets none, on any machine (HDR stays off too). |
| Runtime power management | `amdgpu.runpm` powers down a discrete GPU; the 780M is integrated, so it does not apply. |
| Display from system memory | An APU such as this one can show the picture from system memory (scatter/gather); the kernel's documentation gives `amdgpu.sg_display=0` to try for flickering under memory pressure. |

**Untested:** all of it. Whether the panel does PSR or Panel Replay, whether either flickers, the L27h-4A at 99.95 Hz over each USB4 port and over HDMI, two displays at once, a dock, and a display plugged in and out under the lock and with the lid shut.

## The keyboard and its keys

- **The keyboard light** is `thinkpad_acpi`'s (`tpacpi::kbd_backlight`, two levels). Fn+Space steps it in the firmware; Nova turns it off while the screen is locked and puts it back after, as on any laptop.
- **The microphone's mute light**, on F4, is `thinkpad_acpi`'s (`platform::micmute`). The kernel's own trigger cannot light it here, as a Ryzen 7040's microphones, on its audio coprocessor, have no capture switch to follow; Nova lights it itself whenever the default microphone is muted, however it was muted (`MicLight.qml`).
- **The other keys**, as the Arch wiki lists them: F1-F3 sound, F4 the microphone, F5-F6 brightness, F7 `XF86Display`, F8 Wi-Fi and Bluetooth off (airplane mode, the kernel's), F9 `XF86Messenger`, F10 `XF86Go`, F11 `Cancel`, F12 `XF86Favorites` (the star), Fn+4 sleep, Fn+Esc the Fn lock. F7 and F9-F12 do nothing in Nova, on any computer.

**Untested:** all of it on this keyboard.

## Wi-Fi

The Qualcomm NFA725A runs `ath11k_pci` with its firmware from `linux-firmware`; the MediaTek RZ616 `mt7921e`. One report (the Arch wiki, after Lenovo's forum) has the Qualcomm card much slower after a sleep until it is switched off and on (F8), and turning its power saving off as a workaround. Nova leaves power saving as the driver and NetworkManager have it on every computer but the P1.

**Untested:** speed and latency after a sleep, and Bluetooth audio while on Wi-Fi.

## Memory

16 GB, soldered. Nova's zram is sized by memory, not by model ([architecture](../ARCHITECTURE.md)): here a compressed swap device as large as memory, where zstd typically keeps the coldest gigabytes of programs in a third of their size or less before anything reaches the swap file. The firmware keeps part of the memory for the GPU (its UMA frame buffer); how much on this model is not documented.

**Untested:** `MemTotal` and the GPU's share (`cat /sys/class/drm/card*/device/mem_info_vram_total`); if the firmware setup offers a smaller share, the smallest is best for a 16 GB machine, as the GPU takes the system's memory as it needs it.

## To try on the machine

In this order, with the results added here and to the profile:

1. **Update the firmware** (Settings → Software Update, or `fwupdmgr update`): Lenovo's fixes for s2idle and the EC come that way.
2. `nova doctor` and `cat /sys/class/dmi/id/{product_name,product_version,product_family}`: the profile is named (`thinkpad-x13-gen4-amd`), and the fields are as written here.
3. **Sleep:** close the lid for ten minutes on battery, then `nova sleep report` (how deep, and what it cost), `nova doctor` (hardware sleep reached?) and `sudo nova power doctor`; then plug and unplug the charger while asleep, and see whether it wakes.
4. **Power:** `nova power status -v` in each mode; on battery at idle, the draw (`upower -d`, energy-rate) in Power Saver; plugged in, fan and heat in Performance under a build.
5. **Graphics:** dictate once (Super+D), then its log (`journalctl --user -u nova-dictationd`) for the Radeon; a 4K video in Chrome, with `chrome://media-internals` naming a hardware decoder (`VaapiVideoDecoder`). Then, optionally, try direct scanout, which Nova leaves off: put `hl.config({ render = { direct_scanout = 1 } })` in `~/.config/hypr/monitors.lua` and run `hyprctl reload`. With the same video fullscreen, `hyprctl monitors` gives eDP-1 a `directScanoutTo` other than 0 while nothing is drawn over it, and the video plays without flicker, black frames or wrong colours, also when it leaves fullscreen and after a workspace switch. If it does not, take that line out of `monitors.lua` (or set `direct_scanout = 0`) and run `hyprctl reload` (or log in again): that is the undo. If it passes, the line goes into the profile's `hyprland.lua` and this page says so.
6. **The panel:** 1.25 against 1.5 (Super+/ and Super+Alt+/, or Settings → Displays).
7. **The fingerprint reader:** enrol, lock, unlock with it; wake with the power button.
8. **Keys:** F4's light, Fn+Space, F8, Fn+L/M/H (and the menu's power mode after them).
9. **Wi-Fi:** which card it has (`lspci -nn | grep -i network`), and a speed test before and after a sleep.
10. **Memory:** `free -h`, `zramctl`, and the GPU's share (above).
11. **USB4:** `cat /sys/bus/thunderbolt/devices/domain0/iommu_dma_protection` (1 lets a dock's PCIe through, as Nova's rule expects), and a dock if there is one.
12. **External displays:** the L27h-4A on each USB4 port, then on HDMI: `hyprctl monitors` names 2560x1440 at 99.95 Hz and scale 1, and the bar is on it. Move a window to it, unplug it, plug it into the other port: the window goes back to it. Shut the lid with it plugged in (it keeps running), then unplug it with the lid shut (it sleeps). Lock, plug it in: the lock shows on it.
13. **Self refresh:** `sudo cat /sys/kernel/debug/dri/*/eDP-1/psr_capability /sys/kernel/debug/dri/*/eDP-1/psr_state` where the kernel has them, and watch for a flicker or a short freeze with a still screen, as in a long read; if so, the parameters in [External displays](#external-displays).

## Sources

- Lenovo, [PSREF: ThinkPad X13 Gen 4 (AMD)](https://psref.lenovo.com/syspool/Sys/PDF/ThinkPad/ThinkPad_X13_Gen_4_AMD/ThinkPad_X13_Gen_4_AMD_Spec.pdf), revision of May 14 2025: processors, memory, panels, Wi-Fi cards, fingerprint reader, batteries, chargers, ports.
- ArchWiki, [Lenovo ThinkPad X13 Gen 4 (AMD)](https://wiki.archlinux.org/title/Lenovo_ThinkPad_X13_Gen_4_(AMD)): device IDs, the Wi-Fi after a sleep, the function keys.
- Linux, [`drivers/net/wireless/ath/ath11k/core.c`](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/ath/ath11k/core.c), `ath11k_pm_quirk_table`: 21J3 and 21J4 suspend with Wake-on-WLAN; [kernel bug 219196](https://bugzilla.kernel.org/show_bug.cgi?id=219196), the regression it answers.
- Linux, [`drivers/block/zram/zram_drv.h`](https://github.com/torvalds/linux/blob/master/drivers/block/zram/zram_drv.h): the table zram keeps per page (for [Memory](#memory)).
- David Bauer, [ACPI: EC: add quirk for Lenovo X13 G4 (AMD)](https://spinics.net/lists/linux-acpi/msg127303.html), August 2024: waking on a charger's change; deferred.
- freedesktop drm/amd, [issue 3147](https://gitlab.freedesktop.org/drm/amd/-/issues/3147): drain in suspend with USB-C plugged on a 7840U.
- libfprint 1.94.10, `60-autosuspend-libfprint-2.hwdb` (as installed on the P1): `usb:v27C6p6594`.
- Hyprland 0.57.2, `CMonitor::getDefaultScale` in `src/output/Monitor.cpp`: 1.5 above 140 pixels to the inch, 2 above 200; in the same file, 10 bits per channel only for a rule's `bitdepth = 10` (`setMaxBpc`); `misc:vrr` 0 by default in `src/config/values/ConfigValues.cpp`, and 3 (`fullscreen_game`) for a fullscreen window whose content type is game or video, in `CMonitorRuleManager::ensureVRR` (`src/config/shared/monitor/MonitorRuleManager.cpp`).
- Lenovo's PSREF (above), "Monitor Support" and "Ports": four independent displays, HDMI 2.1 up to 4K at 60 Hz, USB4 with DisplayPort 1.4a and Power Delivery 3.0, and its resolutions by number of displays.
- Linux, [AMD hardware components](https://docs.kernel.org/gpu/amdgpu/amd-hardware-list-info.html): the Ryzen 7x40 series (Phoenix) has DCN 3.1.4; [amdgpu module parameters](https://docs.kernel.org/gpu/amdgpu/module-parameters.html): `runpm` (discrete GPUs), `sg_display` (APUs), `dcdebugmask`; [`drivers/gpu/drm/amd/include/amd_shared.h`](https://github.com/torvalds/linux/blob/master/drivers/gpu/drm/amd/include/amd_shared.h): `DC_DISABLE_PSR` 0x10, `DC_DISABLE_REPLAY` 0x400, and PSR on by default from DCN 3.1, Panel Replay from 3.1.4 (`DC_PSR_MASK`, `DC_REPLAY_MASK`).
