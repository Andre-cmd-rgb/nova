#!/usr/bin/env bats

# nova-session-ready, which Hyprland runs once it is up: the session's
# environment handed to what systemd and D-Bus start, then Nova's units, then
# uwsm told what to take back at logout. Stand-ins write down what they were
# asked, in order.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin" "$SCRATCH/state/nova"
  : >"$SCRATCH/state/nova/welcomed"
  local tool
  for tool in dbus-update-activation-environment systemctl uwsm; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$tool" "$SCRATCH" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
}

teardown() { teardown_scratch; }

ready() { # [name=value...]
  env -i PATH="$SCRATCH/bin:/usr/bin" XDG_STATE_HOME="$SCRATCH/state" WAYLAND_DISPLAY=wayland-1 DISPLAY=:1 DE=generic "$@" \
    "$REPO_ROOT/data/session/bin/nova-session-ready"
}

@test "the environment goes out before Nova's units start, and uwsm is told the same names last" {
  ready 'MINE=two words' $'LINES_OF=a\nb=c'
  mapfile -t calls <"$SCRATCH/calls"
  [ "${#calls[@]}" -eq 5 ]
  [[ ${calls[0]} == "dbus-update-activation-environment --systemd "* ]]
  [ "${calls[1]}" = "systemctl --user start --no-block nova-session.target" ]
  [[ ${calls[4]} == "uwsm finalize "* ]]
  [ "${calls[0]#*--systemd }" = "${calls[4]#*finalize }" ]
  [ "$(tr ' ' '\n' <<<"${calls[4]#*finalize }" | LC_ALL=C sort | paste -sd' ')" = \
    "DE DISPLAY LINES_OF MINE PATH WAYLAND_DISPLAY XDG_STATE_HOME" ]
}

# Before uwsm says the desktop is up, which is what they wait for. systemctl
# stops none of several units where it does not know one, and hardly a computer
# has all three.
@test "no second network or Bluetooth icon starts, and CachyOS's welcome not at the login that shows Nova's" {
  stopped() { sed -n 's/^systemctl --user stop --no-block //p' "$SCRATCH/calls" | paste -sd'|'; }
  ready
  [ "$(stopped)" = 'app-nm\x2dapplet@autostart.service|app-blueman@autostart.service' ]
  rm "$SCRATCH/state/nova/welcomed" "$SCRATCH/calls"
  ready
  [ "$(stopped)" = 'app-nm\x2dapplet@autostart.service|app-blueman@autostart.service|app-cachyos\x2dhello@autostart.service' ]
  [[ $(tail -n 1 "$SCRATCH/calls") == "uwsm finalize "* ]]
}

# Any of them in the user manager would be every later unit's.
@test "what belongs to Hyprland's own process is not handed on, nor a name no shell can have" {
  ready INVOCATION_ID=a JOURNAL_STREAM=1:2 NOTIFY_SOCKET=/x MANAGERPID=1 MANAGERPIDFDID=3 SYSTEMD_EXEC_PID=4 \
    MEMORY_PRESSURE_WATCH=/y LISTEN_FDS=1 WATCHDOG_USEC=9 TERM=linux SHLVL=2 'BASH_FUNC_x%%=() { :; }' 1BAD=x
  [ "$(sed -n 's/^uwsm finalize //p' "$SCRATCH/calls" | tr ' ' '\n' | LC_ALL=C sort | paste -sd' ')" = \
    "DE DISPLAY PATH WAYLAND_DISPLAY XDG_STATE_HOME" ]
}
