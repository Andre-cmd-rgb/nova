#!/usr/bin/env bats

# nova-power-profile against a busctl that plays power-profiles-daemon and
# UPower.

load ../test_helper

setup() {
  setup_scratch
  export ACTIVE="$SCRATCH/active" HOME="$SCRATCH/home" NOVA_POWER_SUPPLY="$SCRATCH/power_supply" OFFERED="power-saver balanced performance"
  echo balanced >"$ACTIVE"
  write_file "$NOVA_POWER_SUPPLY/BAT0/type" Battery
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/busctl" <<'EOT'
#!/bin/bash
case "$*" in
  *OnBattery) echo "b ${BATTERY:-false}" ;;
  *get-property*) [[ -n $OFFERED ]] || exit 1 ;;&
  *get-property*' Profiles') jq -nc '{data: ($ARGS.positional | map({Profile: {type: "s", data: .}}))}' --args $OFFERED ;;
  *get-property*' ActiveProfile') jq -nc --arg now "$(<"$ACTIVE")" '{type: "s", data: $now}' ;;
  *get-property*' ActiveProfileHolds') jq -nc --arg held "$(cat "$ACTIVE.held" 2>/dev/null)" '{data: (if $held == "" then [] else [{}] end)}' ;;
  *set-property*) [[ ${*: -1} == "$(<"$ACTIVE")" ]] || { echo "${*: -1}" >"$ACTIVE"; rm -f "$ACTIVE.held"; } ;;
esac
EOT
  chmod +x "$SCRATCH/bin/busctl"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

plug() { BATTERY=false nova-power-profile restore; }
unplug() { BATTERY=true nova-power-profile restore; }
active() { cat "$ACTIVE"; }

@test "the battery first on battery, full power plugged in" {
  unplug
  [ "$(active)" = power-saver ]
  plug
  [ "$(active)" = performance ]
}

@test "without a driver for performance, balanced is full power" {
  export OFFERED="power-saver balanced"
  unplug
  plug
  [ "$(active)" = balanced ]
}

@test "a mode set plugged in is kept" {
  nova-power-profile set balanced
  unplug
  plug
  [ "$(active)" = balanced ]
}

@test "a mode set on battery lasts until the charger goes in" {
  unplug
  BATTERY=true nova-power-profile set performance
  unplug
  [ "$(active)" = performance ]
  plug
  unplug
  [ "$(active)" = power-saver ]
}

@test "the mode each source starts in can be chosen from either" {
  nova-power-profile default battery balanced
  [ "$(nova-power-profile default)" = $'battery\tbalanced\nplugged-in\tperformance' ]
  [ "$(active)" = balanced ]
  nova-power-profile default plugged-in power-saver
  [ "$(active)" = power-saver ]
  unplug
  [ "$(active)" = balanced ]
}

@test "the session gives back the mode from before it" {
  unplug
  plug
  [ "$(active)" = performance ]
  nova-power-profile end
  [ "$(active)" = balanced ]
  # One that could not end, its power cut, is given back by the next.
  plug
  plug
  nova-power-profile end
  [ "$(active)" = balanced ]
  # Nothing is left to give back.
  echo power-saver >"$ACTIVE"
  nova-power-profile end
  [ "$(active)" = power-saver ]
}

# As power-profiles-daemon has it: a hold keeps the mode chosen before it, and
# the same mode chosen while it lasts changes nothing.
hold() { cp "$ACTIVE" "$ACTIVE.held"; echo "$1" >"$ACTIVE"; }
release() { [[ ! -e $ACTIVE.held ]] || mv "$ACTIVE.held" "$ACTIVE"; }

@test "plugged in during a game that holds full power, it stays after the game" {
  unplug
  hold performance
  plug
  release
  [ "$(active)" = performance ]
  # Nothing held: nothing is set that is already so.
  plug
  [ "$(active)" = performance ]
}

@test "what is on offer, and what is not" {
  [ "$(nova-power-profile list --active-state)" = $'power-saver\t0\nbalanced\t1\nperformance\t0' ]
  run nova-power-profile set turbo
  [ "$status" -eq 1 ]
  run nova-power-profile default battery turbo
  [ "$status" -eq 1 ]
  [ "$(active)" = balanced ]
}

@test "a desktop runs at full power, and offers no modes" {
  rm -r "$NOVA_POWER_SUPPLY"
  run nova-power-profile list
  [ "$status" -eq 1 ]
  plug
  [ "$(active)" = performance ]
}

@test "without power-profiles-daemon the session starts and ends all the same" {
  export OFFERED=
  plug
  nova-power-profile end
  run nova-power-profile get
  [ "$status" -eq 1 ]
  [[ $output == *"not running"* ]]
}
