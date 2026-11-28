#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  export NOVA_BATTERY_LIMIT_STATE="$SCRATCH/state/battery-limit"
  export NOVA_BATTERY_LIMIT_APPLY="$REPO_ROOT/data/battery/nova-battery-limit-apply"
  # The kernel's loaded modules, which name the driver behind the battery.
  export NOVA_SYS_MODULE="$SCRATCH/module"
  mkdir -p "$NOVA_POWER_SUPPLY/AC" "$SCRATCH/bin" "$NOVA_SYS_MODULE"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  # The CLI goes through pkexec, which here just runs the helper.
  printf '#!/bin/bash\nexec "$@"\n' >"$SCRATCH/bin/pkexec"
  # The running shell is told of a new limit; here its calls are noted.
  printf '#!/bin/bash\necho "$*" >>"$SCRATCH/shell-calls"\n' >"$SCRATCH/bin/nova-shell"
  chmod +x "$SCRATCH/bin/pkexec" "$SCRATCH/bin/nova-shell"
  export PATH="$SCRATCH/bin:$PATH"
  # shellcheck source=/dev/null
  source "$NOVA_BATTERY_LIMIT_APPLY"
  write() { firmware_write "$@"; }
}

teardown() { teardown_scratch; }

cli="$REPO_ROOT/data/battery/nova-battery-limit"
BAT="$BATS_TMPDIR/unset"

battery() { # name
  BAT=$NOVA_POWER_SUPPLY/$1
  mkdir -p "$BAT"
  echo Battery >"$BAT/type"
}

thinkpad() { # start end
  battery BAT0
  echo "$1" >"$BAT/charge_control_start_threshold"
  echo "$2" >"$BAT/charge_control_end_threshold"
}

legion() { # charge_types
  battery BAT0
  echo "$1" >"$BAT/charge_types"
}

# A Dell: its custom thresholds, and its charge types, Standard in force.
dell() { # start end
  FIRMWARE=dell
  mkdir -p "$NOVA_SYS_MODULE/dell_laptop"
  thinkpad "$@"
  echo "Trickle Fast [Standard] Adaptive Custom" >"$BAT/charge_types"
}

# An LG gram, or a Toshiba: an end alone, 80 or 100.
lg() { # end
  FIRMWARE=lg
  mkdir -p "$NOVA_SYS_MODULE/lg_laptop"
  battery CMB0
  echo "$1" >"$BAT/charge_control_end_threshold"
}

# Stands in for the helper's write, by the rules of each driver in the
# kernel's drivers/platform/x86. thinkpad_acpi refuses a start at or above
# the end, and the reverse. dell-laptop keeps the start 50 to 95 and the end
# 55 to 100, five apart, and moves what is written to fit. msi-ec has one
# register for both, the end 10 above the start. lg-laptop takes an end of 80
# or 100; toshiba_acpi stops at 80 for anything below 90, and charges fully
# from there. charge_types brackets the type in force.
FIRMWARE=thinkpad
firmware_write() {
  local file=$1 value=$2 dir=${1%/*} start end
  case $FIRMWARE:${file##*/} in
    thinkpad:charge_control_start_threshold)
      end=$(<"$dir/charge_control_end_threshold")
      ((value < end)) || return 1
      ;;
    thinkpad:charge_control_end_threshold)
      if [[ -f $dir/charge_control_start_threshold ]]; then
        start=$(<"$dir/charge_control_start_threshold")
        ((start < value)) || return 1
      fi
      ;;
    dell:charge_control_start_threshold)
      end=$(<"$dir/charge_control_end_threshold")
      ((value = value < 50 ? 50 : value > 95 ? 95 : value))
      ((end - value >= 5)) || value=$((end - 5))
      ;;
    dell:charge_control_end_threshold)
      start=$(<"$dir/charge_control_start_threshold")
      ((value = value < 55 ? 55 : value > 100 ? 100 : value))
      ((value - start >= 5)) || value=$((start + 5))
      ;;
    msi:charge_control_start_threshold) echo $((value + 10)) >"$dir/charge_control_end_threshold" ;;
    msi:charge_control_end_threshold) echo $((value - 10)) >"$dir/charge_control_start_threshold" ;;
    lg:charge_control_end_threshold) ((value == 80 || value == 100)) || return 1 ;;
    toshiba:charge_control_end_threshold) ((value = value < 90 ? 80 : 100)) ;;
    *:charge_types)
      [[ -w $file ]] || return 1
      grep -qw "$value" "$file" || return 1
      sed -i -E "s/\[([A-Za-z_]+)\]/\1/; s/\b$value\b/[$value]/" "$file"
      return 0
      ;;
  esac
  printf '%s\n' "$value" >"$file"
}

