#!/usr/bin/env bats

# nova-battery from end to end, on a battery made of files: what it notes,
# what that costs, and what it says.

load ../test_helper

setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-battery)
  else
    # One left in target/ would be of other code.
    export UNBUILT=1
  fi
}

setup() {
  [[ -z ${UNBUILT:-} ]] || needs "cargo, to build nova-battery"
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_POWER_SUPPLY="$SCRATCH/supply" NOVA_CGROUP="$SCRATCH/cgroup" NOVA_DRM_PATH="$SCRATCH/drm" TZ=UTC
  nova_battery=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-battery
  record=$HOME/.local/state/nova/batterylife
  today=$(date +%F)
  for pair in type=Battery status=Discharging capacity=62 energy_now=25000000 energy_full=40500000 \
    energy_full_design=54700000 power_now=7200000 cycle_count=144; do
    write_file "$NOVA_POWER_SUPPLY/BAT0/${pair%%=*}" "${pair#*=}"
  done
  app="$NOVA_CGROUP/user.slice/user-$UID.slice/user@$UID.service/app.slice/app-Hyprland-firefox-1a2b.scope/cpu.stat"
}

teardown() { teardown_scratch; }

ran() { # all, firefox: processor time so far, in µs
  write_file "$NOVA_CGROUP/cpu.stat" "usage_usec $1"
  write_file "$app" "usage_usec $2"
}

energy() { write_file "$NOVA_POWER_SUPPLY/BAT0/energy_now" "$1"; }

# As if the last reading had been <seconds> ago.
ago() {
  awk -v OFS='\t' -v FS='\t' -v back="$1" '$1 == "at" || $1 == "row" { $2 -= back } $1 == "at" { $3 -= back } { print }' \
    "$XDG_RUNTIME_DIR/nova/batterylife" >"$SCRATCH/live"
  mv "$SCRATCH/live" "$XDG_RUNTIME_DIR/nova/batterylife"
}

# Readings on battery on the disk: a minute apart up to now, <minutes> of
# them, at <watts> down to the energy now.
history() { # minutes watts
  mkdir -p "$record"
  awk -v now="$(date +%s)" -v minutes="$1" -v watts="$2" 'BEGIN {
    for (m = minutes; m >= 0; m--) {
      energy = 25000000 + m * watts * 1000000 / 60
      printf "%d\tD\t%d\t%d\t40500000\t%d\t%d\n", now - m * 60, energy * 100 / 40500000, energy, watts * 1000000, m == minutes ? 0 : 60 } }' |
    while IFS= read -r line; do printf '%s\n' "$line" >>"$record/$(date -d "@${line%%$'\t'*}" +%F).tsv"; done
}

@test "readings wait in memory, and go to the disk ten minutes at a time" {
  ran 1000 100
  "$nova_battery" sample
  written=$(stat -c %Y.%s "$record/$today.tsv")
  for _ in 1 2 3; do
    ago 60
    "$nova_battery" sample
  done
  [ "$(stat -c %Y.%s "$record/$today.tsv")" = "$written" ]
  [ "$(grep -c ^row "$XDG_RUNTIME_DIR/nova/batterylife")" -eq 3 ]
  ago 600
  "$nova_battery" sample
  [ "$(cat "$record"/*.tsv | wc -l)" -eq 5 ]
  # The charger in, or the session's end, does not wait.
  write_file "$NOVA_POWER_SUPPLY/BAT0/status" Charging
  "$nova_battery" sample
  [ "$(cat "$record"/*.tsv | wc -l)" -eq 6 ]
}

@test "what ran on battery is counted, and what ran on the charger is not" {
  ran 1000000 100000
  "$nova_battery" sample
  ago 60
  ran 3000000 1100000
  "$nova_battery" sample --keep
  grep -qE "^[0-9]+	firefox	1000000$" "$record/$today.apps"
  write_file "$NOVA_POWER_SUPPLY/BAT0/status" Charging
  ran 9000000 9000000
  "$nova_battery" sample --keep
  [ "$("$nova_battery" json | jq -c .today.apps)" = '[{"id":"firefox","share":50}]' ]
}

