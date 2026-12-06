# A made-up computer for nova-sleep, the system-sleep hook, and for
# `nova sleep report` reading what it wrote: /sys and /proc of a ThinkPad,
# and the hook's entry, which it writes to a file there in place of the
# journal (NOVA_SLEEP_JOURNAL), stamped as the journal stamps it, with the
# time in $SCRATCH/now (µs), boot "b1" and root's uid, and added to
# $JOURNAL in journalctl's export format.

# The hook as cargo builds it, which the files that load this build once,
# from setup_file (build_hook).
nova_sleep=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-sleep

build_hook() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-sleep)
  fi
}

fake_computer() {
  [[ -x $nova_sleep ]] || needs "cargo, to build nova-sleep"
  export NOVA_SYS=$SCRATCH/sys NOVA_PROC=$SCRATCH/proc NOVA_RUN=$SCRATCH/run/nova/sleep
  export JOURNAL=$SCRATCH/journal nova_sleep
  mkdir -p "$SCRATCH/bin"
  echo 1796252400000000 >"$SCRATCH/now"
  # $hook: the hook, its entry stamped and added to the journal.
  hook=$SCRATCH/bin/nova-sleep
  cat >"$hook" <<'STUB'
#!/bin/bash
/usr/bin/rm -f "$SCRATCH/entry"
NOVA_SLEEP_JOURNAL=$SCRATCH/entry "$nova_sleep" "$@"
status=$?
if [[ -s $SCRATCH/entry ]]; then
  { echo "__REALTIME_TIMESTAMP=$(/usr/bin/cat "$SCRATCH/now")"; echo "_BOOT_ID=b1"; echo "_UID=0"; /usr/bin/cat "$SCRATCH/entry"; } >>"$JOURNAL"
fi
exit "$status"
STUB
  chmod +x "$hook"
  computer
}

put() { # file value
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >"$1"
}

# <link> as sysfs has it: a link to the device's own folder under
# devices/, which <real> names. Every /sys/bus/*/devices/* and
# /sys/class/*/* is one, so what reads them is tried as on a computer.
node() { # link real
  mkdir -p "$NOVA_SYS/$2" "$(dirname "$NOVA_SYS/$1")"
  ln -s "$NOVA_SYS/$2" "$NOVA_SYS/$1"
}