@test "status: a computer without a battery has no limit" {
  run main status
  [ "$output" = '{"kind":"none","limit":null,"on":false,"start":null,"lowest":null,"highest":null}' ]
}

@test "status: a percentage, where charging starts again, and 0 or 100 read as no limit" {
  thinkpad 75 80
  [ "$(main status)" = '{"kind":"threshold","limit":80,"on":true,"start":75,"lowest":50,"highest":99}' ]
  thinkpad 0 80
  [ "$(main status)" = '{"kind":"threshold","limit":80,"on":true,"start":null,"lowest":50,"highest":99}' ]
  thinkpad 0 100
  [ "$(main status)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":50,"highest":99}' ]
  thinkpad 0 0
  [ "$(main status)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":50,"highest":99}' ]
}

@test "status: a Legion's switch, read from the bracketed type" {
  legion "[Standard] Long_Life"
  [ "$(main status)" = '{"kind":"switch","limit":null,"on":false,"start":null,"lowest":null,"highest":null}' ]
  legion "Standard [Long_Life]"
  [ "$(main status)" = '{"kind":"switch","limit":null,"on":true,"start":null,"lowest":null,"highest":null}' ]
}

@test "set: lowering the limit moves start first, so the firmware accepts both" {
  thinkpad 0 100
  main set 80
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 75 ]
  main set 60
  [ "$(<"$BAT/charge_control_end_threshold")" = 60 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 55 ]
}

@test "set: raising it moves end first" {
  thinkpad 55 60
  main set 90
  [ "$(<"$BAT/charge_control_end_threshold")" = 90 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 85 ]
  main set off
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 0 ]
}

@test "set: remembers the value, and restore puts it back" {
  thinkpad 0 100
  main set 080
  [ "$(<"$NOVA_BATTERY_LIMIT_STATE")" = 80 ]
  thinkpad 0 100 # the firmware forgot it
  main restore
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
}

@test "set: only an end threshold is enough" {
  battery BAT1
  echo 100 >"$BAT/charge_control_end_threshold"
  main set 70
  [ "$(<"$BAT/charge_control_end_threshold")" = 70 ]
  [ ! -e "$BAT/charge_control_start_threshold" ]
}

@test "set: every battery takes the limit, and status is the highest of theirs" {
  thinkpad 0 100
  local second=$NOVA_POWER_SUPPLY/BAT1
  mkdir -p "$second"
  echo Battery >"$second/type"
  echo 0 >"$second/charge_control_start_threshold"
  echo 100 >"$second/charge_control_end_threshold"
  main set 80
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  [ "$(<"$second/charge_control_end_threshold")" = 80 ]
  [ "$(<"$second/charge_control_start_threshold")" = 75 ]
  [ "$(main status | jq -c '[.limit, .on]')" = '[80,true]' ]
  echo 100 >"$second/charge_control_end_threshold" # one of the two forgot
  [ "$(main status | jq -c '[.limit, .on]')" = '[100,false]' ]
}

@test "set: an end the battery refuses fails, and is not remembered" {
  thinkpad 0 100
  write() { return 1; }
  run main set 80
  [ "$status" -eq 1 ]
  [[ $output == *"did not accept a limit of 80%"* ]]
  [ ! -e "$NOVA_BATTERY_LIMIT_STATE" ]
}

