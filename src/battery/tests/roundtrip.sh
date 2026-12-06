#!/bin/bash
#
# batterylife — end-to-end tests against a fake battery and a written history.
#
# Nothing here touches the real machine: the battery is a directory of files,
# and config and history are redirected into a temporary tree. That is what
# makes the awkward cases testable at all — a battery cannot be asked to be
# at 3% and charging on demand, and a suspend cannot be arranged to order.
#
#   bash src/battery/tests/roundtrip.sh

set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd -- "$HERE/../../.." && pwd)
# nova-battery, built here where cargo is (as tests/unit builds its Rust), or
# the one BATTERYLIFE_CLI names. A relative CARGO_TARGET_DIR (the package's
# check() exports target) made whole first, as cargo reads it here: cargo
# runs in $ROOT below, and the program is run from here.
if [[ -n ${CARGO_TARGET_DIR:-} && $CARGO_TARGET_DIR != /* ]]; then
  export CARGO_TARGET_DIR=$PWD/$CARGO_TARGET_DIR
fi
if [[ -z ${BATTERYLIFE_CLI:-} ]] && command -v cargo >/dev/null; then
  (cd -- "$ROOT" && cargo build --quiet --package nova-battery) || exit 1
fi
CLI=${BATTERYLIFE_CLI:-${CARGO_TARGET_DIR:-$ROOT/target}/debug/nova-battery}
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
STATE="$XDG_STATE_HOME/nova-batterylife"

# The start the computer is in, and when it began (the kernel's btime), and
# a journal of the starts before it: the machine's own are never read. The
# journal stub answers from $FIXTURE/journal: boots.json for --list-boots,
# and for a start <id>, pid1.<id> where its system part can be read and
# how.<id> for the last shutdown or sleep message it holds.
export BATTERYLIFE_BOOT_ID="$FIXTURE/boot_id" BATTERYLIFE_PROC_STAT="$FIXTURE/stat"
printf 'now\n' >"$BATTERYLIFE_BOOT_ID"
printf 'btime %s\n' "$(date +%s)" >"$BATTERYLIFE_PROC_STAT"
mkdir -p -- "$FIXTURE/bin" "$FIXTURE/journal"
cat >"$FIXTURE/bin/journalctl" <<'STUB'
#!/bin/bash
dir=${0%/bin/journalctl}/journal boot='' what=end
echo "$*" >>"${dir%/journal}/journal-calls"
while (($#)); do
  case $1 in
  --list-boots) what=boots ;;
  -b) boot=$2; shift ;;
  _PID=1) what=pid1 ;;
  --output-fields=MESSAGE_ID) what=how ;;
  esac
  shift
done
case $what in
boots) cat -- "$dir/boots.json" 2>/dev/null ;;
pid1) cat -- "$dir/pid1.$boot" 2>/dev/null ;;
how) cat -- "$dir/how.$boot" 2>/dev/null ;;
esac
exit 0
STUB
chmod +x "$FIXTURE/bin/journalctl"
# The charge limit, as `nova battery limit --json` says it: none, unless
# $FIXTURE/limit.json says another. The machine's own limit (its
# nova-battery-limit on PATH) would move the charge shown on the learned
# scale.
cat >"$FIXTURE/bin/nova-battery-limit" <<'STUB'
#!/bin/bash
cat -- "${0%/bin/nova-battery-limit}/limit.json" 2>/dev/null || echo '{"kind":"none","on":false}'
STUB
chmod +x "$FIXTURE/bin/nova-battery-limit"
limit_80() {
  printf '%s\n' '{"kind":"threshold","on":true,"limit":80,"start":75,"lowest":50,"highest":99}' >"$FIXTURE/limit.json"
}
export PATH="$FIXTURE/bin:$PATH"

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
  printf 'Maker\n' >"$dir/manufacturer"
  printf 'Pack 1\n' >"$dir/model_name"
  printf '%s\n' "${SERIAL:-2895}" >"$dir/serial_number"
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
ok "a full charge is 74.48/20 hours, to UPower's 2 %, as the headline's" "3h 38m" \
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

echo "== where the battery runs out =="
# A new record, as on a new install: its first sample has nothing before
# its start to judge a start by, and leaves the journal alone.
reset_history
rm -f -- "$STATE/start" "$FIXTURE/journal-calls"
battery Discharging 35590000 18981000
$CLI sample >/dev/null
ok "a new record's first sample reads no journal" "0" "$(cat -- "$FIXTURE/journal-calls" 2>/dev/null | wc -l)"
# The P1's of 29 November: on battery from full, its gauge at 11 % (10.28 of
# 90.33 Wh) when the journal stops, with no shutdown and no sleep; the next
# start, with the charger in, reads 0.27 Wh. Its start began ten minutes
# before its first sample, at 34.66 W in.
NOW=$(date +%s)
ID="Maker Pack_1 2895 90090000"
# The start before (b1) and this one (b2); <how> is b1's last shutdown or
# sleep message, "" for none. What DEATHS held is gone, but for the rows in
# PRIOR (lines), as if learned before.
PRIOR=''
starts() { # end start how [readable]
  local end=$1 start=$2
  rm -rf -- "$FIXTURE/journal" "$STATE/deaths.tsv" "$STATE/empty"
  mkdir -p -- "$FIXTURE/journal" "$STATE"
  [[ -z $PRIOR ]] || printf '%s\n' "$PRIOR" >"$STATE/deaths.tsv"
  printf '[{"boot_id":"b0","first_entry":%s,"last_entry":%s},{"boot_id":"b1","first_entry":%s,"last_entry":%s},{"boot_id":"b2","first_entry":%s,"last_entry":%s}]\n' \
    "$(((end - 90000) * 1000000))" "$(((end - 86400) * 1000000))" "$(((end - 30000) * 1000000))" \
    "$((end * 1000000))" "$((start * 1000000))" "$((NOW * 1000000))" >"$FIXTURE/journal/boots.json"
  [[ ${4:-yes} == no ]] || printf 'x systemd[1]: Started.\n' >"$FIXTURE/journal/pid1.b1"
  [[ -z $3 ]] || printf '%s\n' "$3" >"$FIXTURE/journal/how.b1"
  printf 'btime %s\n' "$start" >"$BATTERYLIFE_PROC_STAT"
  printf 'b2\n' >"$BATTERYLIFE_BOOT_ID"
  printf 'b1\t%s\n' "${5:-$ID}" >"$STATE/start"
}
# The run before: a reading a minute to the last one at <ago> seconds before
# now, falling to <energy> of 90.33 Wh at 16 W, on battery or as <state>.
run_to() { # ago energy [state]
  local i
  reset_history
  for i in $(seq 30 -1 0); do row $(($1 + i * 60)) "${3:-D}" $(($2 + i * 267000)) 16000000 90330000; done
  sort_history
}
learned() { cat -- "$STATE/empty" 2>/dev/null | awk -F'\t' -v key="$1" '$1 == key { print $2 }'; }
kinds() { cut -f5 "$STATE/deaths.tsv" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
woke=8811e6df2a8e40f58a94cea26f8ebf14
shutdown=98268866d1d54a499c4e98921d93bc40

# One start after the run: its first sample, as the battery reads then.
# <start> is when it began, seconds before now; the journal of the one
# before ended END_AGO seconds before now (9876, 24 s after the run's last
# reading).
END_AGO=9876
after() { # state energy power start how [readable] [battery-id]
  starts $((NOW - END_AGO)) $((NOW - $4)) "$5" "${6:-yes}" "${7:-$ID}"
  battery "$1" "$2" "$3" 91120000
  $CLI sample >/dev/null
}

run_to 9900 10280000
after Charging 270000 34658000 600 $woke
ok "it ran out: the gauge's reading at its last sample is kept" "11.38" "$(cut -f2 "$STATE/deaths.tsv")"
ok "  with the battery's energy, size, the kind, and maker, model, serial and design" \
  "10280000 90330000 death $ID" "$(cut -f3- "$STATE/deaths.tsv" | tr '\t' ' ')"
ok "  dated by that last reading" "$((NOW - 9900))" "$(cut -f1 "$STATE/deaths.tsv")"
ok "one death alone moves nothing: no scale, no hibernate of Nova's" "|" "$($CLI empty)|$(learned hibernate)"
ok "  for Settings" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
ok "  the run that ran out ends at the gauge's 11 %" "11" "$($CLI json | jq '.sessions[0].endPct')"
ok "  and a full charge is what it gives, to UPower's 2 %" "true" \
  "$($CLI json | jq '.sessions[0] | (.fullSeconds - 90330000 * 0.98 / (.wh * 1000000 / .awake)) | fabs < 60')"
ok "the next sample learns nothing more" "1" "$($CLI sample --force >/dev/null; wc -l <"$STATE/deaths.tsv")"

# Another death of it, within 3 points (11.00 %, a week before): the two
# agree, and the scale moves.
PRIOR="$((NOW - 7 * 86400))	11.00	9936300	90330000	death	$ID"
run_to 9900 10280000
after Charging 270000 34658000 600 $woke
ok "two deaths that agree: what Nova counts as empty, their median" "11.19 2" "$($CLI empty) $(learned runs)"
ok "  and it hibernates at 2 % of what is above it" "12.97" "$(learned hibernate)"
ok "  for Settings" '{"percent":11.19,"runs":2,"hibernate":12.97}' "$($CLI empty --json)"
ok "  the run that ran out ends at 0 %" "0" "$($CLI json | jq '.sessions[0].endPct')"
ok "  a full charge to where Nova hibernates" "true" \
  "$($CLI json | jq '.sessions[0] | (.fullSeconds - 90330000 * (1 - 0.1297) / (.wh * 1000000 / .awake)) | fabs < 60')"
contains "  health says it" "at 11% on its gauge, where it ran out (2 times)" "$($CLI health)"
contains "  and where Nova hibernates" "Hibernate  at 13% on its gauge" "$($CLI health)"
# The P1's of 28 November besides: a stop at 13.4 % with a video starting,
# no shutdown, and 5.9 % at rest twelve minutes later: a near miss, within
# 5 points of the point learned.
PRIOR+=$'\n'"$((NOW - 86400))	13.40	12104220	90330000	near	$ID"
run_to 9900 10280000
after Charging 270000 34658000 600 $woke
ok "  a near miss within 5 points above it: the scale stays, Nova hibernates above it" "11.19 14.40" \
  "$(learned empty) $(learned hibernate)"
PRIOR="$((NOW - 7 * 86400))	11.00	9936300	90330000	death	$ID"$'\n'"$((NOW - 86400))	20.00	18066000	90330000	near	$ID"
run_to 9900 10280000
after Charging 270000 34658000 600 $woke
ok "  one far above it (a crash at 20 %): no part in it" "11.19 12.97" "$(learned empty) $(learned hibernate)"
# A death 11 points off the one before: a freeze at 22 % that drained on,
# taken for a death. Neither agrees with the other: nothing.
PRIOR="$((NOW - 7 * 86400))	22.00	19872600	90330000	death	$ID"
run_to 9900 10280000
after Charging 270000 34658000 600 $woke
ok "two deaths that do not agree (a freeze at 22 % among them): nothing" "|" "$($CLI empty)|$(learned hibernate)"
PRIOR=''

run_to 9900 10280000
after Charging 5500000 34658000 600 $woke
ok "charged for the ten minutes since the start: counted back, it was empty" "death" "$(kinds)"
# A crash at 20 % (18.07 Wh), back a minute later, and a 90 W charger in
# then: counted back over the 15 minutes to the first sample, at 90 W all
# along, it would be empty. The first reading as read, 20 %, says not.
run_to 1000 18066000
END_AGO=976 after Charging 18066000 90000000 916 $woke
ok "a crash at 20 %, a fast charger in at once: no death, the reading as read is 20 %" "" "$(kinds)"
run_to 9900 10280000
after Charging 270000 34658000 600 $shutdown
ok "a shutdown at the end of the start before: nothing learned" "" "$(kinds)"
run_to 9900 10280000
after Charging 270000 34658000 600 6bbd95ee977941e497c48be27c254128
ok "a sleep at its end (drained asleep, or a crash in it): nothing" "" "$(kinds)"
run_to 9900 10280000
after Charging 270000 34658000 600 "" no
ok "a journal whose system part it cannot read: nothing" "" "$(kinds)"
run_to 10500 10280000
after Charging 270000 34658000 600 $woke
ok "the record stopped minutes before the journal: nothing" "" "$(kinds)"
run_to 9900 10280000
after Charging 10400000 34658000 20 $woke
ok "a crash, the charge where it was: nothing" "" "$(kinds)"
run_to 9900 10280000
after Charging 5400000 34658000 20 $woke
ok "  where the gauge set itself right, at rest, to what was left (6 %): a near miss" "near" "$(kinds)"
ok "  which on a battery with no empty point learned moves nothing" "|" "$($CLI empty)|$(learned hibernate)"
run_to 9900 10280000
after Charging 9000000 34658000 20 $woke
ok "  nor is one at 10 % at rest a near miss: more than 8 % is no cut-off's" "" "$(kinds)"
run_to 9900 10280000
after Discharging 1400000 16000000 600 $woke
ok "a start on battery, counted back to it: 4 Wh then, more than an empty one's" "near" "$(kinds)"
# A stop at 17.7 %, and a start on battery 25 minutes before its first
# reading of 3 Wh: counted back at 16 W, 9.7 Wh (10.6 %) at the start, more
# than a near miss leaves.
run_to 9900 16000000
after Discharging 3000000 16000000 1500 $woke
ok "  but 10.6 % then is no near miss: more than 8 % left" "" "$(kinds)"
run_to $((5 * 86400)) 10280000
starts $((NOW - 5 * 86400 + 24)) $((NOW - 600)) $woke
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "off for five days after a crash: drained off, nothing" "" "$(kinds)"
run_to 9900 10280000 C
after Charging 270000 34658000 600 $woke
ok "plugged in at the end: nothing" "" "$(kinds)"
run_to 9900 30000000
after Charging 270000 34658000 600 $woke
ok "at 33 %: not the battery running out" "" "$(kinds)"
run_to 9900 10280000
after Charging 270000 34658000 600 $woke yes "Maker Pack_1 1111 90090000"
ok "another battery in it since: nothing" "" "$(kinds)"

# Starts as the kernel and the journal name them: the kernel's boot id
# with hyphens, the journal's without, the start file as written before
# with them too.
uuid() { printf '%s-%s-%s-%s-%s\n' "${1:0:8}" "${1:8:4}" "${1:12:4}" "${1:16:4}" "${1:20:12}"; }
BX=00000000000040008000000000000001 B0=00000000000040008000000000000002
B1=00000000000040008000000000000003 B2=00000000000040008000000000000004
# <bX>, <b0> that ran out at <end>, <b1> from <b1start> to <b1end>, ended as
# <b1how>, and <b2>, this one, from <b2start>; the start file names <since>.
four_starts() { # end b1start b1end b1how b2start since
  rm -rf -- "$FIXTURE/journal" "$STATE/deaths.tsv" "$STATE/empty"
  mkdir -p -- "$FIXTURE/journal" "$STATE"
  printf '[{"boot_id":"%s","first_entry":%s,"last_entry":%s},{"boot_id":"%s","first_entry":%s,"last_entry":%s},{"boot_id":"%s","first_entry":%s,"last_entry":%s},{"boot_id":"%s","first_entry":%s,"last_entry":%s}]\n' \
    $BX "$((($1 - 90000) * 1000000))" "$((($1 - 86400) * 1000000))" \
    $B0 "$((($1 - 30000) * 1000000))" "$(($1 * 1000000))" \
    $B1 "$(($2 * 1000000))" "$(($3 * 1000000))" \
    $B2 "$(($5 * 1000000))" "$((NOW * 1000000))" >"$FIXTURE/journal/boots.json"
  printf 'x\n' >"$FIXTURE/journal/pid1.$B0"
  printf 'x\n' >"$FIXTURE/journal/pid1.$B1"
  [[ -z $4 ]] || printf '%s\n' "$4" >"$FIXTURE/journal/how.$B1"
  printf 'btime %s\n' "$5" >"$BATTERYLIFE_PROC_STAT"
  uuid $B2 >"$BATTERYLIFE_BOOT_ID"
  printf '%s\t%s\n' "$(printf '%s' "$6" | tr -d '\n')" "$ID" >"$STATE/start"
}
# b0 ran out at 11 %; b1 was started and shut down without Battery Life
# (stopped at the login screen), then b2 on the charger.
run_to 1000 10280000
four_starts $((NOW - 976)) $((NOW - 960)) $((NOW - 700)) $shutdown $((NOW - 600)) "$(uuid $BX)"
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "the kernel's boot id with hyphens: the start before the last one sampled is found" "11.38 death" "$(cut -f2,5 "$STATE/deaths.tsv" | tr '\t' ' ')"
ok "  and this start is written as the journal names it" "$B2" "$(cut -f1 "$STATE/start")"
# b0 ran out at 11 %; b1, its retry, failed in its boot spike seconds in,
# with no reading of its own, then b2 on the charger: one death, not two.
run_to 1000 10280000
four_starts $((NOW - 976)) $((NOW - 900)) $((NOW - 890)) "" $((NOW - 600)) $BX
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "a start that failed in its boot spike after it: the same last reading, one death" "1|" \
  "$(wc -l <"$STATE/deaths.tsv")|$($CLI empty)"
# The P1's of 26 November: b0 rebooted at 11 % (its journal ends with the
# shutdown), and b1 died in its boot spike four seconds in, with no reading
# of its own; then b2 on the charger. b1 ran out, by b0's last reading.
run_to 1000 10280000
four_starts $((NOW - 976)) $((NOW - 950)) $((NOW - 946)) "" $((NOW - 600)) $BX
printf '%s\n' $shutdown >"$FIXTURE/journal/how.$B0"
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "a reboot, then a start that died in its boot spike: that start's death" "11.38 death" \
  "$(cut -f2,5 "$STATE/deaths.tsv" | tr '\t' ' ')"

# The first start's look-back finds what the start's own check does.
run_to 9900 10280000
starts $((NOW - 9876)) $((NOW - 600)) $woke
printf 'now\n' >"$BATTERYLIFE_BOOT_ID"
rm -f -- "$STATE/start"
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "Battery Life's first start looks back over this battery's record" "11.38 death" "$(cut -f2,5 "$STATE/deaths.tsv" | tr '\t' ' ')"
run_to 9900 10280000
starts $((NOW - 9876)) $((NOW - 600)) $woke
printf 'now\n' >"$BATTERYLIFE_BOOT_ID"
rm -f -- "$STATE/start"
row 20000 D 30000000 16000000 62000000
sort_history
battery Charging 270000 34658000 91120000
$CLI sample >/dev/null
ok "  as far back as it is this battery's" "death" "$(kinds)"
# An 87 Wh battery ran out (b0), was charged and ran (b1), and was shut
# down; the battery in it now is another, of a size near enough (91 Wh)
# that only where its record began tells them apart.
reset_history
for i in $(seq 30 -1 0); do row $((20030 + i * 60)) D $((7000000 + i * 200000)) 16000000 87000000; done
for i in $(seq 0 5 50); do row $((18990 - i * 60)) C $((200000 + i * 500000)) 30000000 87000000; done
sort_history
rm -rf -- "$FIXTURE/journal" "$STATE/deaths.tsv" "$STATE/empty" "$STATE/start"
mkdir -p -- "$FIXTURE/journal"
printf '[{"boot_id":"b0","first_entry":%s,"last_entry":%s},{"boot_id":"b1","first_entry":%s,"last_entry":%s},{"boot_id":"b2","first_entry":%s,"last_entry":%s}]\n' \
  "$(((NOW - 30000) * 1000000))" "$(((NOW - 20000) * 1000000))" "$(((NOW - 19000) * 1000000))" \
  "$(((NOW - 5000) * 1000000))" "$(((NOW - 600) * 1000000))" "$((NOW * 1000000))" >"$FIXTURE/journal/boots.json"
printf 'x\n' >"$FIXTURE/journal/pid1.b0"
printf 'x\n' >"$FIXTURE/journal/pid1.b1"
printf '%s\n' $woke >"$FIXTURE/journal/how.b0"
printf '%s\n' $shutdown >"$FIXTURE/journal/how.b1"
printf 'btime %s\n' "$((NOW - 600))" >"$BATTERYLIFE_PROC_STAT"
printf 'now\n' >"$BATTERYLIFE_BOOT_ID"
SERIAL=1111 battery Charging 30000000 34658000 91120000
$CLI sample >/dev/null
ok "  where another battery ran out before this one went in: nothing" "" "$(kinds)"

# Deaths of this battery, and others that do not count.
reset_history
printf '%s\n' "1	10.00	9000000	90000000	death	$ID" "2	40.00	36000000	90000000	death	$ID" \
  "3	11.00	9900000	90000000	death	Other 1" "4	11.00	9900000	72000000	death	$ID" \
  "5	11.00	9900000	90000000	death	$ID" "6	12.00	10800000	90000000	death	$ID" \
  "7	11.50	10350000	90000000	death	$ID" "8	13.00	11700000	90000000	death	$ID" \
  "9	24.00	21600000	90000000	death	$ID" >"$STATE/deaths.tsv"
starts_again() { printf 'b%s\n' "$RANDOM" >"$BATTERYLIFE_BOOT_ID"; printf 'b1\t%s\n' "$ID" >"$STATE/start"; }
battery Discharging 45000000 16000000 90000000
starts_again
$CLI sample --force >/dev/null
ok "the median of this battery's last five that agree, none above 25 %" "11.75 4" "$(learned empty) $(learned runs)"
ok "  hibernating above the highest within 5 points of it; the one far off has no part" "14.00" "$(learned hibernate)"
printf '[UPower]\nCriticalPowerAction=Ignore\n' >"$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
starts_again
$CLI sample --force >/dev/null
ok "UPower's critical action Ignore: Nova does none either" "11.75 " "$(learned empty) $(learned hibernate)"
rm -f -- "$BATTERYLIFE_UPOWER_DIR/UPower.conf.d/50-local.conf"
battery Discharging 36000000 16000000 72000000
$CLI sample --force >/dev/null
ok "a gauge that relearned its size: the runs of its old size go, the one of its new is alone" "|" \
  "$(learned empty)|$(learned hibernate)"
battery Discharging 45000000 16000000 90000000
$CLI sample --force >/dev/null
ok "  and back, back" "11.75" "$(learned empty)"
SERIAL=1111 battery Discharging 45000000 16000000 90000000
starts_again
$CLI sample --force >/dev/null
ok "another battery put in: nothing learned of it" "" "$($CLI empty)"
ok "  the empty point is gone from the file" "" "$(learned empty)"
battery Discharging 45000000 16000000 90000000
starts_again
$CLI sample --force >/dev/null
ok "  and this one's back with it" "11.75" "$(learned empty)"

# The file is for one battery, and every reader checks: one put in while
# Battery Life was off (nothing wrote the file since) is not served it.
cp -- "$STATE/empty" "$FIXTURE/empty-kept"
SERIAL=1111 battery Discharging 45000000 16000000 90000000
ok "a file for another battery: nova battery empty serves nothing" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
ok "  nor does the charge go by it" "50" "$($CLI json | jq '.now.percent')"
battery Discharging 45000000 16000000 99000000
ok "  nor for this one, its size by the gauge since 10 % off" "" "$($CLI empty)"
battery Discharging 45000000 16000000 90000000
ok "  this one, as it was: served" "11.75" "$($CLI empty)"
# Anything of the user's can write the file: what is out of bounds is none.
printf 'battery\t%s\nfull\t90000000\nempty\t40\nhibernate\t99\n' "$ID" >"$STATE/empty"
ok "a point above 25 %, and a hibernate at 99 %: neither" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
printf 'battery\t%s\nfull\t90000000\nempty\t12\nruns\t2\nhibernate\t11\n' "$ID" >"$STATE/empty"
ok "  a hibernate below the empty point: none" '{"percent":12,"runs":2,"hibernate":0}' "$($CLI empty --json)"
printf 'battery\t%s\nfull\t90000000\nhibernate\t16\n' "$ID" >"$STATE/empty"
ok "  a hibernate with no empty point: none" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
printf 'battery\t%s\nfull\t90000000\nempty\tbanana\nhibernate\t-3\n' "$ID" >"$STATE/empty"
ok "  no number: none" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
cp -- "$FIXTURE/empty-kept" "$STATE/empty"

ok "forget empty: this battery's runs go" "Forgot where this battery runs out." "$($CLI forget empty)"
ok "  another's stay" "Other 1" "$(cut -f6 "$STATE/deaths.tsv")"
ok "  and the gauge's zero is empty again" "" "$($CLI empty)"
ok "  for Settings too" '{"percent":0,"runs":0,"hibernate":0}' "$($CLI empty --json)"
ok "  and asked again, it says there is nothing to forget" "Nothing was learned of where this battery runs out." \
  "$($CLI forget empty)"
rm -f -- "$STATE/deaths.tsv" "$STATE/empty"

echo "== the charge and the time left, to where it runs out =="
# As the time left above: 20 W, half of 74.48 Wh, 6703 s to empty, with
# this battery seen to run out at 10 % and Nova to hibernate at 11.8 %.
reset_history
for i in $(seq 10 -1 0); do row $((i * 180)) D $((37240000 + i * 1000000)); done
sort_history
battery Discharging 37240000 20000000
printf 'battery\t%s\nfull\t74480000\nempty\t10.00\nruns\t1\nhibernate\t11.80\n' "$ID" >"$STATE/empty"
ok "the charge shown runs from there: 50 % of the gauge is 44 %" "44 50" \
  "$($CLI json | jq -r '"\(.now.percent) \(.now.gaugePercent)"')"
ok "  as status says" "44%" "$($CLI status | awk 'NR == 1 { print $1 }')"
ok "the time left is to where Nova hibernates" "true" "$(near 5121 "$(left)")"
read -r kind seconds < <($CLI time)
ok "  as time says" "left true" "$kind $(near "$(left)" "$seconds")"
printf 'battery\t%s\nfull\t74480000\nempty\t10.00\nruns\t1\n' "$ID" >"$STATE/empty"
ok "  and with no hibernate (UPower's Ignore), to where it runs out" "true" "$(near 5363 "$(left)")"
battery Discharging 7000000 20000000
ok "below it, 0 %, and no time left" "0 0" "$($CLI json | jq -r '"\(.now.percent) \(.now.timeLeft)"')"
# Under a limit of 80 %, the scale runs from there to the limit, which reads
# as itself: 50 % of the gauge is (50 - 10) / (80 - 10) of 80, 46 %.
battery Discharging 37240000 20000000
limit_80
ok "under a limit of 80 %, the charge shown runs from there to it" "46 50" \
  "$($CLI json | jq -r '"\(.now.percent) \(.now.gaugePercent)"')"
ok "  as status says" "46%" "$($CLI status | awk 'NR == 1 { print $1 }')"
rm -f -- "$STATE/empty" "$FIXTURE/limit.json"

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
# On the scale from where they run out, from their energy as UPower has it,
# to the hundredth (73.53 %), as the bar rounds it: not from the 74 rounded.
printf 'battery\tMaker Pack_1 2895 90090000 + - - - 48000000\nfull\t68000000\nempty\t11.18\nhibernate\t12.96\n' >"$STATE/empty"
ok "  shown from where the two run out" "70 74" "$($CLI json | jq -r '"\(.now.percent) \(.now.gaugePercent)"')"
limit_80
ok "  and up to a limit of 80 %" "72 74" "$($CLI json | jq -r '"\(.now.percent) \(.now.gaugePercent)"')"
rm -f -- "$STATE/empty" "$FIXTURE/limit.json"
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
printf '1	11.00	9900000	90000000	death	x
' >"$STATE/deaths.tsv"
printf 'empty	11.00
' >"$STATE/empty"
$CLI forget all >/dev/null
ok "and so can all of it" "0" "$(cat "$DAYS"/*.tsv 2>/dev/null | wc -l)"
ok "  where the battery runs out with it, and the start it was last looked at" "gone" \
  "$([[ -e $STATE/deaths.tsv || -e $STATE/empty || -e $STATE/start ]] && echo kept || echo gone)"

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
