#!/usr/bin/env bats

# nova-battery-limit on batteries made of files, each refusing and moving
# what its driver does (drivers/platform/x86), and what keeps a limit over a
# restart and a sleep without taking back one set in another desktop.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply" NOVA_BATTERY_LIMIT_KEPT="$SCRATCH/state/battery-limit" NOVA_SYS_MODULE="$SCRATCH/module"
  mkdir -p "$SCRATCH/bin"
  # nova-as-root runs the same script as root; here, as the test.
  printf '#!/bin/bash\n[[ $1 == /usr/lib/nova/bin/nova-battery-limit ]] && shift && exec "%s" "$@"\n' "$limit" >"$SCRATCH/bin/nova-as-root"
  for name in nova-shell systemctl; do printf '#!/bin/bash\necho "%s $*" >>"$SCRATCH/calls"\n' "$name" >"$SCRATCH/bin/$name"; done
  chmod +x "$SCRATCH/bin"/*
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

limit="$REPO_ROOT/data/battery/nova-battery-limit"

battery() { # name file=value...
  local dir=$NOVA_POWER_SUPPLY/$1 pair
  shift
  for pair in type=Battery "$@"; do write_file "$dir/${pair%%=*}" "${pair#*=}"; done
}

thinkpad() { battery BAT0 "charge_control_start_threshold=$1" "charge_control_end_threshold=$2"; } # start end
end() { cat "$NOVA_POWER_SUPPLY/${1:-BAT0}/charge_control_end_threshold"; }
start() { cat "$NOVA_POWER_SUPPLY/${1:-BAT0}/charge_control_start_threshold"; }
types() { cat "$NOVA_POWER_SUPPLY/BAT0/charge_types"; }

# The script read in, its writes going through a driver's rules.
with_firmware() { # rules, then the script's arguments
  (
    # shellcheck source=/dev/null
    source "$limit"
    eval "write() { $1; }"
    shift
    main "$@"
  )
}

@test "what is set, in words and in JSON" {
  thinkpad 75 80
  [ "$("$limit" --json)" = '{"kind":"threshold","limit":80,"on":true,"start":75,"lowest":50,"highest":99}' ]
  [ "$("$limit")" = "Charging stops at 80% and starts again below 75%." ]
  # 0 and 100 are no limit, and no start goes with them.
  for none in 0 100; do
    thinkpad 0 "$none"
    [ "$("$limit" --json)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":50,"highest":99}' ]
  done
  rm -r "$NOVA_POWER_SUPPLY"
  battery hidpp_battery_0 scope=Device charge_control_end_threshold=80
  [ "$("$limit" --json)" = '{"kind":"none","limit":null,"on":false,"start":null,"lowest":null,"highest":null}' ]
  run "$limit" 80
  [ "$status" -eq 1 ]
  [[ $output == *"no battery charge limit"* ]]
}

@test "a limit is set, kept, and told to the shell" {
  thinkpad 0 100
  run "$limit" 80
  [ "$status" -eq 0 ]
  [ "$output" = "Charging stops at 80% and starts again below 75%." ]
  [ "$(start) $(end)" = "75 80" ]
  [ "$(cat "$NOVA_BATTERY_LIMIT_KEPT")" = 80 ]
  grep -qx 'systemctl --quiet enable --now nova-battery-limit.service' "$SCRATCH/calls"
  grep -qx 'nova-shell -q battery limitChanged' "$SCRATCH/calls"
  "$limit" off
  [ "$(start) $(end)" = "0 100" ]
}

@test "anything but 50 to 100, on or off is refused, and root is asked for nothing else" {
  thinkpad 0 100
  for bad in 49 101 080 8 '80; id' ../x ''; do
    run "$limit" set "$bad"
    [ "$status" -eq 2 ]
  done
  [ "$(end)" = 100 ]
  [ ! -e "$NOVA_BATTERY_LIMIT_KEPT" ]
}

@test "the kept limit is root's alone to write, whatever umask it was asked with, and nothing in it runs" {
  thinkpad 0 100
  (umask 0 && "$limit" set 80)
  [ "$(stat -c %a "${NOVA_BATTERY_LIMIT_KEPT%/*}" "$NOVA_BATTERY_LIMIT_KEPT" | paste -sd ' ')" = "755 644" ]
  echo 'a[$(touch "$SCRATCH/ran")]' >"$NOVA_BATTERY_LIMIT_KEPT"
  "$limit" restore
  [ ! -e "$SCRATCH/ran" ]
  [ "$(start) $(end)" = "75 80" ]
}

@test "both batteries of a laptop with two get the limit" {
  thinkpad 0 100
  battery BAT1 charge_control_start_threshold=0 charge_control_end_threshold=100
  "$limit" 70
  [ "$(end BAT0) $(end BAT1)" = "70 70" ]
}

# Drivers refuse a start at or above the end, and the reverse.
@test "up or down, the two move in an order the driver takes" {
  rules='local dir=${1%/*} start end
    start=$(<"$dir/charge_control_start_threshold") end=$(<"$dir/charge_control_end_threshold")
    case $1 in *start*) (($2 < end)) || return 0 ;; *) (($2 > start)) || return 0 ;; esac
    echo "$2" >"$1"'
  thinkpad 75 80
  with_firmware "$rules" set 60
  [ "$(start) $(end)" = "55 60" ]
  with_firmware "$rules" set 90
  [ "$(start) $(end)" = "85 90" ]
}

# lg-laptop takes 80 or 100; dell-laptop puts anything lower at 55.
@test "a limit the battery does not take is said, and one it moved is what it reads" {
  battery CMB0 charge_control_end_threshold=100
  run with_firmware '(($2 == 80 || $2 == 100)) || return 0; echo "$2" >"$1"' set 70
  [ "$status" -eq 1 ]
  [[ $output == *"does not take 70; it keeps 100"* ]]
  with_firmware '(($2 < 55)) && set -- "$1" 55; echo "$2" >"$1"' set 50
  [ "$(cat "$NOVA_BATTERY_LIMIT_KEPT")" = 55 ]
}

@test "a battery that stops at 80% alone says so, and a Dell where it begins" {
  thinkpad 0 100
  mkdir -p "$NOVA_SYS_MODULE/lg_laptop"
  [ "$("$limit" --json | jq -c '[.lowest, .highest]')" = '[80,80]' ]
  rm -r "$NOVA_SYS_MODULE/lg_laptop"
  mkdir "$NOVA_SYS_MODULE/dell_laptop"
  [ "$("$limit" --json | jq -c '[.lowest, .highest]')" = '[55,99]' ]
}

@test "a Dell's limit holds in its Custom type, and none is its Standard" {
  battery BAT0 charge_control_start_threshold=50 charge_control_end_threshold=80 \
    'charge_types=Trickle Fast [Standard] Adaptive Custom'
  [ "$("$limit" --json)" = '{"kind":"threshold","limit":100,"on":false,"start":null,"lowest":50,"highest":99}' ]
  rules='case $1 in *charge_types) sed -i -E "s/\[(\w+)\]/\1/; s/\b$2\b/[$2]/" "$1" ;; *) echo "$2" >"$1" ;; esac'
  with_firmware "$rules" set 80
  [[ $(types) == *'[Custom]'* ]]
  with_firmware "$rules" set off
  [[ $(types) == *'[Standard]'* ]]
}

@test "an IdeaPad's limit is a switch" {
  battery BAT0 'charge_types=[Standard] Long_Life'
  rules='sed -i -E "s/\[(\w+)\]/\1/; s/\b$2\b/[$2]/" "$1"'
  with_firmware "$rules" set on
  [ "$(types)" = 'Standard [Long_Life]' ]
  [ "$("$limit" --json)" = '{"kind":"switch","limit":null,"on":true,"start":null,"lowest":null,"highest":null}' ]
  with_firmware "$rules" set off
  [ "$(types)" = '[Standard] Long_Life' ]
}

@test "a limit the battery forgot is put back, and one still there is not written again" {
  thinkpad 0 100
  "$limit" restore
  [ "$(end)" = 100 ]
  write_file "$NOVA_BATTERY_LIMIT_KEPT" 80
  "$limit" restore
  [ "$(start) $(end)" = "75 80" ]
  # KDE's start, below the same end.
  echo 60 >"$NOVA_POWER_SUPPLY/BAT0/charge_control_start_threshold"
  "$limit" restore
  [ "$(start) $(end)" = "60 80" ]
}

@test "what a crash left of the kept limit is not one" {
  thinkpad 75 80
  for cut in '' 8 0 101; do
    write_file "$NOVA_BATTERY_LIMIT_KEPT" "$cut"
    "$limit" restore
    [ "$(start) $(end)" = "75 80" ]
  done
}

@test "a limit set in another desktop is the one kept over the restart" {
  thinkpad 0 100
  "$limit" 80
  thinkpad 85 90
  "$limit" remember
  thinkpad 0 100
  "$limit" restore
  [ "$(end)" = 90 ]
  # With none of Nova's ever set, there is nothing to keep.
  rm "$NOVA_BATTERY_LIMIT_KEPT"
  "$limit" remember
  [ ! -e "$NOVA_BATTERY_LIMIT_KEPT" ]
}