@test "set: rejects anything but 50-100, on and off" {
  thinkpad 0 100
  for bad in 49 101 0 1000 abc "" "80 " "80;id" -80 8.5 ON; do
    run main set "$bad"
    [ "$status" -eq 1 ]
  done
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  [ ! -e "$NOVA_BATTERY_LIMIT_STATE" ]
}

@test "set: a percentage battery refuses on, a switch refuses a percentage" {
  thinkpad 0 100
  run main set on
  [[ $output == *"takes a limit of 50 to 100%"* ]]
  legion "[Standard] Long_Life"
  rm -r "$NOVA_POWER_SUPPLY/BAT0/charge_control_start_threshold" "$NOVA_POWER_SUPPLY/BAT0/charge_control_end_threshold"
  run main set 80
  [[ $output == *"is a switch"* ]]
}

@test "set: a Legion switches between Standard and Long_Life" {
  legion "[Standard] Long_Life Fast"
  main set on
  [ "$(<"$BAT/charge_types")" = "Standard [Long_Life] Fast" ]
  main set off
  [ "$(<"$BAT/charge_types")" = "[Standard] Long_Life Fast" ]
}

@test "restore: nothing remembered, nothing written; a corrupt value is refused" {
  thinkpad 0 100
  main restore
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  mkdir -p "${NOVA_BATTERY_LIMIT_STATE%/*}"
  echo "100; reboot" >"$NOVA_BATTERY_LIMIT_STATE"
  run main restore
  [ "$status" -eq 1 ]
}

@test "restore: a limit the battery of now cannot take is the nearest it can, or passed over" {
  mkdir -p "${NOVA_BATTERY_LIMIT_STATE%/*}"
  echo 80 >"$NOVA_BATTERY_LIMIT_STATE"
  legion "[Standard] Long_Life"
  main restore
  [ "$(<"$BAT/charge_types")" = "Standard [Long_Life]" ]
  echo on >"$NOVA_BATTERY_LIMIT_STATE"
  rm -r "$BAT"
  thinkpad 0 100
  run main restore
  [ "$status" -eq 0 ]
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  rm -r "$BAT"
  run main restore
  [ "$status" -eq 0 ]
}

@test "a battery is the computer's, whatever its firmware calls it, and not a mouse's" {
  battery hidpp_battery_0
  echo Device >"$BAT/scope"
  echo 100 >"$BAT/charge_control_end_threshold"
  [ "$(main status | jq -r .kind)" = none ]
  # An LG gram's battery is CMB0.
  battery CMB0
  echo 100 >"$BAT/charge_control_end_threshold"
  main set 80
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  [ "$(<"$NOVA_POWER_SUPPLY/hidpp_battery_0/charge_control_end_threshold")" = 100 ]
}

@test "Dell: a limit switches the battery to its custom thresholds, and off to Standard" {
  dell 50 90
  # The custom thresholds hold only in Custom: with Standard on, none.
  [ "$(main status)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":55,"highest":99}' ]
  main set 80
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 75 ]
  [ "$(<"$BAT/charge_types")" = "Trickle Fast Standard Adaptive [Custom]" ]
  [ "$(main status)" = '{"kind":"threshold","limit":80,"on":true,"start":75,"lowest":55,"highest":99}' ]
  main set 95
  [ "$(<"$BAT/charge_control_end_threshold")" = 95 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 90 ]
  main set off
  [ "$(<"$BAT/charge_types")" = "Trickle Fast [Standard] Adaptive Custom" ]
  [ "$(main status | jq -c '[.limit, .on]')" = '[100,false]' ]
}

