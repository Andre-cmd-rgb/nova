#!/usr/bin/env bats

# nova-monitor-state, which the bar's monitor panel reads: a value a line,
# each monitor by its name. Hyprland is a stub that answers `monitors all -j`
# from $LIVE; the brightness and the scaling are stubs too.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" LIVE="$SCRATCH/live.json"
  mkdir -p "$HOME" "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $1 == monitors ]] && /usr/bin/cat "$LIVE"\ntrue\n' >"$SCRATCH/bin/hyprctl"
  printf '#!/bin/bash\necho 40\n' >"$SCRATCH/bin/nova-brightness-display"
  printf '#!/bin/bash\necho 2\n' >"$SCRATCH/bin/nova-hyprland-monitor-scaling"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
}

teardown() { teardown_scratch; }

# Line <n> of what it said, from 0, an empty one too (bats' lines leaves
# those out).
said() { sed -n "$(($1 + 1))p" <<<"$output"; }

# The panel, id 0, and a display on DP-2, id 1, as `monitors all -j` lists
# them; <panel mirrors> and <DP-2 mirrors>: the id of the monitor each shows
# the picture of, or "none".
live() {
  jq -n --arg panel "$1" --arg external "$2" '[
    {id: 0, name: "eDP-1", width: 2880, height: 1800, disabled: false, focused: true, mirrorOf: $panel},
    {id: 1, name: "DP-2", width: 2560, height: 1440, disabled: false, focused: false, mirrorOf: $external}]' >"$LIVE"
}

@test "the external monitor of a mirror is named, not given by Hyprland's id" {
  # The panel shows DP-2's picture: Hyprland lists the panel's mirrorOf as
  # "1", DP-2's id.
  live 1 none
  run nova-monitor-state
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(said 0)" = 40 ]
  [ "$(said 1)" = eDP-1 ]
  [ "$(said 2)" = DP-2 ]
  [ "$(said 3)" = eDP-1 ]
  [ "$(said 4)" = DP-2 ]
  [ "$(said 5)" = eDP-1 ]
  [ "$(said 6)" = 2 ]
  # DP-2 shows the panel, as Nova's mirror has it: still DP-2.
  live none 0
  run nova-monitor-state
  [ "$(said 4)" = DP-2 ]
  # No mirror: an empty line.
  live none none
  run nova-monitor-state
  [ "$(said 4)" = "" ]
}
