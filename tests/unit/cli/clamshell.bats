#!/usr/bin/env bats

# The laptop's panel beside other displays: nova-hyprland-monitor-clamshell
# turns it off with the lid shut on a dock, or in Monitor only for a monitor
# that lights, and brings it back at its scale, never leaving no screen at
# all; nova-hyprland-monitor-internal and -mirror (Super+Ctrl+Delete and
# Super+Ctrl+Alt+Delete) turn it off, light it over Monitor only, or mirror it
# by hand, through that pass, the panel switched in one hyprctl eval, not a
# reload; and nova-system-wake, the lock's waker, runs the pass after a key
# but not after a wake the pass has just made. (The passes as displays come
# and go are nova-sessiond's, tested in src/session/daemon.) Hyprland is a stub that
# answers `monitors` from $LIVE and logs every call, and so is the shell's
# lock; the lid and the DRM connectors are directories.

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
  # another. A reload, or the panel switched in an eval, takes up
  # $SCRATCH/after-reload.json when there is one.
  stub hyprctl '
case $1 in
  monitors)
    if [[ ${2:-} == all ]]; then cat "$LIVE"; else jq "map(select(.disabled == false and .mirrorOf == \"none\"))" "$LIVE"; fi ;;
  reload) [[ ! -e $SCRATCH/after-reload.json ]] || mv "$SCRATCH/after-reload.json" "$LIVE" ;;
  # The panel switched at once (displays.lua'"'"'s panel) is taken up as a reload is.
  eval)
    [[ $2 != *nova.displays.panel* || ! -e $SCRATCH/after-reload.json ]] || mv "$SCRATCH/after-reload.json" "$LIVE"
    echo ok ;;
esac
exit 0'
  stub nova-notification-send
  stub nova-shell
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
displays() { local IFS=,; echo "[$*]" >"${OUT:-$LIVE}"; }
after_reload() { OUT=$SCRATCH/after-reload.json displays "$@"; }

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
# The panel switched at once, in one eval, rather than by a reload: the
# pass and Super+Ctrl+Delete (nova-hyprland-monitor-internal) send the same.
off_eval='hyprctl eval if nova and nova.displays and nova.displays.panel then nova.displays.panel("eDP-1", false) else hl.monitor({ output = "eDP-1", disabled = not false }) end'
on_eval='hyprctl eval if nova and nova.displays and nova.displays.panel then nova.displays.panel("eDP-1", true) else hl.monitor({ output = "eDP-1", disabled = not true }) end'
clamshell() { run nova-hyprland-monitor-clamshell; }
# Settings → Displays' "When a monitor is plugged in" (nova monitor
# plugged-in): both, or monitor-only.
plugged_in() { write_file "$HOME/.local/state/nova/monitor-plugged-in" "$1"$'\n'; }
# A display as display() has it, with no mode yet (0x0): one that has not lit.
modeless() { display "$@" | jq -c '.width = 0 | .height = 0'; }

@test "clamshell: the lid shut on a dock turns the panel off, and keeps its scale for later" {
  displays "$(display eDP-1 1.6 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
  [ "$(cat "$toggles/internal-monitor-scale")" = 1.6 ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$off_eval" ]
}

@test "clamshell: a Hyprland that does not take the eval is reloaded, as before" {
  stub hyprctl '
case $1 in
  monitors) cat "$LIVE" ;;
  eval) echo "lua error" ;;
esac
exit 0'
  displays "$(display eDP-1 1.6 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$off_eval
hyprctl reload" ]
}

@test "clamshell: back on where Hyprland does not take the eval, it is reloaded, asked again and given its scale, as before" {
  stub hyprctl '
case $1 in
  monitors) cat "$LIVE" ;;
  reload) [[ ! -e $SCRATCH/after-reload.json ]] || mv "$SCRATCH/after-reload.json" "$LIVE" ;;
  eval) echo "lua error" ;;
esac
exit 0'
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  write_file "$toggles/internal-monitor-scale" $'1.6\n'
  displays "$(display eDP-1 1.6 off)" "$(display DP-2 1 on)"
  # Hyprland lights the panel at its next frame: just after the reload it
  # is not listed on yet, and gets the scale it had.
  after_reload "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(cat "$CALLS")" = "hyprctl monitors all -j
$on_eval
hyprctl reload
hyprctl monitors all -j
"'hyprctl eval hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1.6 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end
hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })
nova-shell -q lock wake' ]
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

