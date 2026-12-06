# Hardware support

Nova runs on current x86-64 laptops and desktops. This page says what every computer gets, what a laptop gets on top, and which models are tuned further.

## How support works

| | Covers | What it is |
|---|---|---|
| **In general** | current x86-64 laptops and desktops | drivers, power modes, sleep, Settings |
| **A hardware profile** | every computer of one model | packages and settings measured on that model |
| **A patch** | one individual computer | a fix for that computer's own fault ([patches](patches.md)) |

## What every computer needs

- A 64-bit (x86-64) CPU. One with the x86-64-v3 instructions gets Nova's kernel, `linux-nova`; an older one Arch's `linux`.
- UEFI with Secure Boot off: the installer stick starts no other way, as its boot loader is not signed, and the installer checks both again before its first question.
- A disk of 64 GiB or more, which Nova takes whole.

## What the installer picks

| Your computer has | Nova installs |
|---|---|
| an Intel or AMD CPU | its microcode |
| Intel graphics | `intel-media-driver`, `vulkan-intel` |
| AMD graphics | `vulkan-radeon` |
| NVIDIA graphics, GTX 16 / RTX 20 series and newer | NVIDIA's open modules for both kernels, `nvidia-utils`, and video decoding |
| older NVIDIA graphics | `vulkan-nouveau`, on the open nouveau driver |
| a fingerprint reader Nova can drive | `fprintd`, and the offer to enroll a finger |
| an Intel MIPI camera (IPU6, IPU7) | `libcamera` and its PipeWire plugin |

Every computer also gets `linux-firmware`, recent laptops' sound firmware, and `linux-lts` as the fallback kernel. A 32-bit Vulkan driver for the same graphics comes with Steam.

### Two graphics cards

The desktop runs on the card that drives the screen, usually the integrated one, and the NVIDIA card is used for what asks for it. `nova power run <program>` starts one program on it, and a game whose desktop entry asks for it starts there when opened from the menu or the App Center. On a laptop whose second card is AMD's or an Intel Arc (a Framework 16's), the same two go to it through Mesa (`DRI_PRIME=1`); a desktop's screens are on its card already. ([Power](power.md#the-discrete-gpu) has the rest.)

