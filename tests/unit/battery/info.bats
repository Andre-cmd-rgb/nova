#!/usr/bin/env bats

# nova-battery-info, the power panel's battery line: the charge thresholds come
# from the kernel through nova battery limit, not from UPower, whose own are
# what it would set if asked.

load ../test_helper

# nova-battery-info is built once for these (src/battery).
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-battery)
  else
    # Without cargo, a nova-battery left in target/ would be of other code.
    export NOVA_BATTERY_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_BATTERY_UNBUILT:-} ]] || skip "needs cargo, to build nova-battery-info"
  setup_scratch
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  BAT=$NOVA_POWER_SUPPLY/BAT0
  mkdir -p "$BAT" "$SCRATCH/bin"
  echo Battery >"$BAT/type"
  # UPower with its own 75-80% preset, as it reports on a ThinkPad.
  printf '%s\n' '  native-path:          BAT0' '    state:               charging' \
    '    energy-full:         68 Wh' '    energy-rate:         20 W' '    percentage:          42%' \
    '    charge-start-threshold:        75%' '    charge-end-threshold:          80%' >"$SCRATCH/report"
  cat >"$SCRATCH/bin/upower" <<'STUB'
#!/bin/bash
case $1 in
  -e) printf '%s\n' /org/freedesktop/UPower/devices/line_power_AC /org/freedesktop/UPower/devices/battery_hidpp_battery_0 \
    /org/freedesktop/UPower/devices/battery_BAT0 /org/freedesktop/UPower/devices/battery_BAT1 \
    /org/freedesktop/UPower/devices/battery_CMB0 /org/freedesktop/UPower/devices/DisplayDevice ;;
  -i) echo "$2" >"$SCRATCH/asked"; cat "$SCRATCH/report" ;;
esac
STUB
  chmod +x "$SCRATCH/bin/upower"
  # A charger in or not, by systemd's answer (1 in $SCRATCH/ac): unplugged
  # until a test says.
  printf '#!/bin/bash\n[[ $(cat "$SCRATCH/ac" 2>/dev/null) == 1 ]]\n' >"$SCRATCH/bin/systemd-ac-power"
  chmod +x "$SCRATCH/bin/systemd-ac-power"
  # The limit is nova battery limit's, read with no driver of the kernel's loaded.
  export NOVA_BATTERY_LIMIT_APPLY="$REPO_ROOT/data/battery/nova-battery-limit-apply" NOVA_SYS_MODULE="$SCRATCH/module"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$REPO_ROOT/data/battery:$PATH"
}

teardown() { teardown_scratch; }

info="${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-battery-info"

@test "no limit set: no threshold, whatever UPower would set" {
  echo 0 >"$BAT/charge_control_start_threshold"
  echo 100 >"$BAT/charge_control_end_threshold"
  run "$info" --shell
  [ "$status" -eq 0 ]
  [[ $output == *$'percentage\t42%'* ]]
  [[ $output != *threshold* ]]
}

@test "a limit set: the kernel's thresholds" {
  echo 55 >"$BAT/charge_control_start_threshold"
  echo 60 >"$BAT/charge_control_end_threshold"
  run "$info" --shell
  [[ $output == *$'threshold\t55-60%'* ]]
}