@test "clamshell: the lid opened, the rule goes and the panel comes back with its own, in one eval and no reload" {
  write_file "$HOME/.config/hypr/monitors.lua" $'hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 1.5 })\n'
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  # Its scale and place are its rule's (displays.lua's panel, tested in
  # tests/unit/session/hypr-displays.bats): nothing more to send.
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$on_eval"'
hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })
nova-shell -q lock wake' ]
}

@test "clamshell: undocked with the lid still shut, the panel is not lit: it is the lid shutting now" {
  # An update or Caffeine holding the lid keeps logind from sleeping, and the
  # lid did not move, so no bind runs: the pass runs the lid bind's command.
  stub nova-caffeine
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)"
  after_reload "$(display eDP-1 2 on)"
  lid closed
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  grep -qx "nova-caffeine close" "$CALLS"
  fails grep -q 'action = "enable"' "$CALLS"
}

@test "clamshell: what Settings keeps for the panel wins over monitors.lua" {
  write_file "$HOME/.config/hypr/monitors.lua" $'hl.monitor({ output = "eDP-1", mode = "preferred", position = "0x0", scale = 1.5 })\n'
  write_file "$HOME/.local/state/nova/monitors.json" '{"eDP-1": {"scale": 1.25, "position": "1920x0"}}'
  displays "$(display eDP-1 2 on)"
  lid open
  clamshell
  grep -qxF 'hyprctl eval hl.monitor({ output = "eDP-1", mode = "preferred", position = "1920x0", scale = 1.25 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end' "$CALLS"
}

@test "clamshell: a scale through a local, and commented-out rules that do not count" {
  write_file "$HOME/.config/hypr/monitors.lua" 'local nova_monitor_scale = 1.6 -- the panel
-- hl.monitor({ output = "eDP-1", scale = 3 })
--[[ hl.monitor({ output = "eDP-1", scale = 3 }) ]] hl.monitor({ output = "", mode = "preferred", position = "auto", scale = nova_monitor_scale })
'
  displays "$(display eDP-1 2 on)"
  lid open
  clamshell
  grep -qxF 'hyprctl eval hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1.6 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end' "$CALLS"
}

@test "clamshell: a scale left to Hyprland is not touched, and a panel still off gets the one it had" {
  cp "$REPO_ROOT/data/skel/.config/hypr/monitors.lua" "$HOME/.config/hypr/monitors.lua" 2>/dev/null ||
    write_file "$HOME/.config/hypr/monitors.lua" "$(cat "$REPO_ROOT/data/skel/.config/hypr/monitors.lua")"
  displays "$(display eDP-1 1.75 on)"
  lid open
  clamshell
  fails grep -q eval "$CALLS"
  write_file "$toggles/internal-monitor-scale" $'1.6\n'
  displays "$(display eDP-1 1.75 off)" "$(display DP-2 1 on)"
  clamshell
  grep -qxF 'hyprctl eval hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1.6 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end' "$CALLS"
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

@test "clamshell: a panel name that is not a plain connector name is refused" {
  displays "$(display 'eDP-1"x' 2 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 1 ]
  [ "$output" = "nova-hyprland-monitor-clamshell: refusing an unsafe internal monitor name" ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q 'eval\|reload' "$CALLS"
}

@test "monitor only: with the lid open, a monitor that lights turns the panel off, once" {
  plugged_in monitor-only
  displays "$(display eDP-1 1.6 on)" "$(display DP-2 1 on)"
  after_reload "$(display eDP-1 1.6 off)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
  [ "$(cat "$toggles/internal-monitor-scale")" = 1.6 ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$off_eval" ]
  # A login, a wake or a reload with the monitor still plugged in: the same
  # state, and nothing done.
  : >"$CALLS"
  clamshell
  [ "$status" -eq 0 ]
  [ -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(cat "$CALLS")" = "hyprctl monitors all -j" ]
}

@test "use both, the default: a monitor plugged in leaves the panel on, and Hyprland is told nothing" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  lid open
  docked
  for setting in none both mirror ""; do
    [ "$setting" = none ] || plugged_in "$setting"
    : >"$CALLS"
    clamshell
    [ "$status" -eq 0 ]
    [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
    [ "$(cat "$CALLS")" = "hyprctl monitors all -j" ]
  done
}

@test "monitor only: the monitor unplugged with the panel off, the panel comes back on, lit" {
  plugged_in monitor-only
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)"
  after_reload "$(display eDP-1 2 on)"
  lid open
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$on_eval"'
hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })
nova-shell -q lock wake' ]
}

@test "monitor only: under the lock, the panel back for a monitor gone is the lock's to darken; a pass that moves nothing tells it nothing" {
  # The lock may have darkened every screen, and the monitor then dropped
  # out (deep sleep once dark): the panel lit here would stay lit under it
  # all night. Told, the lock lights its screens and darkens them again in
  # its time. A wake runs this pass too, from the lock's own waking: that one
  # finds nothing moved, and says nothing back.
  plugged_in monitor-only
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)"
  after_reload "$(display eDP-1 2 on)"
  lid open
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(grep -v '^hyprctl monitors' "$CALLS" | tail -n 2)" = 'hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })
nova-shell -q lock wake' ]
  : >"$CALLS"
  clamshell
  [ "$status" -eq 0 ]
  fails grep -q '^nova-shell' "$CALLS"
}