@test "the time left, the usual draw and the day, as Settings shows them" {
  history 120 7.2
  json=$("$nova_battery" json)
  # 3% is where Nova sleeps: (25 - 1.215) / 7.2 hours, to five minutes.
  [ "$(jq -c '[.now.state, .now.percent, .now.watts, (.now.left / 60 | round)]' <<<"$json")" = '["discharging",62,7.2,200]' ]
  [ "$(jq -c '[.health, .cycles, .fullWh, .usual.watts]' <<<"$json")" = '[74,[144],40.5,7.2]' ]
  [ "$(jq -c '[.stretch.awake, (.week.days | length), (.week.days | map(.awake) | add)]' <<<"$json")" = '[7200,7,7200]' ]
  [ "$(jq '.today.hours | length' <<<"$json")" -eq $(($(date +%-H) + 1)) ]
  [ "$("$nova_battery" | head -n 1)" = "62%  3h 20m left, 7.2 W" ]
}

# Two hours with the lid shut at 1.5 W, and a quarter of an hour in use since.
@test "the time left is of the use, not of the hours the lid was shut" {
  history 15 7.5
  awk -v OFS='\t' '{ for (m = 120; m > 0; m--) print $1 - m * 60, "d", 100, $4 + m * 25000, $5, 1500000, 60; exit }' \
    "$record"/*.tsv >"$SCRATCH/shut"
  cat "$SCRATCH/shut" "$record"/*.tsv >"$SCRATCH/all"
  rm "$record"/*.tsv
  mv "$SCRATCH/all" "$record/$today.tsv"
  [ "$("$nova_battery" | head -n 1)" = "62%  3h 10m left, 7.5 W" ]
  [ "$("$nova_battery" json | jq .usual.watts)" = 7.5 ]
}

@test "a reading with every screen off says so" {
  write_file "$NOVA_DRM_PATH/card1-eDP-1/enabled" enabled
  write_file "$NOVA_DRM_PATH/card1-eDP-1/dpms" Off
  "$nova_battery" sample
  write_file "$NOVA_DRM_PATH/card1-eDP-1/dpms" On
  "$nova_battery" sample --keep
  [ "$(cut -f 2 "$record/$today.tsv" | tr -d '\n')" = dD ]
}

@test "readings on their way from memory to the disk count once" {
  history 10 7.2
  live=$XDG_RUNTIME_DIR/nova/batterylife
  mkdir -p "${live%/*}"
  exec 9>"$live.lock"
  flock 9
  { printf 'at\t%s\t600\n' "$(date +%s)"; sed 's/^/row\t/' "$record"/*.tsv; } >"$live"
  "$nova_battery" json >"$SCRATCH/json" 3>&- 9>&- &
  sleep 0.5
  sed -i '/^row/d' "$live"
  exec 9>&-
  wait "$!"
  [ "$(jq .stretch.awake "$SCRATCH/json")" -eq 600 ]
}

# The draw is the page's, not the battery's word for this second.
@test "the bar's fields" {
  history 30 7.2
  write_file "$NOVA_POWER_SUPPLY/BAT0/power_now" 12000000
  ln -s "$nova_battery" "$SCRATCH/nova-battery-info"
  write_file "$NOVA_POWER_SUPPLY/BAT0/charge_control_start_threshold" 75
  write_file "$NOVA_POWER_SUPPLY/BAT0/charge_control_end_threshold" 80
  [ "$("$SCRATCH/nova-battery-info" --shell)" = $'percentage\t62%\nstate\tdischarging\nrate\t7.2 W\nsize\t41 Wh\ntime\t3h 20m\ncycles\t144\nthreshold\t75-80%' ]
}

@test "days older than a month go, and forget leaves nothing" {
  write_file "$record/2020-01-01.tsv" ''
  write_file "$record/2020-01-01.apps" ''
  "$nova_battery" sample
  [ "$(ls "$record")" = "$today.tsv" ]
  "$nova_battery" forget
  [ ! -e "$record" ]
  [ ! -e "$XDG_RUNTIME_DIR/nova/batterylife" ]
}

@test "a computer without a battery keeps no record" {
  rm -r "$NOVA_POWER_SUPPLY/BAT0"
  "$nova_battery" sample
  [ ! -e "$record" ]
  [ "$("$nova_battery" json)" = '{"present":false}' ]
  [ "$("$nova_battery")" = "This computer has no battery." ]
}