@test "the computer's own battery, whatever its firmware calls it, not a mouse's" {
  mkdir -p "$NOVA_POWER_SUPPLY/hidpp_battery_0"
  echo Battery >"$NOVA_POWER_SUPPLY/hidpp_battery_0/type"
  echo Device >"$NOVA_POWER_SUPPLY/hidpp_battery_0/scope"
  "$info" --shell >/dev/null
  [ "$(cat "$SCRATCH/asked")" = /org/freedesktop/UPower/devices/battery_BAT0 ]
  # An LG gram's is CMB0.
  mv "$BAT" "$NOVA_POWER_SUPPLY/CMB0"
  echo 586 >"$NOVA_POWER_SUPPLY/CMB0/cycle_count"
  run "$info" --shell
  [ "$(cat "$SCRATCH/asked")" = /org/freedesktop/UPower/devices/battery_CMB0 ]
  [[ $output == *$'cycles\t586'* ]]
  # No battery of the computer's own: nothing to say.
  rm -r "$NOVA_POWER_SUPPLY/CMB0"
  run "$info"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# A ThinkPad with a battery inside and one that comes out: the firmware
# empties one, then the other. One read alone said the charge and size of the
# one inside, and no draw while the other was being emptied.
@test "two batteries: UPower's display device, both together, and the draw of both" {
  BAT1=$NOVA_POWER_SUPPLY/BAT1
  mkdir -p "$BAT1"
  echo Battery >"$BAT1/type"
  echo 0 >"$BAT/power_now"
  echo -12000000 >"$BAT1/power_now"
  echo 586 >"$BAT/cycle_count"
  echo 120 >"$BAT1/cycle_count"
  run "$info" --shell
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/asked")" = /org/freedesktop/UPower/devices/DisplayDevice ]
  [[ $output == *$'rate\t12W'* ]]
  [[ $output == *$'cycles\t586 and 120'* ]]
  # One giving no reading leaves UPower's for both.
  rm "$BAT1/power_now"
  run "$info" --shell
  [[ $output == *$'rate\t20W'* ]]
  # Current and voltage instead count the same.
  printf '%s\n' -800000 >"$BAT1/current_now"
  echo 15000000 >"$BAT1/voltage_now"
  run "$info" --shell
  [[ $output == *$'rate\t12W'* ]]
}

@test "a Dell's thresholds count only in its Custom charge type" {
  echo 50 >"$BAT/charge_control_start_threshold"
  echo 90 >"$BAT/charge_control_end_threshold"
  echo "Fast [Standard] Adaptive Custom" >"$BAT/charge_types"
  run "$info" --shell
  [[ $output != *threshold* ]]
  echo "Fast Standard Adaptive [Custom]" >"$BAT/charge_types"
  run "$info" --shell
  [[ $output == *$'threshold\t50-90%'* ]]
}

@test "a battery with no thresholds: none" {
  run "$info" --shell
  [ "$status" -eq 0 ]
  [[ $output != *threshold* ]]
}

# UPower's time in each of its units: seconds under a minute, minutes under an
# hour, hours under 60 hours, days after that.
time_shown() {
  sed -i '/time to/d' "$SCRATCH/report"
  printf '    time to %s:       %s\n' "$1" "$2" >>"$SCRATCH/report"
  "$info" --shell | sed -n 's/^time\t//p'
}

@test "the time left reads every unit UPower writes, to the nearest minute" {
  [ "$(time_shown full '45 seconds')" = '<1m' ]
  [ "$(time_shown full '5 seconds')" = '<1m' ]
  [ "$(time_shown full '1.5 minutes')" = 2m ]
  [ "$(time_shown empty '59.9 minutes')" = 1h ]
  [ "$(time_shown empty '1.0 hours')" = 1h ]
  [ "$(time_shown empty '1.2 hours')" = '1h 12m' ]
  [ "$(time_shown empty '3.5 hours')" = '3h 30m' ]
  [ "$(time_shown full '2.6 days')" = '62h 24m' ]
}

@test "the line says how long until full or empty" {
  time_shown full '1.2 hours' >/dev/null
  run "$info"
  [ "$output" = 'Battery 42%  ·  1h 12m to full  ·  20W / 68Wh' ]
}

@test "the kernel's reading, unsigned and refused or not, else UPower's; the size rounded" {
  sed -i 's/68 Wh/52.9 Wh/' "$SCRATCH/report"
  printf '%s\n' -15000000 >"$BAT/power_now"
  run "$info" --shell
  [[ $output == *$'rate\t15W'* ]]
  [[ $output == *$'size\t53Wh'* ]]
  # A file that cannot be read, as some batteries refuse a moment's reading.
  rm "$BAT/power_now"
  mkdir "$BAT/power_now"
  run "$info" --shell
  [ "$status" -eq 0 ]
  [[ $output == *$'rate\t20W'* ]]
}

