#!/usr/bin/env bats

# The laptop's panel beside other displays: nova-hyprland-monitor-clamshell
# turns it off with the lid shut on a dock and brings it back, and
# nova-hyprland-monitor-internal and -mirror turn it off or mirror it by hand.
# Hyprland is a stub that answers `monitors` from $LIVE and logs every call;
# the lid and the DRM connectors are directories.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$SCRATCH/run" CALLS="$SCRATCH/calls" LIVE="$SCRATCH/live.json"
  export NOVA_LID_PATH="$SCRATCH/lid" NOVA_DRM_PATH="$SCRATCH/drm" NOVA_DMI_PATH="$SCRATCH/dmi"
  # Nova's shipped files are the repo's, never those installed here.
  export NOVA_PATH="$SCRATCH/nova"
  mkdir -p "$NOVA_PATH/default/hypr"
  ln -s "$REPO_ROOT/data/hypr/toggles" "$NOVA_PATH/default/hypr/toggles"
  unset HYPRLAND_INSTANCE_SIGNATURE XDG_STATE_HOME
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$SCRATCH/bin"
  # Without `all`, Hyprland leaves out the displays that are off or mirror
  # another.
  stub hyprctl '
case $1 in
  monitors)
    if [[ ${2:-} == all ]]; then cat "$LIVE"; else jq "map(select(.disabled == false and .mirrorOf == \"none\"))" "$LIVE"; fi ;;
esac
exit 0'
  stub nova-notification-send
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  toggles=$HOME/.local/state/nova/toggles/hypr
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# A display as `monitors all -j` lists it: name scale on|off [the id of the
# display it shows the picture of]
display() {
  jq -cn --arg name "$1" --argjson scale "$2" --argjson off "$([[ $3 == off ]] && echo true || echo false)" --arg mirror "${4:-none}" \
    '{name: $name, width: 2880, height: 1800, refreshRate: 60, scale: $scale, disabled: $off, focused: false, mirrorOf: $mirror}'
}
displays() { local IFS=,; echo "[$*]" >"$LIVE"; }

lid() { write_file "$NOVA_LID_PATH/LID0/state" "state:      $1"$'\n'; }
# A display on the dock, on: its connector connected and enabled, as the
# kernel has it (nova-hw-external-monitors).
docked() {
  local connector
  for connector in card1-eDP-1 card1-DP-2; do
    write_file "$NOVA_DRM_PATH/$connector/status" $'connected\n'
    write_file "$NOVA_DRM_PATH/$connector/enabled" $'enabled\n'
  done
}
panel_rule='hl.monitor({ output = "eDP-1", disabled = true })'
clamshell() { run nova-hyprland-monitor-clamshell; }

@test "clamshell: the lid shut on a dock turns the panel off" {
  displays "$(display eDP-1 1.6 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
  grep -qx "hyprctl reload" "$CALLS"
}

@test "clamshell: with nothing moved, Hyprland is asked once and told nothing" {
  displays "$(display eDP-1 1.6 off)" "$(display DP-2 1 on)"
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "hyprctl monitors all -j" ]
}

@test "clamshell: the lid opened, the panel comes back by its own rules, and lights" {
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = 'hyprctl reload
hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })' ]
  # Nothing to do again, and nothing done.
  : >"$CALLS"
  clamshell
  [ "$(cat "$CALLS")" = "hyprctl monitors all -j" ]
}

@test "clamshell: undocked with the lid still shut, the panel is not lit" {
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)"
  lid closed
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q 'action = "enable"' "$CALLS"
}

@test "clamshell: a panel turned off by hand stays off while another display is on" {
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ -e "$toggles/internal-monitor-disable.lua" ]
  fails grep -q 'eval\|dispatch\|reload' "$CALLS"
}

@test "clamshell: the panel off by hand, or mirrored, comes back when the other display goes" {
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  write_file "$toggles/internal-monitor-mirror.lua" $'x\n'
  displays "$(display eDP-1 2 off)"
  lid open
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
}

@test "the display Hyprland makes up while none is on is not another one: the panel comes back" {
  # Off by hand, and the external display unplugged.
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display FALLBACK 1 on)"
  lid open
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  grep -qx "hyprctl reload" "$CALLS"
  # Off for the lid, and the display on the dock switched off by a rule.
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 off)" "$(display FALLBACK 1 on)"
  stub nova-caffeine
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
}