Some laptops wire their external ports (HDMI, USB-C, Thunderbolt) to the second card. A monitor there works as on any port: the desktop drives both cards' screens. Where a model's profile keeps the desktop on the integrated card alone, to let the second one sleep or leave the bus (the ThinkPad P1 Gen 4i's), the desktop still takes the second card when a monitor is on it as you log in, for itself and not for apps; one plugged in later asks you to log out and back in. A fullscreen window on the second card's monitor is drawn by the desktop rather than sent to that card as it is, which showed wrong colours.

### A cellular modem

ModemManager comes with every install and unlocks the modems it knows. A modem that needs its maker's own unlock script (some Lenovo ones) is named by `nova doctor`; put the script in `/etc/ModemManager/fcc-unlock.d`. After that it is Mobile Data in the bar and in Settings.

## What a laptop gets

- **Power modes**: plugged in and on battery each have their own. Plugged in it is full power unless you pick another; every unplug starts in Power Saver. A computer without a battery always runs at full power.
- **A charge limit**, where the battery has one Linux can set, read back after it is set ([below](#the-charge-limit)).
- **Sleep that lasts**: a closed lid suspends, and after two hours asleep on battery the computer hibernates, so a weekend in a bag does not drain it.
- **Settings → Battery**: the battery's measured runtime and health; two batteries (a ThinkPad's, one inside and one that comes out) count as one, as on the bar.
- **The microphone's mute light**, the laptop's or the sound chip's (an HP's), lights while the microphone is muted, by its key, the bar, Settings or an app alike.
- **The keyboard light** goes out while the screen is locked and comes back as it was, and its keys step it where the firmware leaves them to the system: any maker's light, the laptop's own before a USB keyboard's.
- **An undervolt** for Intel CPUs whose firmware allows one ([power](power.md#undervolting)).
- **A sleeping NVIDIA card**: most RTX 30 series and newer sleep by themselves while unused; where NVIDIA's driver leaves that off (GTX 16, RTX 20, some newer laptops), `nova doctor` warns and gives the line that allows it.

### The charge limit

`nova battery limit` and Settings → Battery set it through the kernel's driver for the laptop, offer only what that driver takes, and read each change back. It is put back at every start, as some firmware forgets it (ASUS's driver sets it to 100% each time it loads).

| Laptops | The limit |
|---|---|
| Lenovo ThinkPad, ASUS, Huawei, Samsung Galaxy Book, MSI, System76, Fujitsu, TUXEDO | a percentage from 50%; where the battery also has a start, charging starts again 5% below (10% on an MSI, where the two move together). A value the firmware refuses is said so, and not kept |
| Dell | from 55%, in the battery's Custom charge mode, which a limit turns on; off is Standard again, and a mode chosen in the firmware setup (Adaptive, say) is left as it is |
| LG gram, Toshiba and Dynabook | 80%, or none |
| Lenovo IdeaPad, Yoga and Legion, Acer, older Samsung | the firmware's own fixed limit, on or off |
| Framework | the firmware setup's charge limit: Linux's (`cros_charge-control`) stands back where the firmware has one of its own, and elsewhere is a percentage from 50% |
| HP, Microsoft Surface | none Linux can set; their firmware setup has one (HP's Battery Health Manager, the Surface's Battery Limit) |

Where there is none, Settings shows no charge limit.

## Displays

Plug a display in and it works, on any graphics: Intel, AMD or NVIDIA, on a USB-C or Thunderbolt port, HDMI, DisplayPort or a dock.

- **At its best:** its own resolution at the best refresh rate it has there (a 100 Hz monitor at 100 Hz, not at the 60 Hz it names first), and at a scale for its size, one of those Settings → Displays offers: about 110 pixels to the inch on a desk's display (a 27" 1440p one at 1, a 27" 4K one at 1.5, a 32" 4K one at 1.25), 136 on one under 18". A display that says no size of its own (a projector), or a TV's (60 cm tall or more, a 50" one), is scaled to show 1080 lines or more (a 4K TV at 2); a wide desk display is a desk display, whatever its diagonal (a 57" 7680x2160 one at 1.25). The laptop's own panel keeps its hardware profile's scale; where no profile names it, it gets one for its size the same way, at 136 to the inch (a 14" 2880x1800 panel at 1.6).
- **The same each time:** the first time a display is plugged in, it lights at its first mode and switches a moment later; Nova remembers what it worked out, so from then on, and at each login, it lights at its best at once. Switched off and on again in the bar's Display menu, it comes back the same, or as Settings → Displays keeps it.
- **Variable refresh** (FreeSync, Adaptive-Sync), on a display that has it, for a fullscreen game or video that says what it shows: its frames come as they are drawn, without tearing or stutter. The desktop and other windows keep the display's fixed rate, as some displays flicker when it changes.
- **The desktop comes with it:** the bar, notifications, the volume and brightness pop-up and the background.
- **Your windows follow it:** unplug a display and its workspaces, with their windows, move to the one left; plug it back in, on any port or dock, and they go back to it, with the workspace it showed in view. A workspace you moved yourself in between stays where you put it, and another display plugged into that port in between (a projector on the desk monitor's cable) does not take them.
- **The laptop's display, or the monitor only:** with a monitor plugged in, the laptop's own display stays on beside it, the desktop across both (Settings → Displays → When a monitor is plugged in, on the built-in display: Use both, the default). Monitor only makes the monitor the one screen: as it lights, the laptop's display turns off and every workspace and window moves to the monitor, at its best mode; unplugged, the laptop's display comes back with all of them. Logging in, waking or opening the lid with the monitor plugged in leaves it so; a shut lid on a dock is the same in both. The laptop's display goes off only for a monitor that says it has lit (one still starting up, switched off in the bar's Display menu, or mirroring it does not count), and comes back by itself as soon as none does, for the lock and the login screen too; under the lock it is one of the lock's screens, dark again after the lock's time. A monitor can say it has lit and still show nothing: a TV on standby, a monitor switched off at its button that still says it is plugged in, a connection that failed. Super+Ctrl+Delete then lights the laptop's display, until a monitor is plugged in or out or the setting changes, and pressed again turns it back off. Mirroring (Super+Ctrl+Alt+Delete) lights the laptop's display at once for the monitor to show, and wins while it is on; stopped, the monitor is the one screen again. `nova monitor plugged-in [both | monitor-only]` sets it from a terminal.
- **Arranged once for each desk:** the arrangement you make in Settings → Displays is kept for the displays on at the time, and they go back to it whenever those same displays are on again, as a Mac does: one arrangement at the desk, another at the office, the laptop alone on the road. A display given another scale, resolution or rotation since stays against the one you put it next to, neither covering it nor apart from it, and the displays you put next to it stay against it. No display is ever shown over another, at any step: as one is plugged in, switched on, rescaled or the lid opens, one that would cover another goes beside the others (the laptop's panel stays where it was; of two others, the same one stays each time, whichever was plugged in first), and then where its arrangement has it. Settings → Displays, while open, follows the displays as they come, go, move or change scale.
- **What you set wins:** Settings → Displays, or a rule of yours for the display in `~/.config/hypr/monitors.lua`, is used instead. A scale set with the keys (Super+slash, Super+Alt+slash) or the bar's Display menu is for that display alone, kept in Settings → Displays; the others keep theirs. A catch-all of yours in that file is used as you wrote it, with only its `mode = "preferred"` and `scale = "auto"` worked out as above: with `mode = "highrr"` a display keeps that mode and still gets a scale for its size, and with `scale = 1` it keeps that scale.

## A sharp display

- Wayland apps draw at each display's scale (Settings → Displays).
- Text is fitted to each display's own pixels (slight hinting, grey smoothing), so it is crisp on a monitor at scale 1 as well as on a HiDPI panel. Nova's bar, panels, lock and login screens draw their text the same way as the apps. Subpixel smoothing, which tints the edges of letters, stays off: it is wrong for OLED monitors, some others and any monitor turned on its side, and the font settings are one for every display.
- X11 apps (some JetBrains IDEs, older Flatpaks) scale by one whole number for all displays, the largest display's rounded up; Nova passes it to GTK, Qt, Electron and Java apps. On a display of a lower scale Nova's Hyprland shrinks them, so they are the same size everywhere, a little softer, never blurry and large.
- `hl.env("NOVA_X11_SCALE", "1")` in `~/.config/hypr/monitors.lua` sets the scale yourself. A `GDK_SCALE` you set turns all this off.

## A monitor's brightness

The brightness keys set a monitor's own brightness, as its buttons do, over DDC/CI, which most monitors have. That works on Intel's, AMD's and NVIDIA's graphics, and through docks and most hubs that carry more than one display. The level shows at once; the monitor takes it a moment later, and a held key sets the last level, not every step. A monitor that has DDC/CI turned off in its menu, or none, shows "Set on the display itself". One that has answered before is given a second try when a command fails, as one sometimes does on a busy connection, and shows it only when the next try fails too, as when it stops answering for five seconds. The ddcutil package lets the person at the computer reach monitors this way and loads the kernel's driver for it (i2c-dev); Nova finds a monitor's connection from the kernel's link for its connector, and asks ddcutil where there is no link, as with NVIDIA's driver.

## Keyboards and mice

- **Their settings apps in the browser**: a keyboard or mouse whose settings app is a web page (NuPhy, VIA, Keychron, Wooting, ZSA) reaches it from Chrome, on a cable or a dongle, and so does its firmware update. As on Windows and macOS, the device's settings channel is open to the programs you run. That is any USB or Bluetooth device's channel that its own words call the maker's alone, not only a keyboard's or a mouse's: a headset's, a dock's or a stream controller's too, where it has one, and with it their firmware updates. What the device says carries your typing, pointing or touch stays closed, and so does every device on a laptop's I2C or SPI bus, such as its touchpad, and every device the kernel has a driver of its own for, such as a Wacom tablet. Two costs come with it, as there: a program of yours can rewrite the keyboard's keys and firmware, and some keyboards also send your keys on the settings channel, where programs of yours can read them: a Wooting, a ZSA (any program can pair it), and a VIA keyboard whose firmware predates QMK's mid-2025 fix. A device that sends its settings and its keys on one channel stays closed, so its app cannot reach it. Firefox has no WebHID.

## Docks and Thunderbolt

A Thunderbolt or USB4 dock, drive or graphics enclosure gets its PCIe connection as it is plugged in, the locked screen included, where the computer's IOMMU keeps the device to the memory its driver gives it (`iommu_dma_protection` is 1, as on recent AMD laptops and most recent Intel ones): the kernel's own rule for that case, and what Windows does with Kernel DMA Protection. Elsewhere the device gets no PCIe until it is authorised: where the firmware runs Thunderbolt, by the firmware's own security setting ("no security" lets it through), and where the kernel does, as on AMD, not at all. A USB-C dock that carries only USB and a display needs neither. To have no Thunderbolt device let through, mask the rule: `sudo ln -s /dev/null /etc/udev/rules.d/70-nova-thunderbolt.rules`.

- **Two or more displays on one cable** (a dock's DisplayPort hub, daisy-chained displays: DisplayPort MST) each come up as a display of their own, with new names (`DP-5`, `DP-6`) at each plug. Nova knows them by make, model and serial, so their settings, arrangement and workspaces follow them. The exception is a display that gives no serial number beside another of the same model, on one cable or not: Nova can tell it apart only by its connector, so on a dock, whose connectors are named anew at each plug, its settings, arrangement, workspaces and remembered mode do not follow it. And two of a model that give no serial are one display to Nova until both are plugged in: one switched off in the bar's Display menu while it is the only one keeps the other dark when that one is plugged in, until it is switched on there too. The cable carries only so much: where two fast displays do not both fit at their best refresh rate, the second comes up at the next one that fits, at worst its own 60 Hz.
- **A USB-C display that charges the laptop** is a USB-C charger like any other: plugged in for the power mode and for what a closed lid does plugged in (on the P1 Gen 4i the battery's power mode holds, as for every USB-C charger: [Power](power.md)). With the lid shut it keeps the computer running on it, as any display does.

## Tuned devices

A model gets a hardware profile once someone who has it measures what it needs, or, marked as not yet tried, from its maker's specifications and others' reports. Today:

| Model | What it adds |
|---|---|
| Lenovo ThinkPad P1 Gen 4i | the power governor (CPU limits and fans to the load, the discrete GPU off the bus on battery and asleep while unused plugged in), the GPU switch in Settings, its speaker tuning, and every release is tried on it before it is out |
| Lenovo ThinkPad X13 Gen 4 (AMD) | the fingerprint reader's package and the panel at 1.25; not yet tried on one |

The engineering notes for each, with what was measured or found and why, are in [the P1's notes](hardware/thinkpad-p1-gen4i.md) and [the X13's](hardware/thinkpad-x13-gen4-amd.md).

## Hardware profiles

A profile is Nova's data for one model, matched by what the firmware reports. Profiles are folders by maker, series and model, so what a maker's or a series' models share is written once. A profile can hold packages the installer adds and updates keep, settings copied into `/etc` (and removed again when a release drops them), Hyprland settings, and the session's environment. A portable Nova takes no profile.

A computer Nova has no profile for, such as a desktop built from parts, can have one of its owner's in `/etc/nova/hardware/`, which Nova reads the same way and never changes. [How profiles work, and how to make one](hardware/README.md).

A fault of one computer is never fixed in a profile, and a model's setting is never a patch.

## What your computer has

- **`nova doctor`** names the computer's profile ("the generic setup" when there is none), lists its patches, and checks each graphics card and its driver, Wi-Fi, sound, a camera, missing firmware, Secure Boot and sleep (whether the computer can hibernate, and whether its last sleep went deep enough to save the battery), saying what to install or where to look.
- **It also reads what the kernel logged this boot of a part failing**, so you hear of a fault before you go looking for it: a graphics card that hung and was reset (AMD, Intel, NVIDIA's own driver), Wi-Fi firmware that crashed (Intel, Qualcomm, MediaTek), a Bluetooth controller that crashed or stopped answering, an SSD that stopped answering, a USB device that failed to start, an Intel processor slowed for heat (an AMD one logs nothing of it), machine checks, and signs of bad memory: errors the memory reported, and crashes at three or more different places in programs within a day ([the memory patch](patches.md#the-memory-patch)). Each names the device, how often it happened and what to try. One hang of a graphics card or an SSD, or one machine check or memory error, is enough to warn, but a one-off of the rest says nothing: Wi-Fi and Bluetooth have to crash twice, a USB port fail twice and the heat come three times, and what Wi-Fi, Bluetooth and USB log as the computer goes to sleep and wakes is left out.
- **Settings → About** shows the model, processor, memory and storage.
- **Settings → Performance** and **Battery** show only what the computer has.