@test "monitor only: opening the lid with the monitor lit keeps the panel off" {
  plugged_in monitor-only
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q 'eval\|dispatch\|reload' "$CALLS"
}

@test "monitor only: the lid shut on a dock is the clamshell as before" {
  plugged_in monitor-only
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
}

@test "monitor only: a panel mirrored by hand stays as it is" {
  plugged_in monitor-only
  write_file "$toggles/internal-monitor-mirror.lua" $'x\n'
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)" "$(display HDMI-A-1 1 on)"
  lid open
  docked
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q 'reload' "$CALLS"
}

# Monitor only with the lid open, and the panel off for DP-2, lit.
off_for_monitor() {
  rm -f "$SCRATCH/after-reload.json"
  plugged_in monitor-only
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
}
# What the notifications said, one a line.
toasts() { sed -n 's/^nova-notification-send -g 󰍹 //p' "$CALLS"; }

@test "monitor only: Super+Ctrl+Delete lights the panel it has off, the passes after leave it lit, and a second press puts it back off" {
  # A monitor can say it is lit and show nothing (a TV on standby, one off at
  # its button that still says it is plugged in, a link that failed): the
  # key is the way back to a screen.
  off_for_monitor
  after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal toggle
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  grep -qxF 'hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })' "$CALLS"
  [ "$(toasts)" = "Laptop display enabled" ]
  # The passes the reload sets off (nova-sessiond's), a wake, the lid: the
  # same monitors plugged in, and the panel stays lit.
  : >"$CALLS"
  clamshell
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q reload "$CALLS"
  after_reload "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  : >"$CALLS"
  run nova-hyprland-monitor-internal toggle
  [ "$status" -eq 0 ]
  [ -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(toasts)" = "Laptop display disabled" ]
  # Neither press is the panel turned off by hand.
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
}

@test "monitor only: after Super+Ctrl+Delete, pressed any number of times, Use both has the panel lit" {
  local presses i
  for presses in 0 1 2 3; do
    rm -f "$XDG_RUNTIME_DIR/nova/internal-monitor-lit"
    off_for_monitor
    for ((i = 0; i < presses; i++)); do
      if [ -e "$toggles/internal-monitor-clamshell.lua" ]; then
        after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
      else
        after_reload "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
      fi
      run nova-hyprland-monitor-internal toggle
      [ "$status" -eq 0 ]
    done
    [ ! -e "$toggles/internal-monitor-clamshell.lua" ] || after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
    run nova-monitor plugged-in both
    [ "$status" -eq 0 ]
    [ ! -e "$toggles/internal-monitor-clamshell.lua" ] || { echo "$presses presses, then Use both: the panel is off"; false; }
    [ ! -e "$toggles/internal-monitor-disable.lua" ] || { echo "$presses presses, then Use both: the panel is off by hand"; false; }
  done
}

@test "monitor only: the panel lit by hand stays so until a monitor is plugged in or out, or the setting changes" {
  local change
  for change in unplugged plugged-in setting; do
    rm -f "$XDG_RUNTIME_DIR/nova/internal-monitor-lit"
    off_for_monitor
    after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
    run nova-hyprland-monitor-internal toggle
    [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
    case $change in
      unplugged)
        displays "$(display eDP-1 2 on)"
        clamshell
        displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
        ;;
      plugged-in) displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)" "$(display HDMI-A-1 1 on)" ;;
      setting)
        run nova-monitor plugged-in both
        [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
        run nova-monitor plugged-in monitor-only
        ;;
    esac
    clamshell
    [ "$status" -eq 0 ]
    [ -e "$toggles/internal-monitor-clamshell.lua" ] || { echo "$change: the panel stayed lit"; false; }
  done
}

