#!/usr/bin/env bats

# What the helpers read about the machine: whether it is a laptop, its lid
# shut, a display plugged in, its backlight, its batteries, its model, and
# which commands are installed. /proc and /sys are directories here, through the NOVA_*_PATH
# each helper takes.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_LID_PATH="$SCRATCH/lid" NOVA_DMI_PATH="$SCRATCH/dmi" NOVA_DRM_PATH="$SCRATCH/drm" NOVA_BACKLIGHT_PATH="$SCRATCH/backlight"
  mkdir -p "$NOVA_DMI_PATH" "$NOVA_DRM_PATH" "$NOVA_BACKLIGHT_PATH"
  export PATH="$REPO_ROOT/src/cli/bin:/usr/bin"
}

teardown() { teardown_scratch; }

lid() { write_file "$NOVA_LID_PATH/LID0/state" "state:      $1"$'\n'; }
# A connector: name, status, and whether the display engine has it on
# (enabled, the default, or disabled).
connector() {
  write_file "$NOVA_DRM_PATH/$1/status" "$2"$'\n'
  write_file "$NOVA_DRM_PATH/$1/enabled" "${3:-enabled}"$'\n'
}

@test "laptop: a lid says so, and without one the chassis type" {
  fails nova-hw-laptop
  lid open
  nova-hw-laptop
  rm -r "$NOVA_LID_PATH"
  for chassis in 8 9 10 14 30 31 32; do
    echo "$chassis" >"$NOVA_DMI_PATH/chassis_type"
    nova-hw-laptop
  done
  for chassis in 3 13 35 "8 9" ""; do
    echo "$chassis" >"$NOVA_DMI_PATH/chassis_type"
    fails nova-hw-laptop
  done
}

@test "laptop closed: any lid shut" {
  fails nova-hw-laptop-closed
  lid open
  fails nova-hw-laptop-closed
  lid closed
  nova-hw-laptop-closed
}

@test "laptop open: no lid shut, and a computer without one counts as open" {
  nova-hw-laptop-open
  lid open
  nova-hw-laptop-open
  lid closed
  fails nova-hw-laptop-open
}

@test "external monitors: a connected connector that is not the panel, nor amdgpu's writeback" {
  connector card1-eDP-1 connected
  connector card1-DP-1 disconnected
  connector card1-Writeback-1 connected
  connector card0-Virtual-1 connected
  fails nova-hw-external-monitors
  connector card1-DP-2 connected
  nova-hw-external-monitors
}

# Every plug logind counts as docked (systemd 262's
# manager_count_external_displays: VGA, DVI-I, DVI-D, S-Video, Component,
# DIN, DP, HDMI, TV), as a laptop has them: a USB-C or Thunderbolt port's
# DisplayPort, a dock's chained (MST) DisplayPort, HDMI, on the integrated
# GPU (card0) or another (card1). The lid's handling asks this where logind
# asks its own, and the two must agree.
@test "external monitors: every plug logind counts as docked, on any GPU" {
  connector card0-eDP-1 connected
  connector card0-LVDS-1 connected
  connector card0-DSI-1 connected
  fails nova-hw-external-monitors
  for plug in card0-DP-1 card0-DP-3 card1-DP-5 card0-HDMI-A-1 card1-HDMI-A-2 card0-HDMI-B-1 card0-DVI-D-1 card0-DVI-I-1 \
    card0-VGA-1 card0-SVIDEO-1 card0-Component-1 card0-DIN-1 card0-TV-1; do
    connector "$plug" connected
    nova-hw-external-monitors || { echo "$plug"; false; }
    connector "$plug" disconnected
  done
  # Those logind 262 runs together in its list, and so leaves out.
  for plug in card0-DVI-A-1 card0-Composite-1; do
    connector "$plug" connected
    fails nova-hw-external-monitors
  done
}

@test "external monitors: as logind, only a connector the display engine has on, and any status but disconnected" {
  # Connected, but off since it was switched off: a stale status, with the
  # display gone, in a bag with the lid shut.
  connector card1-DP-5 connected disabled
  fails nova-hw-external-monitors
  # No enabled to read: not counted, as logind does not.
  connector card1-DP-6 connected
  rm "$NOVA_DRM_PATH/card1-DP-6/enabled"
  fails nova-hw-external-monitors
  # A connector that cannot tell says unknown: counted.
  connector card1-DP-5 unknown
  nova-hw-external-monitors
}

@test "clamshell: the lid shut with a display plugged in" {
  lid closed
  connector card1-eDP-1 connected
  fails nova-hw-clamshell
  connector card0-HDMI-A-1 connected
  nova-hw-clamshell
  lid open
  fails nova-hw-clamshell
}

@test "display: the GPU's backlight before the firmware's, and any before none" {
  run nova-hw-display
  [ "$status" -eq 1 ]
  mkdir "$NOVA_BACKLIGHT_PATH/acpi_video0" "$NOVA_BACKLIGHT_PATH/aaa"
  [ "$(nova-hw-display)" = acpi_video0 ]
  mkdir "$NOVA_BACKLIGHT_PATH/intel_backlight"
  [ "$(nova-hw-display)" = intel_backlight ]
  mkdir "$NOVA_BACKLIGHT_PATH/amdgpu_bl1"
  [ "$(nova-hw-display)" = amdgpu_bl1 ]
}