@test "Dell: 55% at the lowest, and a type the owner chose is left alone by off" {
  dell 50 90
  run main set 50
  [ "$status" -eq 1 ]
  [[ $output == *"takes a limit of 55 to 100%"* ]]
  [ "$(<"$BAT/charge_types")" = "Trickle Fast [Standard] Adaptive Custom" ]
  main set 55
  [ "$(<"$BAT/charge_control_end_threshold")" = 55 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 50 ]
  echo "Trickle Fast Standard [Adaptive] Custom" >"$BAT/charge_types"
  main set off
  [ "$(<"$BAT/charge_types")" = "Trickle Fast Standard [Adaptive] Custom" ]
  # A limit remembered below what the battery takes comes back as its lowest.
  echo 50 >"$NOVA_BATTERY_LIMIT_STATE"
  main restore
  [ "$(<"$BAT/charge_control_end_threshold")" = 55 ]
  [ "$(<"$BAT/charge_types")" = "Trickle Fast Standard Adaptive [Custom]" ]
}

@test "MSI: start and end are one setting, and the end is what was asked" {
  FIRMWARE=msi
  thinkpad 90 100
  main set 80
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  [ "$(<"$BAT/charge_control_start_threshold")" = 70 ]
  main set 90
  [ "$(<"$BAT/charge_control_end_threshold")" = 90 ]
  # Off writes a start of 0, an end of 10 on its own; the end comes after.
  main set off
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  [ "$(main status | jq -c '[.limit, .on]')" = '[100,false]' ]
}

@test "LG gram and Toshiba: 80% only, or off" {
  lg 100
  [ "$(main status)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":80,"highest":80}' ]
  run main set 70
  [ "$status" -eq 1 ]
  [[ $output == *"takes a limit of 80% only, or off"* ]]
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  main set 80
  [ "$(main status | jq -c '[.limit, .on]')" = '[80,true]' ]
  main set off
  [ "$(<"$BAT/charge_control_end_threshold")" = 100 ]
  # A limit remembered from another battery comes back as the one it has.
  echo 70 >"$NOVA_BATTERY_LIMIT_STATE"
  main restore
  [ "$(<"$BAT/charge_control_end_threshold")" = 80 ]
  # A Toshiba's battery is named as most are; its driver rounds what it is given.
  rm -r "$NOVA_SYS_MODULE/lg_laptop" "$BAT"
  FIRMWARE=toshiba
  mkdir "$NOVA_SYS_MODULE/toshiba_acpi"
  battery BAT1
  echo 100 >"$BAT/charge_control_end_threshold"
  run main set 85
  [ "$status" -eq 1 ]
  main set 80
  [ "$(main status | jq -c '[.limit, .on, .lowest, .highest]')" = '[80,true,80,80]' ]
}

@test "set on no battery says so" {
  run main set 80
  [ "$status" -eq 1 ]
  [[ $output == *"no battery charge limit"* ]]
}

@test "the CLI sets, reads back and describes the limit, and tells the shell of each change" {
  thinkpad 0 100
  run "$cli" 80
  [ "$status" -eq 0 ]
  [ "$output" = "Charging stops at 80% and starts again below 75%." ]
  [ "$(cat "$SCRATCH/shell-calls")" = "-q battery limitChanged" ]
  run "$cli" --json
  [ "$output" = '{"kind":"threshold","limit":80,"on":true,"start":75,"lowest":50,"highest":99}' ]
  [ "$(wc -l <"$SCRATCH/shell-calls")" -eq 1 ]
  run "$cli" off
  [[ $output == "No charge limit"* ]]
  [ "$(wc -l <"$SCRATCH/shell-calls")" -eq 2 ]
}

@test "with no shell running, a limit is set all the same" {
  thinkpad 0 100
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/nova-shell"
  rm "$BAT/charge_control_start_threshold"
  run "$cli" 80
  [ "$status" -eq 0 ]
  [ "$output" = "Charging stops at 80%." ]
}

@test "the CLI reports a failed write and refuses extra arguments" {
  run "$cli" 30
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/shell-calls" ]
  run "$cli" 80 90
  [ "$status" -eq 2 ]
  run "$cli" --bogus
  [ "$status" -eq 2 ]
  run "$cli"
  [ "$output" = "This computer has no battery charge limit." ]
}