@test "monitor only: Super+Ctrl+Alt+Delete with the panel off lights it for the monitor to mirror, in one reload; stopped, the panel is off again" {
  off_for_monitor
  after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on 0)"
  run nova-hyprland-monitor-internal-mirror toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-mirror.lua")" = 'hl.monitor({ output = "DP-2", mode = "preferred", position = "auto", scale = 1, mirror = "eDP-1" })' ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
  # The panel's switch rides on that reload, with no eval of its own first.
  [ "$(grep -c '^hyprctl reload' "$CALLS")" -eq 1 ]
  fails grep -qF 'nova.displays.panel' "$CALLS"
  grep -qxF 'hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })' "$CALLS"
  [ "$(toasts)" = "Mirroring enabled (DP-2)" ]
  # Stopped: the monitor shows its own picture again, and Monitor only has
  # the panel off for it.
  after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  : >"$CALLS"
  run nova-hyprland-monitor-internal-mirror toggle
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
  [ -e "$toggles/internal-monitor-clamshell.lua" ]
  [ "$(toasts)" = "Mirroring disabled" ]
}

# nova monitor writes the setting and this pass reads it, each with the
# file's path and its values: run together, neither can change them alone.
@test "monitor only: what nova monitor plugged-in sets is what the pass reads" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  after_reload "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid open
  docked
  run nova-monitor plugged-in monitor-only
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-clamshell.lua")" = "$panel_rule" ]
  after_reload "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-monitor plugged-in both
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-clamshell.lua" ]
}

@test "the pass: a wrong action is the usage, before Hyprland is asked" {
  run nova-hyprland-monitor-clamshell sideways
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-hyprland-monitor-clamshell [reload | on | off]" ]
  [ ! -s "$CALLS" ]
}

# Never no screen at all. For each setting, with the lid open, and the panel
# on or off before the pass: the panel is off after it only in Monitor only,
# and only for a monitor that lights: one with a mode, on, showing its own
# picture, on a port (no headless output), and one the kernel has plugged in
# and on too. Off before, and on after, it is lit.
@test "never no screen: the panel is off only in Monitor only, and only for a monitor that lights" {
  local setting state start others=() n=0 want
  lid open
  for setting in both monitor-only; do
    for state in lit modeless switched-off mirroring headless unknown-to-the-kernel unplugged; do
      for start in on off; do
        n=$((n + 1))
        export NOVA_DRM_PATH=$SCRATCH/drm-$n
        rm -f "$toggles/internal-monitor-clamshell.lua" "$SCRATCH/after-reload.json"
        plugged_in "$setting"
        case $state in
          lit | unknown-to-the-kernel) others=("$(display DP-2 1 on)") ;;
          modeless) others=("$(modeless DP-2 1 on)") ;;
          switched-off) others=("$(display DP-2 1 off)") ;;
          mirroring) others=("$(display DP-2 1 on 0)") ;;
          headless) others=("$(display DP-2 1 off)" "$(display HEADLESS-2 1 on)") ;;
          unplugged) others=() ;;
        esac
        # The kernel's connectors: plugged in and on, but for these two.
        [[ $state == unknown-to-the-kernel || $state == unplugged ]] || docked
        if [ "$start" = off ]; then
          write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
          displays "$(display eDP-1 2 off)" "${others[@]}"
          after_reload "$(display eDP-1 2 on)" "${others[@]}"
        else
          displays "$(display eDP-1 2 on)" "${others[@]}"
          after_reload "$(display eDP-1 2 off)" "${others[@]}"
        fi
        : >"$CALLS"
        clamshell
        want=on
        [[ $setting != monitor-only || $state != lit ]] || want=off
        if [ "$want" = off ]; then
          [ -e "$toggles/internal-monitor-clamshell.lua" ] || { echo "$setting, $state, panel $start before: the panel stayed on"; false; }
        else
          [ ! -e "$toggles/internal-monitor-clamshell.lua" ] || { echo "$setting, $state, panel $start before: the panel is off"; false; }
          [ "$start" = on ] || grep -qxF 'hyprctl dispatch hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })' "$CALLS" ||
            { echo "$setting, $state: the panel back on is not lit"; false; }
        fi
      done
    done
  done
}

