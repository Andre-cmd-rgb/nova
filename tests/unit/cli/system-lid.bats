#!/usr/bin/env bats

# nova-system-lid: what a lid that shuts or opens does, docked or not, under
# Caffeine, plugged in and set to lock, and while a program holds the lid.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HOME="$SCRATCH/home" PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  export NOVA_LID_PATH="$SCRATCH/lid" NOVA_PATH="$SCRATCH/nova"
  mkdir -p "$SCRATCH/bin" "$HOME" "$NOVA_PATH/default"
  ln -s "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  write_file "$NOVA_LID_PATH/LID0/state" "state: closed"
  echo '{"data":[[["handle-lid-switch:sleep","Nova","","block",1000,1]]]}' >"$SCRATCH/inhibitors"
  stub busctl 'cat "$SCRATCH/inhibitors"'
  stub systemd-ac-power 'exit 1'
  stub nova-hw-external-monitors 'exit 1'
  stub nova-hyprland-monitor-laptop 'echo eDP-1'
  for name in nova-shell nova-system-lock nova-system-sleep-lock nova-system-sleep nova-hyprland-monitor-clamshell hyprctl; do
    stub "$name"
  done
  dark='hyprctl dispatch hl.dsp.dpms({ action = "off", monitor = "eDP-1" })'
  lit='hyprctl dispatch hl.dsp.dpms({ action = "on", monitor = "eDP-1" })'
  : >"$CALLS"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s${*:+ $*}" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

called() { # what of these it did, a line each
  grep -E '^(nova-system|hyprctl|nova-hyprland-monitor-clamshell|nova-shell)' "$CALLS" || true
}

@test "shut: the screen locks, then the computer sleeps" {
  nova-system-lid shut
  [ "$(called)" = "nova-shell lock now
nova-system-lock
nova-system-sleep-lock 30
nova-system-sleep" ]
}

@test "shut, and the lock late: it waits for it, and sleeps once it is up" {
  stub nova-system-sleep-lock '[[ -e $SCRATCH/asked ]] && exit 0; : >"$SCRATCH/asked"; exit 1'
  nova-system-lid shut
  [ "$(grep -c nova-system-sleep-lock "$CALLS")" -eq 2 ]
  [ "$(tail -n 1 "$CALLS")" = nova-system-sleep ]
  : >"$CALLS"
  stub nova-system-sleep-lock 'echo "state: open" >"$NOVA_LID_PATH/LID0/state"; exit 1'
  nova-system-lid shut
  [ "$(tail -n 1 "$CALLS")" = "nova-system-sleep-lock 30" ]
}

@test "shut, and no lock comes: asleep in the bag all the same, by logind's way, which locks at the wake" {
  stub nova-system-sleep-lock 'exit 1'
  stub systemctl
  timeout 20 nova-system-lid shut
  [ "$(grep -c "nova-system-sleep-lock 30" "$CALLS")" -eq 4 ]
  [ "$(tail -n 1 "$CALLS")" = "systemctl sleep" ]
  # Not while an update holds the lid.
  : >"$CALLS"
  echo '{"data":[[["shutdown:handle-lid-switch","an update","","block",0,2]]]}' >"$SCRATCH/inhibitors"
  timeout 20 nova-system-lid shut
  [ "$(tail -n 1 "$CALLS")" = "$dark" ]
  fails grep -qx "systemctl sleep" "$CALLS"
}

@test "shut, with another display on: the desktop moves over, and nothing locks, under Caffeine neither" {
  stub nova-hw-external-monitors
  nova-system-lid shut
  [ "$(called)" = nova-hyprland-monitor-clamshell ]
  : >"$CALLS"
  write_file "$XDG_RUNTIME_DIR/nova/caffeine" "Keeping the screen on"
  nova-system-lid shut
  [ "$(called)" = nova-hyprland-monitor-clamshell ]
}

@test "shut under Caffeine: it locks, and programs run on with the panel dark, also where no lock comes" {
  write_file "$XDG_RUNTIME_DIR/nova/caffeine" "Keeping the screen on"
  nova-system-lid shut
  [ "$(called)" = "nova-shell lock now
nova-system-lock
nova-system-sleep-lock 30
$dark" ]
  : >"$CALLS"
  stub nova-system-sleep-lock 'exit 1'
  stub systemctl
  nova-system-lid check
  [ "$(tail -n 1 "$CALLS")" = "$dark" ]
  fails grep -qE 'nova-system-sleep$|systemctl' "$CALLS"
}

@test "shut and set to lock: it runs on plugged in, with the panel dark, and sleeps on battery" {
  nova-power-lid lock
  : >"$CALLS"
  stub systemd-ac-power
  nova-system-lid shut
  [ "$(tail -n 1 "$CALLS")" = "$dark" ]
  fails grep -qx nova-system-sleep "$CALLS"
  stub systemd-ac-power 'exit 1'
  nova-system-lid check
  [ "$(tail -n 1 "$CALLS")" = nova-system-sleep ]
}

@test "shut while a program holds the lid: locked, and it runs on with the panel dark" {
  echo '{"data":[[["handle-lid-switch","Nova","","block",1000,1],["shutdown:handle-lid-switch","an update","","block",0,2]]]}' >"$SCRATCH/inhibitors"
  nova-system-lid shut
  grep -qx "nova-system-sleep-lock 30" "$CALLS"
  [ "$(tail -n 1 "$CALLS")" = "$dark" ]
  fails grep -qx nova-system-sleep "$CALLS"
}

@test "another desktop's hold on the keys and the lid, KDE's in the background, keeps no shut laptop awake" {
  echo '{"data":[[["handle-lid-switch","Nova","","block",1000,1],["handle-power-key:handle-suspend-key:handle-hibernate-key:handle-lid-switch","PowerDevil","KDE handles power events","block",1000,2]]]}' >"$SCRATCH/inhibitors"
  nova-system-lid shut
  [ "$(tail -n 1 "$CALLS")" = nova-system-sleep ]
}

@test "a sleep that is refused leaves the panel dark, not lit in a bag" {
  stub nova-system-sleep 'exit 1'
  nova-system-lid shut
  [ "$(tail -n 1 "$CALLS")" = "$dark" ]
}

@test "opened: the panel comes back, and the lock hears of it; a check then does nothing" {
  write_file "$NOVA_LID_PATH/LID0/state" "state: open"
  nova-system-lid opened
  [ "$(called)" = "$lit
nova-hyprland-monitor-clamshell
nova-shell -q lock wake" ]
  : >"$CALLS"
  nova-system-lid check
  [ -z "$(called)" ]
}

@test "opened after a sleep the lock was late for: the panel stays dark until the lock lights it" {
  write_file "$NOVA_LID_PATH/LID0/state" "state: open"
  write_file "$XDG_RUNTIME_DIR/nova/sleep-unsecured"
  nova-system-lid opened
  fails grep -qxF "$lit" "$CALLS"
  grep -qx "nova-shell -q lock wake" "$CALLS"
}

@test "the lid's choice is kept in the settings, sleep by default" {
  [ "$(nova-power-lid)" = sleep ]
  nova-power-lid lock
  [ "$(nova-power-lid)" = lock ]
  [ "$(jq -r .power.lid "$HOME/.config/nova/shell.json")" = lock ]
  nova-power-lid sleep
  [ "$(nova-power-lid)" = sleep ]
  run nova-power-lid off
  [ "$status" -eq 2 ]
}
