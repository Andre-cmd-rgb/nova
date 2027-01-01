#!/usr/bin/env bats

# nova-hyprland-monitor-scaling, behind the scale keys: the focused display's
# scale shown, set, or stepped through the presets, always to one Hyprland
# takes for the mode, for the focused display alone (kept in Settings by nova
# monitor remember), and logged with who asked. Hyprland is a stub that answers `monitors`
# from $LIVE and logs every call.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls" LIVE="$SCRATCH/live.json"
  unset HYPRLAND_INSTANCE_SIGNATURE XDG_STATE_HOME
  mkdir -p "$HOME" "$SCRATCH/bin"
  stub hyprctl '[[ $1 != monitors ]] || cat "$LIVE"'
  stub nova-monitor
  stub nova-hyprland-x11-scale
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  focused eDP-1 2880 1800 1.25
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# The focused display, beside one that is not: name width height scale
focused() {
  jq -n --arg name "$1" --argjson w "$2" --argjson h "$3" --argjson s "$4" '[
    {name: "DP-9", width: 1920, height: 1080, refreshRate: 60, scale: 1, focused: false},
    {name: $name, width: $w, height: $h, refreshRate: 59.951, scale: $s, focused: true}]' >"$LIVE"
}

# The call Hyprland gets for <display> at <scale>, at <mode> where Nova's
# config is not loaded: data/hypr/displays.lua's set_scale, for that display
# alone (tests/unit/session/hypr-displays.bats replays it).
scale_call() { # display mode scale
  echo "if nova and nova.displays and nova.displays.set_scale then nova.displays.set_scale(\"$1\", $3) else hl.monitor({ output = \"$1\", mode = \"$2\", position = \"auto\", scale = $3 }) end"
}

set_to() { # scale as Hyprland is told it
  grep -qxF "hyprctl eval $(scale_call eDP-1 2880x1800@59.951 "$1")" "$CALLS"
}

@test "the focused display's scale, as a plain number" {
  focused eDP-1 2880 1800 1.60000
  run nova-hyprland-monitor-scaling
  [ "$status" -eq 0 ]
  [ "$output" = 1.6 ]
}

@test "up and down step through the presets" {
  run nova-hyprland-monitor-scaling up
  [ "$status" -eq 0 ]
  set_to 1.5
  grep -qx "nova-monitor remember eDP-1 scale 1.5" "$CALLS"
  # X11 apps are told the new scale, once it is the display's.
  [ "$(grep -e '^hyprctl eval' -e '^nova-hyprland-x11-scale' "$CALLS" | cut -d' ' -f1 | paste -sd,)" = "hyprctl,nova-hyprland-x11-scale" ]
  : >"$CALLS"
  focused eDP-1 2880 1800 1
  run nova-hyprland-monitor-scaling down
  set_to 1
}

@test "a scale goes up to the next one that divides the mode into whole pixels" {
  focused eDP-1 2560 1440 1
  run nova-hyprland-monitor-scaling 1.3
  [ "$status" -eq 0 ]
  # Exactly the step, 160/120, as Settings keeps it: 1.33333 would be a
  # display a hair wider than Hyprland makes it.
  grep -qF 'set_scale("eDP-1", 1.3333333333333333)' "$CALLS"
  grep -qx "nova-monitor remember eDP-1 scale 1.3333333333333333" "$CALLS"
}

@test "anything but a scale from 1 to 4 is the usage, and nothing changes" {
  for scale in 0.5 4.5 abc 1,5 -2; do
    run nova-hyprland-monitor-scaling "$scale"
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: nova-hyprland-monitor-scaling [up|down|SCALE]" ]
  done
  fails grep -q eval "$CALLS"
}

@test "a display name that is not a plain connector name is refused, a space in it too" {
  for name in 'DP-1"' 'DP 1' ''; do
    focused "$name" 2560 1440 1
    run nova-hyprland-monitor-scaling 2
    [ "$status" -eq 1 ]
    [ "$output" = "nova-hyprland-monitor-scaling: refusing an unsafe monitor name" ]
  done
  fails grep -q eval "$CALLS"
}

