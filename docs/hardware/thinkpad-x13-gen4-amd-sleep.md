# ThinkPad X13 Gen 4 (AMD): sleep

What is known of sleep on the X13 Gen 4 with a Ryzen 7040 ("Phoenix", family 19h, model 74h or 78h; machine types 21J3 and 21J4), gathered before one is in Nova's hands, and how to measure it once it is. It goes with [the X13's own page](thinkpad-x13-gen4-amd.md), which has the machine and its profile. **Nothing here has been tried on an X13.** [Sources](#sources) lists where each fact comes from.

## At a glance

- **Its only sleep is s2idle** (Modern Standby): the processor's deep sleep, which AMD calls s0i3 or hardware sleep, is reached only when every device is down. There is no S3 to fall back on.
- **How deep each sleep went** is counted by `amd_pmc`, in `/sys/power/suspend_stats`. `nova sleep report` shows it for every sleep, with what it cost the battery an hour and what woke it. AMD's own tool expects more than 90% of any sleep of a minute or more in hardware sleep.
- **No kernel parameter is needed** by what is known; several are harmful ([below](#kernel-parameters)).
- **Update the firmware first**: the BIOS, and with it the SMU's firmware, which one range of versions makes hang on resume ([below](#firmware)).
- **The Wi-Fi:** the Qualcomm card's driver suspends it on this model the way that works (the kernel's own list); an old firmware for it wakes the computer by itself ([below](#wi-fi)).
- **With the lid shut**, Nova's sleep hook keeps the keyboard, the touchpad and USB devices from waking it, as on every Nova laptop ([Power and battery](../power.md#sleep)).

## What AMD's own checks look for

AMD's `amd-s2idle test` (the `amd-debug-tools` package, which took over from the kernel's `amd_s2idle.py` script) checks a list of things before it suspends the computer to see how deep it goes. The ones that bear on this machine, and where Nova stands:

| Check | Why | Nova |
|---|---|---|
| `/sys/power/mem_sleep` says `[s2idle]`, and the boot line has no `mem_sleep_default=deep` | the only sleep that works | so by itself, the only one offered |
| the firmware's FADT has its low-power S0 bit (the kernel says "Low-power S0 idle used by default for system suspend") | without it the kernel will not use s2idle | the firmware's |
| the LPS0 _DSM is used (`acpi.sleep_no_lps0` is N) | it tells the firmware the computer sleeps | the kernel's default |
| `amd_pmc` is bound, and answers with the SMU's program and firmware version | it counts the hardware sleep and asks the SMU for it | built into Arch's kernel |
| `amdgpu` is bound and its firmware loaded; `amdgpu.ppfeaturemask` is not changed (0xfff7bfff) | the GPU has to go down too | the kernel's default |
| `pinctrl_amd` is loaded and every GPIO interrupt is served | an interrupt nobody serves keeps it awake: most often an I2C touchpad without `i2c_hid_acpi` | the kernel's default |
| the NVMe drive has ACPI's StorageD3Enable (kernels before 6.10) | else it is not put in D3 | Arch's kernel is newer |
| ASPM's policy is `default`, and no `pcie_aspm=off` | PCIe devices must reach their low states | the kernel's default |
| SMT on, and no core limit | cores must reach the right state | the kernel's default |
| `xhci_hcd`, `thunderbolt` (USB4) bound, `pciehp` loaded | the USB4 ports' devices must go down | the kernel's default |
| the kernel is not tainted | an out-of-tree module makes the result unreliable | nothing out of tree on an AMD laptop |

What it does *not* flag on this model: the IRQ1 firmware bug (Ryzen 5000, where `amd_pmc` turns off the keyboard's wake by itself), and the HPET timer workaround (family 19h model 50h). `amd_pmc`'s quirk list has ThinkPads of the Ryzen 4000 and 5000 years, not this one.

## Firmware

Record these once, and after each update:

```sh
cat /sys/class/dmi/id/bios_version /sys/class/dmi/id/ec_firmware_release
cat /sys/bus/platform/drivers/amd_pmc/*/smu_fw_version    # the SMU's firmware (PMFW)
journalctl -k -b | grep -E 'ath11k_pci.*fw_build_id|mt7921e.*(WM|HW/SW) Firmware'
```

- **The SMU's firmware from 76.18.0 to 76.60.0** on a Phoenix may hang as it resumes, by AMD's tool: newer firmware fixes it, and `pcie_port_pm=off` on the boot line is the stopgap where none is offered yet. Lenovo ships the SMU's firmware inside the BIOS, so the BIOS update is the fix (Settings → Software Update, or `fwupdmgr update`).
- A BIOS update is also where Lenovo's fixes to the embedded controller come, which decides what wakes the computer (the charger, the lid, the battery's news).

## Wi-Fi

- **Qualcomm NFA725A (WCN6855, `ath11k_pci`):** the driver suspends it in its Wake-on-WLAN mode on the Lenovo models where its usual way failed, and 21J3 and 21J4 are on that list (`ath11k_pm_quirk_table`), so nothing is needed from Nova. Its firmware has to be new enough: a build whose last number is below 37 (other than 23) has the card raise a GPIO line as the embedded controller wakes the computer for anything (the lid shut after it slept, the charger unplugged, the battery's level), and the kernel then wakes fully instead of sleeping on. `linux-firmware` carries the fixed one (`…3.6510.23`); the `fw_build_id` in the kernel's log says which is loaded.
- **MediaTek RZ616 (MT7922, `mt7921e`):** nothing in AMD's tool or the kernel's quirk lists for it.
- Neither card wakes the computer for the network unless Wake-on-WLAN is set, which Nova does not.

## Kernel parameters

**Needed:** none, by what is known.

**Only if a problem shows:**

- `acpi.ec_no_wakeup=1`, if plugging or unplugging the charger wakes it (a patch proposed it for this model in 2024 and was not merged). It keeps the embedded controller from waking the computer at all; check that opening the lid still does.
- `pcie_port_pm=off`, only with an SMU firmware in the range above that hangs on resume, until a BIOS update.

**Harmful**, as AMD's tool fails a sleep for each:

- `mem_sleep_default=deep`: there is no S3.
- `pcie_aspm=off`, or an ASPM policy other than `default`.
- `acpi.sleep_no_lps0=1`.
- `nosmt`, `maxcpus=`, `nr_cpus=` below the processor's count.
- `amdgpu.ppfeaturemask=` other than the default.
- `rtc_cmos.use_acpi_alarm=0`: the kernel uses the ACPI alarm on AMD by itself, and suspend-then-hibernate's timer needs it to wake the computer to hibernate.

## Measuring it

On the machine, after the firmware update:

1. In the evening, charged and unplugged, the lid closed for the night.
2. In the morning, `nova sleep report`. A good night: the suspend half more than 90% in deep sleep, under 1% of the battery an hour, woken by the lid opening; after two hours it hibernated.
3. If deep sleep was low, `sudo nova power doctor` right away: it lists what `amd_pmc`'s table says kept each part of the chip from sleeping (`smu_fw_info`), longest first. `amd-s2idle test` (in the AUR as `amd-debug-tools`) runs its own checks and short sleeps, and its report names the failure.
4. Asleep with the lid shut, plug the charger in and out: `nova sleep report` then says whether the charger woke it.

## Sources

- AMD, [amd-debug-tools](https://github.com/superm1/amd-debug-tools) at f0b24b09 (2026-11-30): `src/amd_debug/prereq/` (`system.py` the sleep mode, `acpi.py` the FADT and LPS0, `amd_platform.py` `amd_pmc`, the HPET workaround and the SMU range for `pcie_port_pm`, `amd_gpu.py`, `amd_storage.py` the NVMe, USB and WCN6855 checks, `devices.py` ASPM and I2C HID) and `src/amd_debug/failures.py`, each failure's explanation and the 90% expectation.
- Linux, [`drivers/platform/x86/amd/pmc/pmc.c`](https://github.com/torvalds/linux/blob/master/drivers/platform/x86/amd/pmc/pmc.c) and [`pmc-quirks.c`](https://github.com/torvalds/linux/blob/master/drivers/platform/x86/amd/pmc/pmc-quirks.c): the IRQ1 workaround is Cezanne's, and the quirk list.
- Linux, [`drivers/net/wireless/ath/ath11k/core.c`](https://github.com/torvalds/linux/blob/master/drivers/net/wireless/ath/ath11k/core.c), `ath11k_pm_quirk_table`: 21J3 and 21J4.
- Linux, [`drivers/acpi/ec.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec.c): `ec_no_wakeup` and the models it is on by itself (this one is not).
- linux-firmware, [commit c7a57ef6](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/commit/?id=c7a57ef688f7d99d8338a5d8edddc8836ff0e6de): WCN6855 firmware that no longer raises the GPIO.
- systemd, [issue 24279](https://github.com/systemd/systemd/issues/24279): the RTC's alarm through HPET waking AMD laptops wrongly.
- The X13's own page, [Sources](thinkpad-x13-gen4-amd.md#sources): the EC patch (David Bauer, 2024) and drm/amd issue 3147 (drain with a USB-C device plugged in).
