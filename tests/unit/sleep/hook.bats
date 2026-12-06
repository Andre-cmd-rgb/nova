#!/usr/bin/env bats

# nova-sleep, the system-sleep hook, against a made-up /sys and /proc: what it
# writes in the journal before and after a sleep (to a file the test reads,
# NOVA_SLEEP_JOURNAL), the wake-ups it turns off while the lid is shut and
# puts back, and the kernel's messages it turns on for the sleep alone. What
# each test expects is what the bash version of the hook wrote (but for the
# charger, which that one asked systemd-ac-power). Its Rust tests (cargo
# test) try its parts one by one: the journal's protocol, the charger as
# systemd-ac-power decides it, a device's label, the test seams.

load ../test_helper
load fake-computer

setup_file() { build_hook; }

setup() {
  setup_scratch
  fake_computer
}

teardown() { teardown_scratch; }

# Field <name> of entry <n> (1 the first) in the journal.
field() { # n name
  awk -v n="$1" -v name="$2" 'BEGIN { RS = ""; FS = "\n" }
    NR == n { for (i = 1; i <= NF; i++) if (index($i, name "=") == 1) { print substr($i, length(name) + 2); exit } }' "$JOURNAL"
}

wake() { cat "$NOVA_SYS/$1/power/wakeup"; }

@test "before: an entry with the battery of the computer's own, the counters, the sleep and the card" {
  SYSTEMD_SLEEP_ACTION=suspend run "$hook" pre suspend-then-hibernate
  [ "$status" -eq 0 ]
  [ "$(field 1 SYSLOG_IDENTIFIER)" = nova-sleep ]
  [ "$(field 1 MESSAGE)" = 'Going to sleep (suspend), battery 89%' ]
  [ "$(field 1 NOVA_SLEEP_PHASE)" = pre ]
  [ "$(field 1 NOVA_SLEEP_OPERATION)" = suspend-then-hibernate ]
  [ "$(field 1 NOVA_SLEEP_ACTION)" = suspend ]
  [ "$(field 1 NOVA_SLEEP_MODE)" = s2idle ]
  [ "$(field 1 NOVA_SLEEP_AC)" = no ]
  [ "$(field 1 NOVA_SLEEP_ENERGY)" = 80000000 ]
  [ "$(field 1 NOVA_SLEEP_ENERGY_FULL)" = 90000000 ]
  [ "$(field 1 NOVA_SLEEP_PERCENT)" = 89 ]
  [ "$(field 1 NOVA_SLEEP_S0IX_US)" = 1000 ]
  [ "$(field 1 NOVA_SLEEP_PC10_US)" = 2000 ]
  [ "$(field 1 NOVA_SLEEP_SCI)" = 5000 ]
  [ "$(field 1 NOVA_SLEEP_LID)" = closed ]
  [ "$(field 1 NOVA_SLEEP_DISPLAYS)" = 0 ]
  [ "$(field 1 NOVA_SLEEP_DGPU)" = '0000:01:00.0 nvidia suspended' ]
  [ "$(field 1 NOVA_SLEEP_NVIDIA_S0IX)" = 0 ]
}

@test "on its charger as systemd-ac-power says it: a charger online, a full battery; not a USB-C port that powers a phone" {
  put "$NOVA_SYS/class/power_supply/AC/online" 1
  "$hook" pre suspend
  [ "$(field 1 NOVA_SLEEP_AC)" = yes ]
  put "$NOVA_SYS/class/power_supply/AC/online" 0
  put "$NOVA_SYS/class/power_supply/BAT0/status" Full
  "$hook" pre suspend
  [ "$(field 2 NOVA_SLEEP_AC)" = yes ]
  put "$NOVA_SYS/class/power_supply/BAT0/status" Discharging
  # The laptop powers a phone through a Type-C port: that supply is online,
  # and no charger.
  node class/power_supply/ucsi-source-psy-USBC000:001 devices/platform/USBC000:00/power_supply/ucsi-source-psy-USBC000:001
  node class/typec/port0 devices/platform/USBC000:00/typec/port0
  put "$NOVA_SYS/devices/platform/USBC000:00/uevent" ''
  put "$NOVA_SYS/class/power_supply/ucsi-source-psy-USBC000:001/type" USB
  put "$NOVA_SYS/class/power_supply/ucsi-source-psy-USBC000:001/online" 1
  put "$NOVA_SYS/class/typec/port0/power_role" 'sink [source]'
  "$hook" pre suspend
  [ "$(field 3 NOVA_SLEEP_AC)" = no ]
  # The same port taking power in is a charger.
  put "$NOVA_SYS/class/typec/port0/power_role" '[sink] source'
  "$hook" pre suspend
  [ "$(field 4 NOVA_SLEEP_AC)" = yes ]
}

