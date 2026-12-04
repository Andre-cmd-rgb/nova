#!/usr/bin/env bats

# nova power lid, hibernate and button, their root half, and the lid-close
# handler that darkens the panel when a plugged-in lid only locks. logind,
# systemd, pkexec and Hyprland are stubs.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" XDG_CONFIG_HOME="$SCRATCH/config"
  export NOVA_POWER_SLEEP_APPLY="$REPO_ROOT/src/power/bin/nova-power-sleep-apply"
  export NOVA_LID_DROPIN="$SCRATCH/etc/logind.conf.d/20-nova-lid.conf"
  export NOVA_HIBERNATE_DROPIN="$SCRATCH/etc/sleep.conf.d/20-nova-hibernate.conf"
  mkdir -p "$SCRATCH/bin"
  stub pkexec '"$@"'
  stub systemctl
  stub nova-system-sleep
  # logind: the lid's actions and whether it can hibernate, from files.
  stub busctl 'case $* in
  *HandleLidSwitchExternalPower) echo "s \"$(<"$SCRATCH/lid-ac")\"" ;;
  *HandleLidSwitch) echo "s \"$(<"$SCRATCH/lid")\"" ;;
  *CanHibernate) echo "s \"$(<"$SCRATCH/can-hibernate")\"" ;;
esac'
  printf '' >"$SCRATCH/lid-ac"
  echo sleep >"$SCRATCH/lid"
  echo yes >"$SCRATCH/can-hibernate"
  stub systemd-analyze 'cat "$SCRATCH/sleep.conf"'
  ln -s "$REPO_ROOT/src/cli/bin/nova-hibernation-available" "$SCRATCH/bin/"
  printf '# /usr/lib/systemd/sleep.conf.d/10-nova.conf\n[Sleep]\nHibernateDelaySec=2h\nHibernateOnACPower=no\n' >"$SCRATCH/sleep.conf"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

cli() { "$REPO_ROOT/src/cli/bin/nova-power-$1" "${@:2}"; }

@test "lid: what logind does plugged in, as on battery when it says nothing of its own" {
  run cli lid
  [ "$output" = sleep ]
  echo lock >"$SCRATCH/lid-ac"
  run cli lid
  [ "$output" = lock ]
  echo suspend-then-hibernate >"$SCRATCH/lid-ac"
  run cli lid
  [ "$output" = sleep ]
  echo ignore >"$SCRATCH/lid-ac"
  run cli lid
  [ "$output" = ignore ]
}

@test "lid lock: a logind drop-in, logind reloaded; lid sleep takes it away" {
  run cli lid lock
  [ "$status" -eq 0 ]
  grep -qx 'HandleLidSwitchExternalPower=lock' "$NOVA_LID_DROPIN"
  [ "$(stat -c %a "$NOVA_LID_DROPIN")" = 644 ]
  grep -qx "pkexec $NOVA_POWER_SLEEP_APPLY lid lock" "$CALLS"
  grep -qx 'systemctl reload systemd-logind' "$CALLS"
  run cli lid sleep
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_LID_DROPIN" ]
}

@test "lid takes sleep or lock, nothing else" {
  for bad in ignore poweroff ''; do
    run cli lid "$bad"
    [ "$status" -eq 2 ]
  done
  run cli lid lock now
  [ "$status" -eq 2 ]
  [ ! -e "$NOVA_LID_DROPIN" ]
  fails grep -q pkexec "$CALLS"
}

@test "hibernate: the last word of the merged sleep configuration" {
  run cli hibernate
  [ "$output" = 2h ]
  printf '# /etc/systemd/sleep.conf.d/20-nova-hibernate.conf\n[Sleep]\nHibernateDelaySec=4h\n' >>"$SCRATCH/sleep.conf"
  run cli hibernate
  [ "$output" = 4h ]
  printf '[Sleep]\nAllowSuspendThenHibernate=no\n' >>"$SCRATCH/sleep.conf"
  run cli hibernate
  [ "$output" = never ]
}

@test "hibernate: hours write a drop-in, never another, and Nova's 2h none" {
  run cli hibernate 4h
  [ "$status" -eq 0 ]
  grep -qx 'HibernateDelaySec=4h' "$NOVA_HIBERNATE_DROPIN"
  run cli hibernate never
  grep -qx 'AllowSuspendThenHibernate=no' "$NOVA_HIBERNATE_DROPIN"
  fails grep -q HibernateDelaySec "$NOVA_HIBERNATE_DROPIN"
  run cli hibernate 2h
  [ ! -e "$NOVA_HIBERNATE_DROPIN" ]
  fails grep -q 'systemctl reload' "$CALLS"
}

@test "hibernate takes 1h to 24h or never, and fails where it cannot hibernate" {
  for bad in 0h 25h 1 1.5h 90m forever; do
    run cli hibernate "$bad"
    [ "$status" -eq 2 ]
    run "$NOVA_POWER_SLEEP_APPLY" hibernate "$bad"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$NOVA_HIBERNATE_DROPIN" ]
  echo na >"$SCRATCH/can-hibernate"
  run cli hibernate
  [ "$status" -eq 1 ]
  run cli hibernate 4h
  [ "$status" -eq 1 ]
  [ ! -e "$NOVA_HIBERNATE_DROPIN" ]
}