@test "a display whose name could be Lua is no laptop panel" {
  displays "$(display 'eDP-1"x' 2 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  run nova-hyprland-monitor-internal-mirror on
  [ "$status" -eq 1 ]
  displays "$(display eDP-1 2 on)" "$(display 'DP-2"x' 1 on)"
  run nova-hyprland-monitor-internal-mirror on
  [ "$status" -eq 1 ]
  [ -z "$(ls "$toggles" 2>/dev/null)" ]
  fails grep -q 'eval\|reload' "$CALLS"
}

@test "internal off: never the only display, and with another one on, a rule and a reload" {
  displays "$(display eDP-1 2 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  grep -qF "nova-notification-send -g 󰍹 The laptop's display stays on: no other is" "$CALLS"
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-disable.lua")" = "$panel_rule" ]
  grep -qx "hyprctl reload" "$CALLS"
  run nova-hyprland-monitor-internal on
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  grep -qxF 'hyprctl dispatch hl.dsp.dpms({ action = "enable" })' "$CALLS"
}

@test "internal toggle: off when on, on when off; off while mirrored is left as it is" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-disable.lua")" = "$panel_rule" ]
  run nova-hyprland-monitor-internal toggle
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  grep -qF "Laptop display on" "$CALLS"
  write_file "$toggles/internal-monitor-mirror.lua" $'x\n'
  : >"$CALLS"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  fails grep -q 'reload\|notification' "$CALLS"
}

@test "internal off: no panel is said" {
  displays "$(display DP-2 1 on)" "$(display HDMI-A-1 1 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  grep -qF "nova-notification-send -g 󰍹 This computer has no display of its own" "$CALLS"
}

@test "internal recover: the panel back only when it was off by hand and nothing else is on" {
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal recover
  [ "$status" -eq 0 ]
  [ -e "$toggles/internal-monitor-disable.lua" ]
  fails grep -q 'dispatch\|reload\|notification' "$CALLS"
  displays "$(display eDP-1 2 off)"
  run nova-hyprland-monitor-internal recover
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = 'hyprctl reload
hyprctl dispatch hl.dsp.dpms({ action = "enable" })' ]
  # Nothing off by hand: nothing done, and no wake.
  : >"$CALLS"
  run nova-hyprland-monitor-internal recover
  fails grep -q 'dispatch\|reload' "$CALLS"
}

@test "mirror: the first external display shows the panel, and off takes it back" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)" "$(display HDMI-A-1 1 on)"
  run nova-hyprland-monitor-internal-mirror on
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-mirror.lua")" = 'hl.monitor({ output = "DP-2", mode = "preferred", position = "auto", scale = 1, mirror = "eDP-1" })' ]
  [ "$(grep -c '^hyprctl reload' "$CALLS")" -eq 1 ]
  grep -qF "The displays show the same" "$CALLS"
  # A panel turned off by hand comes on with it: it has to be there to mirror.
  rm "$toggles/internal-monitor-mirror.lua"
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  nova-hyprland-monitor-internal-mirror on
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  run nova-hyprland-monitor-internal-mirror toggle
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
  grep -qF "Each display shows its own again" "$CALLS"
}

@test "mirror: one made in Settings is ended by the key, and there" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on 0)"
  stub nova-monitor
  run nova-hyprland-monitor-internal-mirror toggle
  [ "$status" -eq 0 ]
  [ "$(grep '^nova-monitor' "$CALLS")" = $'nova-monitor set DP-2 mirror off\nnova-monitor keep' ]
  grep -qF "Each display shows its own again" "$CALLS"
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
  # Mirrored already, there is nothing to turn on.
  run nova-hyprland-monitor-internal-mirror on
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
}

@test "mirror: its row in the menu is there with a display beside the laptop's, and on while it mirrors" {
  local row when checked
  row=$(sed -n 's/^ *"toggle.mirror": \(.*\),$/\1/p' "$REPO_ROOT/data/defaults/menu.jsonc")
  when=$(jq -r .when <<<"$row") checked=$(jq -r .checked <<<"$row")
  displays "$(display eDP-1 2 on)"
  fails bash -c "$when"
  displays "$(display DP-1 1 on)" "$(display DP-2 1 on)"
  fails bash -c "$when"
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  bash -c "$when"
  fails bash -c "$checked"
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on 0)"
  bash -c "$when"
  bash -c "$checked"
}

@test "internal and mirror: a wrong action is the usage, before Hyprland is asked" {
  for script in nova-hyprland-monitor-internal nova-hyprland-monitor-internal-mirror; do
    run "$script" sideways
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: $script {on|off|toggle|recover}" ]
  done
  [ ! -s "$CALLS" ]
}