@test "before the session: the panel off for a display no longer plugged in is turned back on" {
  local flag
  for flag in internal-monitor-disable.lua internal-monitor-clamshell.lua; do
    write_file "$toggles/$flag" "$panel_rule"$'\n'
    # A monitor still plugged in and on: it stays off, for the session to settle.
    docked
    run nova-hw-recover-internal-monitor
    [ "$status" -eq 0 ]
    [ -e "$toggles/$flag" ]
    export NOVA_DRM_PATH=$SCRATCH/drm-none-$flag
    run nova-hw-recover-internal-monitor
    [ "$status" -eq 0 ]
    [ ! -e "$toggles/$flag" ]
    export NOVA_DRM_PATH=$SCRATCH/drm
  done
  # The unit runs it for either flag, before the session starts.
  local unit=$REPO_ROOT/data/systemd/user/nova-recover-internal-monitor.service
  grep -qx 'ConditionPathExists=|%S/nova/toggles/hypr/internal-monitor-disable.lua' "$unit"
  grep -qx 'ConditionPathExists=|%S/nova/toggles/hypr/internal-monitor-clamshell.lua' "$unit"
  grep -qx 'Before=graphical-session-pre.target' "$unit"
}

@test "the login screen lights every display: its config turns none off and reads nothing of the session's" {
  local config=$REPO_ROOT/data/session/greeter/greeter-hyprland.lua
  grep -q 'output = "",' "$config"
  fails grep -qE 'disabled|toggles|monitor-plugged-in|XDG_STATE_HOME|nova\.state|\.local/state' "$config"
}

@test "internal off: never the only display, and with another one on, a rule and one eval, no reload" {
  displays "$(display eDP-1 2 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  grep -qF "nova-notification-send -g 󰍹 Can't disable the only active display" "$CALLS"
  fails grep -q '^hyprctl \(eval\|reload\)' "$CALLS"
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  : >"$CALLS"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-disable.lua")" = "$panel_rule" ]
  # The rule's file is for the loads to come; the panel goes off at once.
  [ "$(grep '^hyprctl \(eval\|reload\)' "$CALLS")" = "$off_eval" ]
  : >"$CALLS"
  run nova-hyprland-monitor-internal on
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  [ "$(grep '^hyprctl \(eval\|reload\|dispatch\)' "$CALLS")" = "$on_eval"'
hyprctl dispatch hl.dsp.dpms({ action = "enable" })' ]
}

@test "internal off and on: a Hyprland that does not take the eval is reloaded, as before" {
  stub hyprctl '
case $1 in
  monitors) cat "$LIVE" ;;
  eval) echo "lua error" ;;
esac
exit 0'
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ "$(grep '^hyprctl \(eval\|reload\)' "$CALLS")" = "$off_eval
hyprctl reload" ]
  : >"$CALLS"
  run nova-hyprland-monitor-internal on
  [ "$status" -eq 0 ]
  [ "$(grep '^hyprctl \(eval\|reload\)' "$CALLS")" = "$on_eval
hyprctl reload" ]
}

@test "the panel's switch: the pass and Super+Ctrl+Delete send Hyprland the same eval" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  lid closed
  docked
  clamshell
  [ "$status" -eq 0 ]
  pass=$(grep '^hyprctl eval' "$CALLS")
  rm "$toggles/internal-monitor-clamshell.lua"
  : >"$CALLS"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ -n "$pass" ]
  [ "$(grep '^hyprctl eval' "$CALLS")" = "$pass" ]
}

@test "internal on: off by hand and for another display too, the panel stays off for that one, with nothing sent" {
  # The lid shut on a dock: the clamshell's rule has the panel off, as a
  # reload would keep it; its pass lights the panel when it is time.
  write_file "$toggles/internal-monitor-disable.lua" "$panel_rule"$'\n'
  write_file "$toggles/internal-monitor-clamshell.lua" "$panel_rule"$'\n'
  displays "$(display eDP-1 2 off)" "$(display DP-2 1 on)"
  lid closed
  docked
  run nova-hyprland-monitor-internal on
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  [ -e "$toggles/internal-monitor-clamshell.lua" ]
  fails grep -q '^hyprctl \(eval\|reload\)' "$CALLS"
}