@test "battery: each of the computer's own, whatever its firmware calls it, and no mouse's" {
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  write_file "$NOVA_POWER_SUPPLY/AC/type" Mains
  write_file "$NOVA_POWER_SUPPLY/hidpp_battery_0/type" Battery
  write_file "$NOVA_POWER_SUPPLY/hidpp_battery_0/scope" Device
  write_file "$NOVA_POWER_SUPPLY/ucsi-source-psy-USBC000:001/type" USB
  run nova-hw-battery
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  # Most laptops' BAT0, an LG gram's CMB0, and one that says it is the system's.
  write_file "$NOVA_POWER_SUPPLY/BAT0/type" Battery
  write_file "$NOVA_POWER_SUPPLY/CMB0/type" Battery
  write_file "$NOVA_POWER_SUPPLY/BATT/type" Battery
  write_file "$NOVA_POWER_SUPPLY/BATT/scope" System
  [ "$(nova-hw-battery)" = "$NOVA_POWER_SUPPLY/BAT0"$'\n'"$NOVA_POWER_SUPPLY/BATT"$'\n'"$NOVA_POWER_SUPPLY/CMB0" ]
  # One out of its bay that its driver keeps listed (a Surface Book's base,
  # taken off) says present 0: not one of them.
  write_file "$NOVA_POWER_SUPPLY/BAT2/type" Battery
  write_file "$NOVA_POWER_SUPPLY/BAT2/present" 0
  write_file "$NOVA_POWER_SUPPLY/BAT0/present" 1
  [ "$(nova-hw-battery)" = "$NOVA_POWER_SUPPLY/BAT0"$'\n'"$NOVA_POWER_SUPPLY/BATT"$'\n'"$NOVA_POWER_SUPPLY/CMB0" ]
}

@test "match: the product name or family, any case" {
  echo "21DE001AGE" >"$NOVA_DMI_PATH/product_name"
  echo "ThinkPad P1 Gen 5" >"$NOVA_DMI_PATH/product_family"
  nova-hw-match "thinkpad p1"
  nova-hw-match 21de
  fails nova-hw-match "legion"
  run nova-hw-match
  [ "$status" -eq 2 ]
}

@test "hibernation: now only when logind says yes; supported while a program holds sleep off or a password is asked" {
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $* == *CanHibernate* ]] && echo "s \\"$ANSWER\\""\n' >"$SCRATCH/bin/busctl"
  chmod +x "$SCRATCH/bin/busctl"
  PATH="$SCRATCH/bin:$PATH"
  ANSWER=yes nova-hibernation-available
  ANSWER=yes nova-hibernation-available --supported
  for answer in inhibited inhibitor-blocked challenge challenge-inhibitor-blocked; do
    ANSWER=$answer fails nova-hibernation-available
    ANSWER=$answer nova-hibernation-available --supported
  done
  for answer in no na; do
    ANSWER=$answer fails nova-hibernation-available
    ANSWER=$answer fails nova-hibernation-available --supported
  done
  run nova-hibernation-available --now
  [ "$status" -eq 2 ]
  # logind not there to ask: no answer, told apart from a no.
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/busctl"
  run nova-hibernation-available --supported
  [ "$status" -eq 3 ]
}

@test "last sleep: deep for how long on AMD, deep on Intel, shallow, and nothing where nothing is known" {
  local sys=$SCRATCH/sys stats=$SCRATCH/sys/power/suspend_stats
  export NOVA_SYS=$sys
  write_file "$sys/power/mem_sleep" '[s2idle]'$'\n'
  write_file "$stats/success" $'3\n'
  write_file "$stats/last_hw_sleep" $'2460000000\n'
  # amd_pmc's largest figure: 2^64 - 1, which bash's arithmetic takes for -1.
  write_file "$stats/max_hw_sleep" $'18446744073709551615\n'
  mkdir -p "$sys/bus/platform/drivers/amd_pmc"
  [ "$(nova-hw-last-sleep)" = "deep 2460000000" ]
  echo 0 >"$stats/last_hw_sleep"
  [ "$(nova-hw-last-sleep)" = shallow ]
  # Raven Ridge and Picasso: amd_pmc reads no sleep there.
  write_file "$sys/bus/pci/devices/0000:00:00.0/vendor" $'0x1022\n'
  write_file "$sys/bus/pci/devices/0000:00:00.0/device" $'0x15d0\n'
  fails nova-hw-last-sleep
  echo 0x14e8 >"$sys/bus/pci/devices/0000:00:00.0/device"
  [ "$(nova-hw-last-sleep)" = shallow ]
  # Intel's pmc_core: deep, for a time it counts in 32 bits.
  rmdir "$sys/bus/platform/drivers/amd_pmc"
  echo 523986009990 >"$stats/max_hw_sleep"
  echo 754000000 >"$stats/last_hw_sleep"
  [ "$(nova-hw-last-sleep)" = deep ]
  echo 0 >"$stats/last_hw_sleep"
  [ "$(nova-hw-last-sleep)" = shallow ]
  # Nothing known: no driver, no sleep yet, S3, no files.
  echo 0 >"$stats/max_hw_sleep"
  fails nova-hw-last-sleep
  echo 523986009990 >"$stats/max_hw_sleep"
  echo 0 >"$stats/success"
  fails nova-hw-last-sleep
  echo 3 >"$stats/success"
  echo 's2idle [deep]' >"$sys/power/mem_sleep"
  fails nova-hw-last-sleep
  echo '[s2idle]' >"$sys/power/mem_sleep"
  rm "$stats/last_hw_sleep"
  fails nova-hw-last-sleep
}