# UPower's state and percentage, with a charger in or not.
reads() { # state percent plugged(0|1)
  sed -i -E "s/(state: +).*/\1$1/; s/(percentage: +).*/\1$2%/" "$SCRATCH/report"
  echo "$3" >"$SCRATCH/ac"
  "$info" --shell | sed -n 's/^percentage\t//p'
}

@test "plugged in with its charge done and no limit, a battery at 95% or more reads full, as on the bar" {
  echo 0 >"$BAT/charge_control_start_threshold"
  echo 100 >"$BAT/charge_control_end_threshold"
  [ "$(reads fully-charged 99 1)" = 100% ]
  [ "$(reads fully-charged 95 1)" = 100% ]
  run "$info"
  [[ $output == 'Battery 100%  ·  Fully charged  ·  '* ]]
  # Short of 95% a charge that stopped is no rest, nor is one still under way;
  # and unplugged the battery reads its own.
  [ "$(reads fully-charged 94 1)" = 94% ]
  [ "$(reads charging 99 1)" = 99% ]
  [ "$(reads fully-charged 99 0)" = 99% ]
  [ "$(reads discharging 99 0)" = 99% ]
}

# Plugged in is systemd's word, logind's: a charger that shows on a USB-C
# port's supply alone is in all the same, and the mains adapter's supply is
# not read here at all.
@test "held by its limit on a charger systemd counts, a USB-C port's alone too" {
  echo 75 >"$BAT/charge_control_start_threshold"
  echo 80 >"$BAT/charge_control_end_threshold"
  mkdir -p "$NOVA_POWER_SUPPLY/ucsi-source-psy-USBC000:001"
  echo USB >"$NOVA_POWER_SUPPLY/ucsi-source-psy-USBC000:001/type"
  echo 1 >"$NOVA_POWER_SUPPLY/ucsi-source-psy-USBC000:001/online"
  sed -i -E 's/(state: +).*/\1pending-charge/; s/(percentage: +).*/\180%/' "$SCRATCH/report"
  echo 1 >"$SCRATCH/ac"
  run "$info" --shell
  [[ $output == *$'state\tholding'* ]]
  run "$info"
  [[ $output == *'Holding at 75-80%'* ]]
  # Unplugged by systemd's word, a mains supply online in the tree or not.
  mkdir -p "$NOVA_POWER_SUPPLY/AC"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  echo 1 >"$NOVA_POWER_SUPPLY/AC/online"
  echo 0 >"$SCRATCH/ac"
  run "$info" --shell
  [[ $output == *$'state\tpending-charge'* ]]
}

@test "a battery a charge limit holds reads what it holds" {
  echo 91 >"$BAT/charge_control_start_threshold"
  echo 96 >"$BAT/charge_control_end_threshold"
  [ "$(reads fully-charged 96 1)" = 96% ]
}

# Nova's own time, the record's (nova battery time), as Settings shows it.
nova_time() {
  printf '#!/bin/bash\n[[ $1 == time ]] || exit 2\n%s\n' "$1" >"$SCRATCH/bin/nova-battery"
  chmod +x "$SCRATCH/bin/nova-battery"
}

@test "the time is Nova's own, the one Settings shows, not UPower's" {
  sed -i 's/state:               charging/state:               discharging/' "$SCRATCH/report"
  printf '    time to empty:       9.5 hours\n' >>"$SCRATCH/report"
  nova_time "echo 'left 13500'"
  run "$info" --shell
  [[ $output == *$'time\t3h 45m'* ]]
  run "$info"
  [ "$output" = 'Battery 42%  ·  3h 45m left  ·  20W / 68Wh' ]
  # Charging: the time to full.
  sed -i 's/state:               discharging/state:               charging/' "$SCRATCH/report"
  nova_time "echo 'full 2400'"
  run "$info" --shell
  [[ $output == *$'time\t40m'* ]]
  # Under a minute.
  nova_time "echo 'full 40'"
  run "$info" --shell
  [[ $output == *$'time\t<1m'* ]]
}