# A ThinkPad as the hook sees it: on battery (its charger offline, the
# battery discharging), the lid shut, the panel the only display, the
# keyboard, a USB receiver and an I2C touchpad able to wake it, an NVIDIA
# card asleep.
computer() {
  local sys=$NOVA_SYS proc=$NOVA_PROC
  local pci=devices/pci0000:00 acpi=devices/LNXSYSTM:00/LNXSYBUS:00
  node class/power_supply/BAT0 "$acpi/PNP0C0A:00/power_supply/BAT0"
  node class/power_supply/hidpp_battery_0 "$pci/0000:00:14.0/usb3/3-1/3-1:1.2/0003:046D:4082.0005/power_supply/hidpp_battery_0"
  node class/power_supply/AC "$acpi/ACPI0003:00/power_supply/AC"
  node class/drm/card1-eDP-1 "$pci/0000:00:02.0/drm/card1/card1-eDP-1"
  node class/drm/card1-DP-1 "$pci/0000:00:02.0/drm/card1/card1-DP-1"
  node class/input/input1 "$acpi/PNP0C0D:00/input/input1"
  node bus/serio/devices/serio0 devices/platform/i8042/serio0
  node bus/serio/devices/serio1 devices/platform/i8042/serio1
  node bus/usb/devices/usb3 "$pci/0000:00:14.0/usb3"
  node bus/usb/devices/3-1 "$pci/0000:00:14.0/usb3/3-1"
  node bus/i2c/devices/i2c-ELAN067A:00 "$pci/0000:00:15.0/i2c_designware.0/i2c-0/i2c-ELAN067A:00"
  node bus/i2c/devices/i2c-SENSOR:00 "$pci/0000:00:15.1/i2c_designware.1/i2c-1/i2c-SENSOR:00"
  node bus/pci/devices/0000:00:02.0 "$pci/0000:00:02.0"
  node bus/pci/devices/0000:01:00.0 "$pci/0000:00:01.0/0000:01:00.0"
  node class/wakeup/wakeup46 devices/platform/i8042/serio0/wakeup/wakeup46
  node class/wakeup/wakeup59 "$pci/0000:00:14.0/usb3/3-1/wakeup/wakeup59"
  node class/wakeup/wakeup34 "$acpi/ACPI0003:00/power_supply/AC/wakeup34"
  put "$sys/power/mem_sleep" '[s2idle]'
  put "$sys/power/pm_debug_messages" 0
  put "$sys/power/suspend_stats/total_hw_sleep" 0
  put "$sys/power/suspend_stats/last_hw_sleep" 0
  put "$sys/power/suspend_stats/fail" 0
  put "$sys/module/intel_pmc_core/parameters/warn_on_s0ix_failures" N
  put "$sys/class/power_supply/BAT0/type" Battery
  put "$sys/class/power_supply/BAT0/energy_now" 80000000
  put "$sys/class/power_supply/BAT0/energy_full" 90000000
  put "$sys/class/power_supply/BAT0/capacity" 89
  put "$sys/class/power_supply/BAT0/status" Discharging
  put "$sys/class/power_supply/AC/type" Mains
  put "$sys/class/power_supply/AC/online" 0
  # A mouse's battery is the mouse's.
  put "$sys/class/power_supply/hidpp_battery_0/type" Battery
  put "$sys/class/power_supply/hidpp_battery_0/scope" Device
  put "$sys/class/power_supply/hidpp_battery_0/energy_now" 1000
  put "$sys/class/power_supply/hidpp_battery_0/energy_full" 2000
  put "$sys/devices/system/cpu/cpuidle/low_power_idle_system_residency_us" 1000
  put "$sys/devices/system/cpu/cpuidle/low_power_idle_cpu_residency_us" 2000
  put "$sys/firmware/acpi/interrupts/sci" '    5000'
  put "$proc/acpi/button/lid/LID/state" 'state:      closed'
  put "$sys/class/drm/card1-eDP-1/status" connected
  put "$sys/class/drm/card1-eDP-1/enabled" enabled
  put "$sys/class/drm/card1-DP-1/status" disconnected
  put "$sys/class/drm/card1-DP-1/enabled" disabled
  put "$sys/$acpi/PNP0C0D:00/power/wakeup" enabled
  put "$sys/class/input/input1/name" 'Lid Switch'
  ln -s "$sys/$acpi/PNP0C0D:00" "$sys/class/input/input1/device"
  put "$sys/bus/serio/devices/serio0/power/wakeup" enabled
  put "$sys/bus/serio/devices/serio0/input/input3/name" 'AT Translated Set 2 keyboard'
  put "$sys/bus/serio/devices/serio1/power/wakeup" disabled
  put "$sys/bus/usb/devices/3-1/power/wakeup" enabled
  put "$sys/bus/usb/devices/3-1/product" 'USB Receiver'
  put "$sys/bus/usb/devices/usb3/power/wakeup" disabled
  put "$sys/bus/i2c/devices/i2c-ELAN067A:00/power/wakeup" enabled
  put "$sys/bus/i2c/devices/i2c-ELAN067A:00/0018:04F3:3197.0008/input/input33/name" 'ELAN067A:00 04F3:3197 Mouse'
  put "$sys/bus/i2c/devices/i2c-ELAN067A:00/0018:04F3:3197.0008/input/input35/name" 'ELAN067A:00 04F3:3197 Touchpad'
  mkdir -p "$sys/bus/i2c/drivers/i2c_hid_acpi" "$sys/bus/i2c/drivers/a-sensor"
  ln -s "$sys/bus/i2c/drivers/i2c_hid_acpi" "$sys/bus/i2c/devices/i2c-ELAN067A:00/driver"
  # A wake-up the hook has no business with.
  put "$sys/bus/i2c/devices/i2c-SENSOR:00/power/wakeup" enabled
  ln -s "$sys/bus/i2c/drivers/a-sensor" "$sys/bus/i2c/devices/i2c-SENSOR:00/driver"
  put "$sys/class/wakeup/wakeup46/name" serio0
  put "$sys/class/wakeup/wakeup46/event_count" 100
  ln -s "$sys/devices/platform/i8042/serio0" "$sys/class/wakeup/wakeup46/device"
  put "$sys/class/wakeup/wakeup59/name" 3-1
  put "$sys/class/wakeup/wakeup59/event_count" 2
  ln -s "$sys/$pci/0000:00:14.0/usb3/3-1" "$sys/class/wakeup/wakeup59/device"
  put "$sys/class/wakeup/wakeup34/name" AC
  put "$sys/class/wakeup/wakeup34/event_count" 7
  put "$sys/bus/pci/devices/0000:00:02.0/class" 0x030000
  put "$sys/bus/pci/devices/0000:00:02.0/boot_vga" 1
  put "$sys/bus/pci/devices/0000:01:00.0/class" 0x030000
  put "$sys/bus/pci/devices/0000:01:00.0/boot_vga" 0
  put "$sys/bus/pci/devices/0000:01:00.0/power/runtime_status" suspended
  mkdir -p "$sys/bus/pci/drivers/nvidia"
  ln -s "$sys/bus/pci/drivers/nvidia" "$sys/bus/pci/devices/0000:01:00.0/driver"
  put "$sys/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement" 0
  put "$proc/interrupts" '            CPU0       CPU1
   1:          0       1420  IR-IO-APIC    1-edge      i8042
   9:         12      90000  IR-IO-APIC    9-fasteoi   acpi
 156:          0          0  IR-PCI-MSI-0000:00:14.0    0-edge      xhci_hcd'
}