# logind says "yes" only while nothing holds sleep off: a download or an agent
# that does leaves the computer one that can hibernate, and the choice stays.
@test "hibernate: a program holding sleep off leaves the choice, as logind's newer words do too" {
  for held in inhibited inhibitor-blocked challenge; do
    echo "$held" >"$SCRATCH/can-hibernate"
    run cli hibernate
    [ "$status" -eq 0 ]
    [ "$output" = 2h ]
  done
  run cli hibernate 4h
  [ "$status" -eq 0 ]
  grep -qx 'HibernateDelaySec=4h' "$NOVA_HIBERNATE_DROPIN"
}

@test "button: the menu until sleep or off is chosen, and back" {
  run cli button
  [ "$output" = menu ]
  cli button sleep
  run cli button
  [ "$output" = sleep ]
  cli button off
  run cli button
  [ "$output" = off ]
  cli button menu
  [ ! -e "$XDG_CONFIG_HOME/nova/power-button" ]
  echo nonsense >"$XDG_CONFIG_HOME/nova/power-button"
  run cli button
  [ "$output" = menu ]
  run cli button reboot
  [ "$status" -eq 2 ]
}

@test "button press does what is chosen" {
  stub nova-menu
  stub nova-system-shutdown
  # The screen unlocked, as the shell says (a press behind the lock is
  # tests/unit/cli/power-button.bats').
  stub nova-shell 'echo "{\"locked\": false}"'
  cli button press
  grep -qx 'nova-menu toggle system' "$CALLS"
  cli button sleep
  cli button press
  grep -qx 'nova-system-sleep ' "$CALLS"
  cli button off
  cli button press
  grep -qx 'nova-system-shutdown ' "$CALLS"
}

# The lid-close handler, its world stubbed: the lid shut, no external display,
# the lock secure, the internal panel eDP-1, and plugged in by systemd's
# answer, logind's (1) or not (0).
lid_close() {
  stub nova-hw-laptop-closed
  stub nova-hw-external-monitors 'exit 1'
  stub nova-system-lock
  stub nova-hyprland-monitor-clamshell
  stub nova-hyprland-monitor-laptop 'echo eDP-1'
  stub nova-shell 'echo "{\"secure\":true}"'
  stub hyprctl
  stub nova-power-lid "echo $1"
  # logind's holds: this computer's own never count here.
  [[ -x $SCRATCH/bin/systemd-inhibit ]] || stub systemd-inhibit
  stub systemd-ac-power "exit $((1 - $2))"
  "$REPO_ROOT/src/cli/bin/nova-system-lid-close"
}

@test "lid close, plugged in and set to lock: locked, then the panel dark" {
  lid_close lock 1
  grep -qx 'nova-system-lock ' "$CALLS"
  grep -qx 'hyprctl dispatch hl.dsp.dpms({ action = "off", monitor = "eDP-1" })' "$CALLS"
  [ "$(grep -o '^nova-system-lock\|^nova-shell\|^hyprctl' "$CALLS" | paste -sd ' ')" = "nova-shell nova-system-lock nova-shell hyprctl" ]
}

# Nothing moves the screens as a lid shuts with no other display: the lock is
# asked for at once, before the rest of a lock, without the half second the
# screens are otherwise given to settle.
@test "lid close: the lock is asked for at once, then the rest of a lock" {
  lid_close sleep 0
  [ "$(grep -m1 -n '^nova-shell' "$CALLS" | cut -d: -f2)" = 'nova-shell lock now' ]
  [ "$(grep -n '^nova-shell lock now\|^nova-system-lock' "$CALLS" | cut -d: -f2 | paste -sd ,)" = 'nova-shell lock now,nova-system-lock ' ]
}

# logind keeps a shut lid running plugged in by systemd's own reading of the
# chargers (HandleLidSwitchExternalPower), and the handler darkens the panel
# by the same: one of its own read the mains adapter alone, and missed a
# charger on a USB-C port's supply that logind counted.
@test "lid close: plugged in is systemd's answer, as logind's, and no reading of the chargers of the CLI's own" {
  lid_close lock 1
  grep -qx 'systemd-ac-power ' "$CALLS"
  run grep -rlE '(/|\})online([^a-z_-]|$)' "$REPO_ROOT/src/cli" "$REPO_ROOT/data" "$REPO_ROOT/installer"
  [ "$status" -eq 1 ]
  [ "$output" = "" ]
}

@test "lid close that will sleep leaves the panel to the sleep" {
  lid_close lock 0
  grep -qx 'nova-system-lock ' "$CALLS"
  fails grep -q hyprctl "$CALLS"
  : >"$CALLS"
  lid_close sleep 1
  fails grep -q hyprctl "$CALLS"
}

@test "lid close during an update, on battery: locked, then the panel dark, as the update goes on" {
  stub systemd-inhibit 'printf "%s\n" "nova update 0 root 4242 systemd-inhibit shutdown:handle-lid-switch Installing Nova v1.1.0 block"'
  lid_close sleep 0
  grep -qx 'nova-system-lock ' "$CALLS"
  grep -qx 'systemd-inhibit --list --no-legend' "$CALLS"
  grep -qx 'hyprctl dispatch hl.dsp.dpms({ action = "off", monitor = "eDP-1" })' "$CALLS"
  # A hold on shutting down alone leaves the lid to sleep.
  : >"$CALLS"
  stub systemd-inhibit 'echo "nova update 0 root 4242 systemd-inhibit shutdown Installing block"'
  lid_close sleep 0
  fails grep -q hyprctl "$CALLS"
}