@test "the scale is kept for that display alone: Nova's catch-all in monitors.lua keeps scale auto" {
  local skel
  skel=$(cat "$REPO_ROOT/data/skel/.config/nova/hypr/monitors.lua")
  write_file "$HOME/.config/nova/hypr/monitors.lua" "$skel
hl.env(\"GDK_SCALE\", \"1\")"
  nova-hyprland-monitor-scaling 2
  # Every other display still gets a scale for its size, and a display
  # remembered still lights at its own (data/hypr/displays.lua).
  [ "$(cat "$HOME/.config/nova/hypr/monitors.lua")" = "$skel
hl.env(\"GDK_SCALE\", \"1\")" ]
  grep -qx 'hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })' "$HOME/.config/nova/hypr/monitors.lua"
  # Kept in Settings for that display (nova monitor remember), told to
  # Hyprland for that display.
  grep -qx "nova-monitor remember eDP-1 scale 2" "$CALLS"
  set_to 2
}

@test "an older monitors.lua whose catch-all takes nova_monitor_scale follows it, and GTK's whole one" {
  write_file "$HOME/.config/nova/hypr/monitors.lua" 'local nova_monitor_scale = 1.25
local nova_gdk_scale = 1
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = nova_monitor_scale })
'
  nova-hyprland-monitor-scaling 1.6
  grep -qx "local nova_monitor_scale = 1.6" "$HOME/.config/nova/hypr/monitors.lua"
  grep -qx "local nova_gdk_scale = 2" "$HOME/.config/nova/hypr/monitors.lua"
}

@test "each change is logged, with the time, the scales and the processes that asked" {
  nova-hyprland-monitor-scaling up
  log=$HOME/.local/state/nova/monitor-scaling.log
  [ "$(wc -l <"$log")" -eq 1 ]
  IFS=$'\t' read -r -a field <"$log"
  [[ ${field[0]} =~ ^at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$ ]]
  [ "${field[*]:1:4}" = "requested=up current=1.25 new=1.5 monitor=eDP-1" ]
  [[ ${field[5]} =~ ^pid=[0-9]+$ ]]
  [ "${field[6]}" = "ppid=$BASHPID" ]
  [[ ${field[7]} == parent=?* && ${field[8]} =~ ^gppid=[0-9]+$ && ${field[9]} == grandparent=* ]]
}

@test "a 1920x1200 laptop panel steps through 1.5, and to nothing that leaves under 720 lines" {
  told() { grep -qxF "hyprctl eval $(scale_call eDP-1 1920x1200@59.951 "$1")" "$CALLS"; }
  local from direction to
  # 2 would leave 600 lines, so 1.6 is the top; a display at 2 (set by hand,
  # or from an older list) stays there on the up key and goes down from it.
  for step in 1.25:up:1.5 1.5:up:1.6 1.6:up:1.6 1.5:down:1.25 1:up:1.25 1:down:1 2:up:2 2:down:1.6; do
    IFS=: read -r from direction to <<<"$step"
    : >"$CALLS"
    focused eDP-1 1920 1200 "$from"
    run nova-hyprland-monitor-scaling "$direction"
    [ "$status" -eq 0 ]
    told "$to" || { echo "$from $direction gave: $(grep '^hyprctl eval' "$CALLS")"; false; }
  done
}

@test "the scale keys, the bar's display panel and Settings offer the same scales, under the same 720 lines" {
  local keys bar settings
  keys=$(sed -n 's/^presets="\(.*\)"$/\1/p' "$REPO_ROOT/src/cli/bin/nova-hyprland-monitor-scaling")
  bar=$(sed -n 's/.*readonly property var presets: \[\(.*\)\]$/\1/p' "$REPO_ROOT/src/shell/plugins/panels/monitor/Panel.qml" | tr -d '",')
  settings=$(grep -o 'then \[1, [0-9., ]*\]' "$REPO_ROOT/src/cli/bin/nova-monitor" | sed 's/^then \[//; s/\]$//; s/,//g')
  [ -n "$keys" ]
  [ "$keys" = "$bar" ]
  [ "$keys" = "$settings" ]
  grep -q '< 720' "$REPO_ROOT/src/cli/bin/nova-hyprland-monitor-scaling"
  grep -q '>= 720' "$REPO_ROOT/src/shell/plugins/panels/monitor/Model.js"
  grep -q '>= 720' "$REPO_ROOT/src/cli/bin/nova-monitor"
}
