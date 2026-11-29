#!/bin/bash
#
# batterylife — end-to-end tests against a fake battery and a written history.
#
# Nothing here touches the real machine: the battery is a directory of files,
# and config and history are redirected into a temporary tree. That is what
# makes the awkward cases testable at all — a battery cannot be asked to be
# at 3% and charging on demand, and a suspend cannot be arranged to order.
#
#   bash test/roundtrip.sh

set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
CLI="$HERE/../bin/batterylife"
[[ -x $CLI ]] || {
  echo "test: $CLI is not executable" >&2
  exit 1
}

FIXTURE=$(mktemp -d) || exit 1
trap 'rm -rf -- "$FIXTURE"' EXIT

export XDG_CONFIG_HOME="$FIXTURE/config"
export XDG_STATE_HOME="$FIXTURE/state"
export BATTERYLIFE_POWER_SUPPLY_DIR="$FIXTURE/power_supply"
# UPower's settings, none at first: its own defaults then, 2 % kept back.
export BATTERYLIFE_UPOWER_DIR="$FIXTURE/upower"
DAYS="$XDG_STATE_HOME/nova-batterylife/days"

pass=0
fail=0

ok() {
  local what=$1 want=$2 got=$3
  if [[ $want == "$got" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL  %s\n      want: %s\n      got:  %s\n' "$what" "$want" "$got" >&2
  fi
}

contains() {
  local what=$1 needle=$2 hay=$3
  if [[ $hay == *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    printf 'FAIL  %s\n      expected to contain: %s\n      got: %s\n' \
      "$what" "$needle" "$hay" >&2
  fi
}

# ---------------------------------------------------------------- fixtures

# A battery that reports energy, the common case.
battery() {
  local state=$1 energy=$2 power=$3 full=${4:-74480000}
  local dir="$BATTERYLIFE_POWER_SUPPLY_DIR/BAT0"
  mkdir -p -- "$dir"
  printf 'Battery\n' >"$dir/type"
  printf '1\n' >"$dir/present"
  printf '%s\n' "$state" >"$dir/status"
  printf '%s\n' "$energy" >"$dir/energy_now"
  printf '%s\n' "$full" >"$dir/energy_full"
  printf '90090000\n' >"$dir/energy_full_design"
  printf '%s\n' "$power" >"$dir/power_now"
  printf '%s\n' "$((energy * 100 / full))" >"$dir/capacity"
  printf '551\n' >"$dir/cycle_count"
}

no_battery() { rm -rf -- "$BATTERYLIFE_POWER_SUPPLY_DIR"; }

# A row, n seconds before the fixture's idea of now. That is pinned once per
# fixture rather than read per row: a loop of sixty rows takes about a second
# to write, and re-reading the clock each time stretches every span it builds
# by exactly that much.
FIXTURE_NOW=0

# A row, n seconds before now.
row() {
  local ago=$1 state=$2 energy=$3 power=${4:-20000000} full=${5:-74480000}
  local ts day
  ts=$((FIXTURE_NOW - ago))
  day=$(date -d "@$ts" +%F)
  mkdir -p -- "$DAYS"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$ts" "$state" "$((energy * 100 / full))" "$energy" "$full" "$power" \
    >>"$DAYS/$day.tsv"
}

reset_history() {
  rm -rf -- "$DAYS"
  FIXTURE_NOW=$(date +%s)
}

# History is written newest-last by callers, but a day file is read in
# timestamp order regardless — sort it so the fixtures stay readable.
sort_history() {
  local f
  for f in "$DAYS"/*.tsv; do
    [[ -e $f ]] || continue
    sort -t$'\t' -k1,1n -o "$f" "$f"
  done
}

# ------------------------------------------------------------------- tests

echo "== no battery =="
no_battery
contains "status without a battery" "No battery" "$($CLI status 2>&1)"
ok "json says absent" "false" "$($CLI json 2>/dev/null | jq -c '.present')"

echo "== reading the battery =="
battery Discharging 35590000 18981000
ok "health reports capacity" "0" "$($CLI health >/dev/null 2>&1; echo $?)"
contains "health shows the design figure" "90.1 Wh design" "$($CLI health)"
contains "health shows cycles" "551" "$($CLI health)"

echo "== sampling =="
reset_history
out=$($CLI sample --print)
ok "a sample has six fields" "6" "$(awk -F'\t' '{print NF}' <<<"$out")"
ok "state is recorded" "D" "$(cut -f2 <<<"$out")"
ok "energy is recorded in uWh" "35590000" "$(cut -f4 <<<"$out")"
ok "power is recorded in uW" "18981000" "$(cut -f6 <<<"$out")"
ok "one sample, no interval yet: the reading as it is" "true" "$($CLI json | jq -r '.now.displayLive')"

before=$(cat "$DAYS"/*.tsv | wc -l)
$CLI sample; $CLI sample; $CLI sample
ok "samples inside the floor are dropped" "$before" "$(cat "$DAYS"/*.tsv | wc -l)"
$CLI sample --force
ok "--force writes anyway" "$((before + 1))" "$(cat "$DAYS"/*.tsv | wc -l)"

echo "== a plain discharge run =="
# One hour, 20 Wh spent, sampled every minute.
reset_history
for i in $(seq 60 -1 0); do
  row $((i * 60)) D $(( 60000000 - (60 - i) * 333333 ))
done
sort_history
run0=$($CLI json | jq -c '.sessions[0]')
ok "wall clock is the hour" "3600" "$(jq -r '.wall' <<<"$run0")"
ok "runtime is the hour too" "3600" "$(jq -r '.awake' <<<"$run0")"
ok "20 Wh accounted for" "20" "$(jq -r '.wh | round' <<<"$run0")"
ok "which is 20 W" "20" "$($CLI json | jq -r '.sessions[0].watts | round')"
ok "a drain measured from the record" "false" "$($CLI json | jq -r '.now.displayLive')"
ok "a full charge is 74.48/20 hours" "3h 43m" \
  "$($CLI sessions | awk 'NR==2 { print $(NF-1), $NF }')"
contains "one run is spelled as one run" "(1 run)" "$($CLI status)"

echo "== a gauge that corrects itself, then stands still =="
# As a P1's did at 30%: its energy fell 9 Wh in a minute and 7 in the next,
# then stayed at 4.54 Wh while the battery went on drawing 20 W.
reset_history
for i in $(seq 30 -1 13); do row $((i * 60)) D $(( 21050000 + (i - 13) * 370000 )); done
row 720 D 11560000
for i in $(seq 11 -1 0); do row $((i * 60)) D 4540000; done
sort_history
battery Discharging 4540000 20000000
now=$($CLI json | jq -c '.now')
ok "the drain is the battery's, not the gauge's" "20" "$(jq -r '.displayWatts | round' <<<"$now")"
# 4.54 Wh at 20 W, less the 1.49 kept back for hibernating: about nine minutes.
contains "and the time left is minutes, not hours" "true" \
  "$(jq -r '.timeLeft > 300 and .timeLeft < 1200' <<<"$now")"

echo "== the time left is to the hibernate, not to empty =="
# Half an hour at exactly 20 W (1 Wh each 180 s), down to half of 74.48 Wh:
# 6703 s to empty.
reset_history
for i in $(seq 10 -1 0); do row $((i * 180)) D $((37240000 + i * 1000000)); done
sort_history
battery Discharging 37240000 20000000
left() { $CLI json | jq -r '.now.timeLeft // "none"'; }
near() { jq -n --argjson got "$2" --argjson want "$1" '($got - $want) | fabs <= 2'; }
ok "UPower's own 2 %: 1.49 Wh less" "true" "$(near 6435 "$(left)")"
mkdir -p -- "$BATTERYLIFE_UPOWER_DIR/UPower.conf.d"
printf '[UPower]\nCriticalPowerAction=Hibernate\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/10-nova.conf"
ok "Nova's policy keeps the same" "true" "$(near 6435 "$(left)")"
printf '[UPower]\nPercentageAction=10\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
ok "a later file's percentage wins" "true" "$(near 5362 "$(left)")"
printf '[UPower]\nUsePercentageForPolicy=false\nTimeAction=300\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
ok "by time, its seconds come off" "true" "$(near 6403 "$(left)")"
printf '[UPower]\nCriticalPowerAction=Ignore\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
ok "with no action, to empty" "true" "$(near 6703 "$(left)")"
printf '[Other]\nPercentageAction=40\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf"
ok "another section's settings are not UPower's" "true" "$(near 6703 "$(left)")"
# What the bar's battery panel shows (nova-battery-info): the same time.
read -r kind seconds < <($CLI time)
ok "time: the time left, what json says" "left true" "$kind $(near "$(left)" "$seconds")"
rm -f -- "$BATTERYLIFE_UPOWER_DIR/UPower.conf" "$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
battery Discharging 1000000 20000000
ok "below the reserve there is no time left to give" "0" "$(left)"
ok "and time says nothing" "" "$($CLI time)"
ok "but a full charge still has its figure" "true" \
  "$($CLI json | jq -r '.now.atRateSeconds > 13000')"

echo "== near the end, the gauge's readings decide =="
# Half an hour of 1 Wh each 180 s (20 W by the energy steps) while the gauge
# reads 15 W, ending at 10 % and at 50 %. To UPower's 2 %, 1.49 Wh less.
reset_history
for i in $(seq 10 -1 0); do row $((i * 180)) D $((7448000 + i * 1000000)) 15000000; done
sort_history
battery Discharging 7448000 15000000
ok "at 10 %, at the readings' 15 W" "true" "$(near 1430 "$(left)")"
reset_history
for i in $(seq 10 -1 0); do row $((i * 180)) D $((37240000 + i * 1000000)) 15000000; done
sort_history
battery Discharging 37240000 15000000
ok "at 50 %, at the energy's 20 W" "true" "$(near 6435 "$(left)")"
reset_history
for i in $(seq 10 -1 0); do row $((i * 180)) D $((7448000 + i * 1000000)) 0; done
sort_history
battery Discharging 7448000 0
ok "a gauge with no readings: the energy's" "true" "$(near 1072 "$(left)")"

echo "== a suspend in the middle =="
# Same energy, same start and end, but two hours of nothing between.
reset_history
for i in $(seq 30 -1 0); do row $((i * 60 + 7200)) D $(( 60000000 - (30 - i) * 333333 )); done
for i in $(seq 30 -1 0); do row $((i * 60)) D $(( 50000000 - (30 - i) * 333333 )); done
sort_history
wall=$($CLI json | jq -r '.sessions[0].wall')
awake=$($CLI json | jq -r '.sessions[0].awake')
ok "wall clock spans the suspend" "9000" "$wall"
ok "runtime does not" "3600" "$awake"
contains "the suspend is not counted as cheap" "true" \
  "$(awk -v a="$awake" -v w="$wall" 'BEGIN { print (a < w) ? "true" : "false" }')"

echo "== a charge in the middle splits the run =="
reset_history
for i in $(seq 20 -1 0); do row $((i * 60 + 3000)) D $(( 60000000 - (20 - i) * 300000 )); done
for i in $(seq 20 -1 0); do row $((i * 60 + 1500)) C $(( 54000000 + (20 - i) * 400000 )); done
for i in $(seq 20 -1 0); do row $((i * 60)) D $(( 62000000 - (20 - i) * 300000 )); done
sort_history
ok "two runs, not one" "2" "$($CLI json --sessions 20 | jq '[.sessions[]] | length')"

echo "== a battery taken out in the middle splits the run =="
# Two batteries at 9 W; at minute 30 the one that comes out (27.75 Wh) is
# swapped while the one inside runs the computer. Its energy is not used.
reset_history
for i in $(seq 30 -1 0); do row $((i * 60 + 1860)) D $(( 80000000 - (30 - i) * 150000 )) 9000000 102230000; done
for i in $(seq 30 -1 0); do row $((i * 60)) D $(( 52250000 - (31 + 30 - i) * 150000 )) 9000000 74480000; done
sort_history
ok "  two runs, not one" "2" "$($CLI json --sessions 20 | jq '[.sessions[]] | length')"
ok "  each at 9 W" "9 9" "$($CLI json --sessions 20 | jq -r '[.sessions[].watts | round] | join(" ")')"

echo "== charging =="
reset_history
for i in $(seq 20 -1 0); do row $((i * 60)) C $(( 30000000 + (20 - i) * 900000 )) 54000000; done
sort_history
battery Charging 48000000 54000000
now=$($CLI json | jq -c '.now')
ok "state is charging" "\"C\"" "$(jq -c '.state' <<<"$now")"
ok "no time-left while charging" "0" "$(jq -c '.timeLeft' <<<"$now")"
ok "no full-charge projection while charging" "0" "$(jq -c '.atRateSeconds' <<<"$now")"
contains "there is a time to full" "true" \
  "$(jq -r '.timeToFull > 0' <<<"$now")"
ok "the fill rate is measured, not the drain average" "54" \
  "$(jq -r '.chargeWatts | round' <<<"$now")"
ok "and that is what gets shown" "54" "$(jq -r '.displayWatts | round' <<<"$now")"
ok "a measured figure, which moves with the record" "false" "$(jq -r '.displayLive' <<<"$now")"

contains "status quotes the fill rate, not the drain average" "54.00 W" "$($CLI status)"
ok "time: the time to full, what json says" "full $(jq -r '.timeToFull' <<<"$now")" "$($CLI time)"
contains "status says what it is doing" "Charging" "$($CLI status)"
contains "no projection from charging alone" "not enough history yet" "$($CLI status)"

echo "== plugged in and full =="
battery Full 74480000 0
now=$($CLI json | jq -c '.now')
ok "state is full" "\"F\"" "$(jq -c '.state' <<<"$now")"
ok "nothing is being drawn" "0" "$(jq -r '.displayWatts | round' <<<"$now")"
ok "the reading as it is, which the bar takes live" "true" "$(jq -r '.displayLive' <<<"$now")"
ok "no time to full" "0" "$(jq -c '.timeToFull' <<<"$now")"
ok "full: time says nothing" "" "$($CLI time)"

echo "== a charge-reporting battery =="
reset_history
rm -rf -- "$BATTERYLIFE_POWER_SUPPLY_DIR"
dir="$BATTERYLIFE_POWER_SUPPLY_DIR/BAT0"
mkdir -p -- "$dir"
printf 'Battery\n' >"$dir/type"
printf '1\n' >"$dir/present"
printf 'Discharging\n' >"$dir/status"
printf '3000000\n' >"$dir/charge_now"      # 3 Ah
printf '5000000\n' >"$dir/charge_full"     # 5 Ah
printf '5000000\n' >"$dir/charge_full_design"
printf '1000000\n' >"$dir/current_now"     # 1 A
printf '15000000\n' >"$dir/voltage_now"    # 15 V
ok "uAh becomes uWh at the pack voltage" "45000000" "$($CLI sample --print | cut -f4)"
ok "uA becomes uW the same way" "15000000" "$($CLI sample --force --print | cut -f6)"

echo "== a device battery is not the system battery =="
mkdir -p -- "$BATTERYLIFE_POWER_SUPPLY_DIR/hidpp_battery_0"
printf 'Battery\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/hidpp_battery_0/type"
printf 'Device\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/hidpp_battery_0/scope"
printf '1\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/hidpp_battery_0/present"
printf '50\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/hidpp_battery_0/capacity"
ok "a mouse is skipped" "45000000" "$($CLI sample --force --print | cut -f4)"

echo "== two batteries, read as one =="
# A ThinkPad's: one inside and one that comes out. The firmware empties the
# one that comes out first, and the one inside waits, not charging.
reset_history
rm -rf -- "$BATTERYLIFE_POWER_SUPPLY_DIR"
battery "Not charging" 20000000 0 23000000
dir="$BATTERYLIFE_POWER_SUPPLY_DIR/BAT1"
mkdir -p -- "$dir"
printf 'Battery\n' >"$dir/type"
printf '1\n' >"$dir/present"
printf 'Discharging\n' >"$dir/status"
printf '30000000\n' >"$dir/energy_now"
printf '45000000\n' >"$dir/energy_full"
printf '48000000\n' >"$dir/energy_full_design"
printf '%s\n' -9000000 >"$dir/power_now"
printf '66\n' >"$dir/capacity"
printf '120\n' >"$dir/cycle_count"
row=$($CLI sample --print)
ok "both batteries' energy" "50000000" "$(cut -f4 <<<"$row")"
ok "  their size together" "68000000" "$(cut -f5 <<<"$row")"
ok "  the draw of the one being emptied" "9000000" "$(cut -f6 <<<"$row")"
ok "  discharging, as one is" "D" "$(cut -f2 <<<"$row")"
ok "  the charge of the two" "74" "$(cut -f3 <<<"$row")"
contains "each one's cycles" "551 and 120" "$($CLI health)"
contains "  and their design size" "of 138.1 Wh design" "$($CLI health)"
printf 'Charging\n' >"$dir/status"
ok "one charging: charging" "C" "$($CLI sample --force --print | cut -f2)"
printf 'Full\n' >"$dir/status"; printf 'Full\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/BAT0/status"
ok "both full: full" "F" "$($CLI sample --force --print | cut -f2)"
printf 'Not charging\n' >"$BATTERYLIFE_POWER_SUPPLY_DIR/BAT0/status"
ok "one held: not charging" "N" "$($CLI sample --force --print | cut -f2)"
ok "no UPower history for the two together" "1" "$($CLI import >/dev/null 2>&1; echo $?)"
rm -rf -- "$BATTERYLIFE_POWER_SUPPLY_DIR"

echo "== a battery listed but not there =="
# A Surface Book's base, taken off: its driver keeps BAT2 listed, with
# present 0 and nothing else to read.
reset_history
battery Discharging 12000000 6000000 18000000
dir="$BATTERYLIFE_POWER_SUPPLY_DIR/BAT2"
mkdir -p -- "$dir"
printf 'Battery\n' >"$dir/type"
printf '0\n' >"$dir/present"
row=$($CLI sample --print)
ok "the one there is read" "D 12000000 18000000 6000000" "$(cut -f2,4- <<<"$row" | tr '\t' ' ')"
rm -rf -- "$BATTERYLIFE_POWER_SUPPLY_DIR"

echo "== the shape of the day and the week =="
battery Discharging 35590000 18981000
reset_history
for i in $(seq 30 -1 0); do row $((i * 60)) D $(( 40000000 - (30 - i) * 300000 )); done
sort_history
ok "twenty-four hours, always" "24" "$($CLI json | jq '.hours | length')"
ok "seven days when seven are asked for" "7" "$($CLI json --days 7 | jq '.days | length')"
ok "an untouched hour reads as untouched" "0" \
  "$($CLI json | jq '[.hours[] | select(.awake == 0)] | length > 0 | if . then 0 else 1 end')"

echo "== settings =="
ok "a default is returned" "300" "$($CLI config GAP_SECONDS)"
ok "the estimate's half-life is five minutes" "300" "$($CLI config RESPONSE_SECONDS)"
ok "a set value comes back" "120" "$($CLI set GAP_SECONDS 120 >/dev/null && $CLI config GAP_SECONDS)"
ok "an unknown key is refused" "1" "$($CLI set NONSENSE 1 >/dev/null 2>&1; echo $?)"
ok "a non-numeric value is refused" "1" "$($CLI set GAP_SECONDS abc >/dev/null 2>&1; echo $?)"
contains "the config listing names every key" "RESPONSE_SECONDS" "$($CLI config)"
$CLI set GAP_SECONDS 300 >/dev/null

echo "== retention and forgetting =="
mkdir -p -- "$DAYS"
: >"$DAYS/2001-01-01.tsv"
$CLI prune
ok "history past the horizon is dropped" "1" \
  "$([[ -e $DAYS/2001-01-01.tsv ]] && echo 0 || echo 1)"
: >"$DAYS/2001-01-02.tsv"
$CLI forget 2001-01-02 >/dev/null
ok "a named day can be forgotten" "1" \
  "$([[ -e $DAYS/2001-01-02.tsv ]] && echo 0 || echo 1)"
$CLI forget all >/dev/null
ok "and so can all of it" "0" "$(cat "$DAYS"/*.tsv 2>/dev/null | wc -l)"

echo "== json stays json with nothing in it =="
ok "an empty history still parses" "0" "$($CLI json >/dev/null 2>&1; echo $?)"
ok "and reports no runs" "0" "$($CLI json | jq '.sessions | length')"

echo
if ((fail == 0)); then
  printf 'all pass (%d checks)\n' "$pass"
else
  printf '%d passed, %d FAILED\n' "$pass" "$fail" >&2
  exit 1
fi