@test "Nova's answer of nothing is no time, not UPower's; UPower's only without Nova's" {
  printf '    time to full:       1.2 hours\n' >>"$SCRATCH/report"
  # No honest time (Nova says nothing), or one for the other way the battery
  # goes, as the charger goes in: none.
  nova_time "true"
  run "$info" --shell
  [[ $output == *$'time\t'$'\n'* || $output == *$'time\t' ]]
  [[ $output != *1h\ 12m* ]]
  nova_time "echo 'left 13500'"
  run "$info" --shell
  [[ $output != *3h\ 45m* && $output != *1h\ 12m* ]]
  # Without Nova's (no nova-battery, or one that fails): UPower's.
  nova_time "exit 1"
  run "$info" --shell
  [[ $output == *$'time\t1h 12m'* ]]
}

@test "UPower's time left is read here alone, and only where Nova's cannot be had: one time everywhere" {
  # A panel, widget or script that took UPower's time (timeToEmpty in QML,
  # "time to empty" from upower -i) would give a second answer again. The
  # crate's fuzz writes a report of UPower's, and reads none.
  run grep -rlE --exclude=fuzz.rs 'timeToEmpty|time to empty' "$REPO_ROOT/src" "$REPO_ROOT/data" "$REPO_ROOT/installer"
  [ "$output" = "$REPO_ROOT/src/battery/src/info.rs" ]
}

# A battery seen to run out at 11 % of its gauge (Battery Life, nova battery
# empty): the charge shown runs from there, as on the bar.
@test "a battery that runs out early: the charge from where it does" {
  printf '#!/bin/bash\n[[ $1 == empty ]] && echo 11.18\n' >"$SCRATCH/bin/nova-battery"
  chmod +x "$SCRATCH/bin/nova-battery"
  run "$info" --shell
  [[ $output == *$'percentage\t35%'* ]]
  run "$info"
  [[ $output == "Battery 35%  ·  "* ]]
  # Below it, 0 %, not less.
  sed -i 's/42%/9%/' "$SCRATCH/report"
  run "$info" --shell
  [[ $output == *$'percentage\t0%'* ]]
  # Resting full is full on it too.
  echo 1 >"$SCRATCH/ac"
  printf '%s\n' '    state:               fully-charged' '    percentage:          97%' >"$SCRATCH/report"
  run "$info" --shell
  [[ $output == *$'percentage\t100%'* ]]
}

# Under a charge limit the limit is fixed on that scale, as on the bar: a
# battery held at 80% reads 80%, as "Holding at 80%" says, and Settings.
@test "a battery that runs out early, under a limit: held at it, it reads it" {
  printf '#!/bin/bash\n[[ $1 == empty ]] && echo 11.18\n' >"$SCRATCH/bin/nova-battery"
  chmod +x "$SCRATCH/bin/nova-battery"
  echo 75 >"$BAT/charge_control_start_threshold"
  echo 80 >"$BAT/charge_control_end_threshold"
  sed -i -E 's/(state: +).*/\1pending-charge/; s/(percentage: +).*/\180%/' "$SCRATCH/report"
  echo 1 >"$SCRATCH/ac"
  run "$info"
  [[ $output == 'Battery 80%  ·  Holding at 75-80%'* ]]
  # Below it, from the point to the limit: 50% of the gauge is 45%.
  [ "$(reads discharging 50 0)" = 45% ]
  [ "$(reads discharging 11 0)" = 0% ]
  # Above it (a limit set while fuller), the gauge's own.
  [ "$(reads discharging 90 0)" = 90% ]
}

@test "nothing learned, or no Battery Life: the gauge's own" {
  printf '#!/bin/bash\nexit 0\n' >"$SCRATCH/bin/nova-battery"
  chmod +x "$SCRATCH/bin/nova-battery"
  run "$info" --shell
  [[ $output == *$'percentage\t42%'* ]]
  printf '#!/bin/bash\n[[ $1 == empty ]] && echo banana\n' >"$SCRATCH/bin/nova-battery"
  run "$info" --shell
  [[ $output == *$'percentage\t42%'* ]]
}