@test "internal toggle: off when on, on when off; off while mirrored is left as it is" {
  displays "$(display eDP-1 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$toggles/internal-monitor-disable.lua")" = "$panel_rule" ]
  run nova-hyprland-monitor-internal toggle
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  grep -qF "Laptop display enabled" "$CALLS"
  write_file "$toggles/internal-monitor-mirror.lua" $'x\n'
  : >"$CALLS"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 0 ]
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
  fails grep -q 'reload\|notification' "$CALLS"
}

@test "internal off: no panel, or one whose name cannot go into Lua, is said and refused" {
  displays "$(display DP-2 1 on)" "$(display HDMI-A-1 1 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  grep -qF "nova-notification-send -g 󰍹 No laptop display found" "$CALLS"
  displays "$(display 'eDP-1"x' 2 on)" "$(display DP-2 1 on)"
  run nova-hyprland-monitor-internal off
  [ "$status" -eq 1 ]
  grep -qF "nova-notification-send -g 󰍹 Refusing unsafe monitor name" "$CALLS"
  [ ! -e "$toggles/internal-monitor-disable.lua" ]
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
  [ "$(grep -v '^hyprctl monitors' "$CALLS")" = "$on_eval"'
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
  # One reload takes the rule up: the panel was on, so there was none to drop.
  [ "$(grep -c '^hyprctl reload' "$CALLS")" -eq 1 ]
  grep -qF "Mirroring enabled (DP-2)" "$CALLS"
  run nova-hyprland-monitor-internal-mirror toggle
  [ ! -e "$toggles/internal-monitor-mirror.lua" ]
  grep -qF "Mirroring disabled" "$CALLS"
}

@test "wake: the brightness back and the panel's pass; lit, just after a pass, the pass is left out" {
  # The lock's waker: a key under it runs the pass, a wake the lid's pass
  # has just made (nova caffeine open, then nova-shell lock wake) does not
  # run it again (tests/qml/lock-screen-off-test.qml).
  stub nova-brightness-display
  stub nova-brightness-keyboard
  stub nova-hyprland-monitor-clamshell
  run nova-system-wake
  [ "$status" -eq 0 ]
  [ "$(cut -d' ' -f1,2 "$CALLS")" = "nova-brightness-display on
nova-brightness-keyboard restore
nova-hyprland-monitor-clamshell " ]
  : >"$CALLS"
  run nova-system-wake lit
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "nova-brightness-display on
nova-brightness-keyboard restore" ]
  : >"$CALLS"
  run nova-system-wake sideways
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-system-wake [lit]" ]
  [ ! -s "$CALLS" ]
}

@test "internal and mirror: a wrong action is the usage, before Hyprland is asked" {
  for script in nova-hyprland-monitor-internal nova-hyprland-monitor-internal-mirror; do
    run "$script" sideways
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: $script {on|off|toggle|recover}" ]
  done
  [ ! -s "$CALLS" ]
}

# The lid's three cases are logind's to decide, and Nova's lid handling
# follows them: with a display plugged in (logind's "docked"), a shut lid
# sleeps nothing, on battery too, and the panel goes off (above); with none
# it sleeps; a display unplugged with the lid still shut is a lid shut now,
# which logind rechecks at once (HoldoffTimeoutSec aside, after a wake or a
# start). HandleLidSwitchDocked is systemd's ignore unless something sets
# it: nothing of Nova's may, and the lid's own setting is sleep.
@test "logind: a shut lid sleeps, and docked it is left alone, as nothing of Nova's says otherwise" {
  local conf=$REPO_ROOT/data/systemd/logind.conf.d/10-nova.conf
  grep -qx 'HandleLidSwitch=sleep' "$conf"
  fails grep -qE '^[[:space:]]*(HandleLidSwitchDocked|LidSwitchIgnoreInhibited)[[:space:]]*=' "$conf"
  # Every logind setting Nova writes anywhere (the drop-ins, nova power's).
  run bash -c "grep -rnE --exclude='*.md' 'HandleLidSwitchDocked[[:space:]]*=|LidSwitchIgnoreInhibited[[:space:]]*=' '$REPO_ROOT/data' '$REPO_ROOT/src' '$REPO_ROOT/packaging'"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  # The wait after a wake for a dock's displays is less than systemd's 30 s.
  [ "$(sed -n 's/^HoldoffTimeoutSec=\([0-9]*\)s$/\1/p' "$conf")" -lt 30 ]
}