@test "it starts no program: with none to be found, the entry is whole" {
  local entry=$SCRATCH/entry
  PATH=$SCRATCH/nothing NOVA_SLEEP_JOURNAL=$entry "$nova_sleep" pre suspend
  /usr/bin/grep -qx 'MESSAGE=Going to sleep (suspend), battery 89%' "$entry"
  /usr/bin/grep -qx 'SYSLOG_IDENTIFIER=nova-sleep' "$entry"
  /usr/bin/grep -qx 'PRIORITY=6' "$entry"
  /usr/bin/grep -qx 'NOVA_SLEEP_AC=no' "$entry"
  /usr/bin/grep -qx 'NOVA_SLEEP_WAKE_OFF=3-1=USB Receiver;serio0=AT Translated Set 2 keyboard;i2c-ELAN067A:00=ELAN067A:00 04F3:3197 Touchpad' "$entry"
  [ "$(/usr/bin/cat "$NOVA_RUN/wake-off")" = "$NOVA_SYS/bus/usb/devices/3-1
$NOVA_SYS/bus/serio/devices/serio0
$NOVA_SYS/bus/i2c/devices/i2c-ELAN067A:00" ]
  PATH=$SCRATCH/nothing NOVA_SLEEP_JOURNAL=$entry "$nova_sleep" post suspend
  /usr/bin/grep -qx 'MESSAGE=Woke from sleep (suspend), battery 89%' "$entry"
  [ "$(wake bus/usb/devices/3-1)" = enabled ]
}

@test "a battery that gives its charge: times its design voltage, in µWh" {
  rm "$NOVA_SYS"/class/power_supply/BAT0/energy_*
  put "$NOVA_SYS/class/power_supply/BAT0/charge_now" 5000000
  put "$NOVA_SYS/class/power_supply/BAT0/charge_full" 6000000
  put "$NOVA_SYS/class/power_supply/BAT0/voltage_min_design" 15400000
  run "$hook" pre suspend
  [ "$status" -eq 0 ]
  [ "$(field 1 NOVA_SLEEP_ENERGY)" = 77000000 ]
  [ "$(field 1 NOVA_SLEEP_ENERGY_FULL)" = 92400000 ]
  [ "$(field 1 NOVA_SLEEP_PERCENT)" = 83 ]
}

@test "two batteries of the computer's own are added up, and the share is of both" {
  node class/power_supply/BAT1 devices/LNXSYSTM:00/LNXSYBUS:00/PNP0C0A:01/power_supply/BAT1
  put "$NOVA_SYS/class/power_supply/BAT1/type" Battery
  put "$NOVA_SYS/class/power_supply/BAT1/energy_now" 1234567
  put "$NOVA_SYS/class/power_supply/BAT1/energy_full" 45000000
  # The firmware's own share of one battery is not the share of both.
  put "$NOVA_SYS/class/power_supply/BAT1/capacity" 3
  rm "$NOVA_SYS/class/power_supply/BAT0/capacity"
  "$hook" pre suspend
  [ "$(field 1 NOVA_SLEEP_ENERGY)" = 81234567 ]
  [ "$(field 1 NOVA_SLEEP_ENERGY_FULL)" = 135000000 ]
  [ "$(field 1 NOVA_SLEEP_PERCENT)" = 60 ]
  [ "$(field 1 MESSAGE)" = 'Going to sleep (suspend), battery 60%' ]
}

@test "a battery that says it holds nothing: its energy written down, its share empty and not in the message" {
  put "$NOVA_SYS/class/power_supply/BAT0/energy_now" 0
  put "$NOVA_SYS/class/power_supply/BAT0/energy_full" 0
  rm "$NOVA_SYS/class/power_supply/BAT0/capacity"
  "$hook" pre suspend
  [ "$(field 1 NOVA_SLEEP_ENERGY)" = 0 ]
  [ "$(field 1 NOVA_SLEEP_ENERGY_FULL)" = 0 ]
  grep -qx 'NOVA_SLEEP_PERCENT=' "$JOURNAL"
  [ "$(field 1 MESSAGE)" = 'Going to sleep (suspend)' ]
}

@test "odd values: the bracketed sleep, a counter's first line, and what is no number left out" {
  put "$NOVA_SYS/power/mem_sleep" 's2idle [deep]'
  put "$NOVA_SYS/devices/system/cpu/cpuidle/low_power_idle_system_residency_us" $'7\n8'
  put "$NOVA_SYS/firmware/acpi/interrupts/sci" '  12x'
  # Energy that is no number, and no charge to work it out from: no battery.
  put "$NOVA_SYS/class/power_supply/BAT0/energy_now" ' 800'
  "$hook" pre suspend
  [ "$(field 1 NOVA_SLEEP_MODE)" = deep ]
  [ "$(field 1 NOVA_SLEEP_S0IX_US)" = 7 ]
  [ "$(field 1 MESSAGE)" = 'Going to sleep (suspend)' ]
  fails grep -qE '^NOVA_SLEEP_(SCI|ENERGY|ENERGY_FULL|PERCENT)=' "$JOURNAL"
}

@test "a battery that never answers holds the sleep up a second a read, then is left out of the entry" {
  # Its energy files are pipes nothing writes to: a read of either waits for
  # good, as one held up by a busy embedded controller can.
  local file start took entry=$SCRATCH/entry
  for file in energy_now energy_full; do
    rm "$NOVA_SYS/class/power_supply/BAT0/$file"
    mkfifo "$NOVA_SYS/class/power_supply/BAT0/$file"
  done
  start=${EPOCHREALTIME//[!0-9]/}
  NOVA_SLEEP_JOURNAL=$entry run /usr/bin/timeout 10 "$nova_sleep" pre suspend
  took=$(((${EPOCHREALTIME//[!0-9]/} - start) / 1000))
  echo "took $took ms"
  [ "$status" -eq 0 ]
  # Two reads, a second each, and nothing else that waits.
  ((took >= 1000 && took < 3000))
  /usr/bin/grep -qx 'MESSAGE=Going to sleep (suspend)' "$entry"
  /usr/bin/grep -qx 'NOVA_SLEEP_LID=closed' "$entry"
  fails /usr/bin/grep -q '^NOVA_SLEEP_ENERGY' "$entry"
  [ "$(wake bus/usb/devices/3-1)" = disabled ]
}

@test "the lid shut with no other display: the keyboard, USB devices and an I2C touchpad cannot wake it, until the wake" {
  run "$hook" pre suspend
  [ "$status" -eq 0 ]
  [ "$(wake bus/serio/devices/serio0)" = disabled ]
  [ "$(wake bus/usb/devices/3-1)" = disabled ]
  [ "$(wake bus/i2c/devices/i2c-ELAN067A:00)" = disabled ]
  # The lid itself, and what is no keyboard, mouse or touchpad, as they were.
  [ "$(wake class/input/input1/device)" = enabled ]
  [ "$(wake bus/i2c/devices/i2c-SENSOR:00)" = enabled ]
  [ "$(wake bus/serio/devices/serio1)" = disabled ]
  [ "$(field 1 NOVA_SLEEP_WAKE_OFF)" = '3-1=USB Receiver;serio0=AT Translated Set 2 keyboard;i2c-ELAN067A:00=ELAN067A:00 04F3:3197 Touchpad' ]
  run "$hook" post suspend
  [ "$status" -eq 0 ]
  [ "$(wake bus/serio/devices/serio0)" = enabled ]
  [ "$(wake bus/usb/devices/3-1)" = enabled ]
  [ "$(wake bus/i2c/devices/i2c-ELAN067A:00)" = enabled ]
  [ "$(wake bus/serio/devices/serio1)" = disabled ]
  [ ! -e "$NOVA_RUN/wake-off" ]
}

@test "an open lid, another display, or a lid that cannot wake it: every wake-up stays" {
  local case
  # A display counts as logind counts it, its connector enabled and not
  # said to be disconnected: one whose state is unknown too.
  for case in open display unknown lid-asleep; do
    rm -rf "$NOVA_SYS" "$NOVA_PROC" "$NOVA_RUN"
    computer
    case $case in
      open) put "$NOVA_PROC/acpi/button/lid/LID/state" 'state:      open' ;;
      display | unknown)
        put "$NOVA_SYS/class/drm/card1-DP-1/status" "$([[ $case == display ]] && echo connected || echo unknown)"
        put "$NOVA_SYS/class/drm/card1-DP-1/enabled" enabled
        ;;
      lid-asleep) put "$NOVA_SYS/class/input/input1/device/power/wakeup" disabled ;;
    esac
    "$hook" pre suspend
    [ "$(wake bus/serio/devices/serio0)" = enabled ] || { echo "$case"; false; }
    [ "$(wake bus/usb/devices/3-1)" = enabled ] || { echo "$case"; false; }
  done
  [ -z "$(grep NOVA_SLEEP_WAKE_OFF "$JOURNAL")" ]
  [ "$(grep -c '^NOVA_SLEEP_DISPLAYS=1$' "$JOURNAL")" -eq 2 ]
}

@test "a sleep whose wake never came: the next one's list adds to its, and the wake puts back both" {
  "$hook" pre suspend
  [ "$(wake bus/usb/devices/3-1)" = disabled ]
  # A mouse plugged in while it was up: the second sleep turns it off too.
  node bus/usb/devices/3-2 devices/pci0000:00/0000:00:14.0/usb3/3-2
  put "$NOVA_SYS/bus/usb/devices/3-2/power/wakeup" enabled
  put "$NOVA_SYS/bus/usb/devices/3-2/product" 'USB Mouse'
  "$hook" pre suspend
  [ "$(field 2 NOVA_SLEEP_WAKE_OFF)" = '3-2=USB Mouse' ]
  "$hook" post suspend
  [ "$(wake bus/usb/devices/3-1)" = enabled ]
  [ "$(wake bus/usb/devices/3-2)" = enabled ]
  [ "$(wake bus/serio/devices/serio0)" = enabled ]
  [ "$(wake bus/i2c/devices/i2c-ELAN067A:00)" = enabled ]
}

@test "a USB network adapter keeps its Wake-on-LAN, and a USB device's name reaches the journal as words alone" {
  node bus/usb/devices/3-3 devices/pci0000:00/0000:00:14.0/usb3/3-3
  put "$NOVA_SYS/bus/usb/devices/3-3/power/wakeup" enabled
  put "$NOVA_SYS/bus/usb/devices/3-3/product" 'USB 10/100/1000 LAN'
  mkdir -p "$NOVA_SYS/bus/usb/devices/3-3/3-3:1.0/net/enp0s20f0u3"
  put "$NOVA_SYS/bus/usb/devices/3-1/product" $'USB\e[31m Receiver\r\a'
  "$hook" pre suspend
  [ "$(wake bus/usb/devices/3-3)" = enabled ]
  [ "$(wake bus/usb/devices/3-1)" = disabled ]
  [[ $(field 1 NOVA_SLEEP_WAKE_OFF) == '3-1=USB [31m Receiver  ;'* ]]
}

@test "after: the interrupt that woke it and the wake-up sources that counted, the most first" {
  "$hook" pre suspend
  put "$NOVA_SYS/power/pm_wakeup_irq" 1
  put "$NOVA_SYS/class/wakeup/wakeup46/event_count" 103
  put "$NOVA_SYS/class/wakeup/wakeup34/event_count" 8
  put "$NOVA_SYS/class/power_supply/BAT0/energy_now" 79000000
  put "$NOVA_SYS/power/suspend_stats/last_hw_sleep" 7000000
  run "$hook" post suspend
  [ "$status" -eq 0 ]
  [ "$(field 2 MESSAGE)" = 'Woke from sleep (suspend), battery 88%' ]
  [ "$(field 2 NOVA_SLEEP_PHASE)" = post ]
  [ "$(field 2 NOVA_SLEEP_WAKE_IRQ)" = 1 ]
  [ "$(field 2 NOVA_SLEEP_WAKE_IRQ_NAME)" = i8042 ]
  [ "$(field 2 NOVA_SLEEP_WAKERS)" = '3|serio0|AT Translated Set 2 keyboard;1|AC|AC' ]
  [ "$(field 2 NOVA_SLEEP_HW_SLEEP_US)" = 7000000 ]
  [ "$(field 2 NOVA_SLEEP_FAILED)" = 0 ]
  [ ! -e "$NOVA_RUN/wakeups" ]
}

@test "after: the interrupt's name as /proc/interrupts gives it, at each wake" {
  "$hook" pre suspend
  put "$NOVA_SYS/power/pm_wakeup_irq" 9
  "$hook" post suspend
  put "$NOVA_SYS/power/pm_wakeup_irq" 156
  "$hook" pre suspend
  "$hook" post suspend
  [ "$(field 2 NOVA_SLEEP_WAKE_IRQ)" = 9 ]
  [ "$(field 2 NOVA_SLEEP_WAKE_IRQ_NAME)" = acpi ]
  [ "$(field 4 NOVA_SLEEP_WAKE_IRQ)" = 156 ]
  [ "$(field 4 NOVA_SLEEP_WAKE_IRQ_NAME)" = xhci_hcd ]
  # The interrupts of the sleeps are no wake-up source's events.
  fails grep -q '^NOVA_SLEEP_WAKERS=' "$JOURNAL"
}

@test "NVIDIA's S0ix switch from /proc where the module's parameters lack it, and a second card" {
  rm "$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement" "$NOVA_SYS/bus/pci/devices/0000:01:00.0/driver"
  put "$NOVA_PROC/driver/nvidia/params" $'ResmanDebugLevel: 4294967295\nEnableS0ixPowerManagement: 1\nS0ixPowerManagementVideoMemoryThreshold: 256'
  # A 3D controller with no driver and no runtime state.
  node bus/pci/devices/0000:02:00.0 devices/pci0000:00/0000:00:1c.0/0000:02:00.0
  put "$NOVA_SYS/bus/pci/devices/0000:02:00.0/class" 0x030200
  "$hook" pre suspend
  [ "$(field 1 NOVA_SLEEP_DGPU)" = '0000:01:00.0 none suspended;0000:02:00.0 none ' ]
  [ "$(field 1 NOVA_SLEEP_NVIDIA_S0IX)" = 1 ]
}

@test "a run folder it cannot make: both entries, and nothing turned off that it could not put back" {
  mkdir -m 555 "$SCRATCH/locked"
  export NOVA_RUN=$SCRATCH/locked/run
  "$hook" pre suspend
  [ "$(wake bus/serio/devices/serio0)" = enabled ]
  [ "$(wake bus/usb/devices/3-1)" = enabled ]
  [ "$(wake bus/i2c/devices/i2c-ELAN067A:00)" = enabled ]
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 0 ]
  [ "$(cat "$NOVA_SYS/module/intel_pmc_core/parameters/warn_on_s0ix_failures")" = N ]
  "$hook" post suspend
  [ "$(wake bus/serio/devices/serio0)" = enabled ]
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 0 ]
  [ "$(field 1 MESSAGE)" = 'Going to sleep (suspend), battery 89%' ]
  [ "$(field 2 MESSAGE)" = 'Woke from sleep (suspend), battery 89%' ]
  fails grep -q '^NOVA_SLEEP_WAKE_OFF=' "$JOURNAL"
  [ ! -e "$NOVA_RUN" ]
}

@test "the kernel says more for the sleep alone: its sleep messages on, then as they were; Intel's PMC says why it missed S0ix" {
  "$hook" pre suspend
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 1 ]
  [ "$(cat "$NOVA_SYS/module/intel_pmc_core/parameters/warn_on_s0ix_failures")" = 1 ]
  "$hook" post suspend
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 0 ]
  [ "$(cat "$NOVA_SYS/module/intel_pmc_core/parameters/warn_on_s0ix_failures")" = N ]
  # Both halves of a suspend-then-hibernate, and one left on by a sleep
  # never woken from: the value from before the first is the one put back.
  put "$NOVA_SYS/power/pm_debug_messages" 0
  SYSTEMD_SLEEP_ACTION=suspend "$hook" pre suspend-then-hibernate
  SYSTEMD_SLEEP_ACTION=suspend "$hook" post suspend-then-hibernate
  SYSTEMD_SLEEP_ACTION=hibernate "$hook" pre suspend-then-hibernate
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 1 ]
  "$hook" pre suspend
  SYSTEMD_SLEEP_ACTION=hibernate "$hook" post suspend-then-hibernate
  [ "$(cat "$NOVA_SYS/power/pm_debug_messages")" = 0 ]
}

@test "nothing to read fails nothing: an empty /sys and /proc still write the sleep down" {
  rm -rf "$NOVA_SYS" "$NOVA_PROC"
  run "$hook" pre hibernate
  [ "$status" -eq 0 ]
  [ "$(field 1 NOVA_SLEEP_ACTION)" = hibernate ]
  [ "$(field 1 MESSAGE)" = 'Going to sleep (hibernate)' ]
  run "$hook" post hibernate
  [ "$status" -eq 0 ]
  run "$hook" something-else
  [ "$status" -eq 0 ]
  [ "$(grep -c '^SYSLOG_IDENTIFIER=' "$JOURNAL")" -eq 2 ]
}
