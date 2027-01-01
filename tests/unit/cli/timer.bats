#!/usr/bin/env bats

# A timer from its words to systemd, and its end. systemd-run, the menu and
# the notification are stubs that log.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls"
  mkdir -p "$HOME" "$SCRATCH/bin"
  for name in systemd-run nova-notification-send pw-play; do stub "$name" 'echo "${0##*/} $*" >>"$CALLS"'; done
  stub nova-clock-time 'echo "at $1"'
  stub systemctl 'if [[ $* == *list-units* ]]; then cat "$SCRATCH/units"; else echo "systemctl $*" >>"$CALLS"; fi'
  echo '[]' >"$SCRATCH/units"
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "a timer is set by the wall clock, and can be stopped from its notice" {
  before=$(date +%s)
  nova-timer 90m 'Tea & $HOME'
  name=$(grep -o 'nova-timer-[0-9]*-[0-9]*' "$CALLS" | head -n 1)
  end=${name#nova-timer-} end=${end%-*}
  ((end >= before + 5400 && end <= before + 5410))
  grep '^systemd-run ' "$CALLS" | grep -qF -- "--expand-environment=no --on-calendar=$(date -d "@$end" '+%F %T') "
  grep '^systemd-run ' "$CALLS" | grep -q -- '--over 1 hour 30 minutes Tea & \$HOME$'
  grep '^nova-notification-send ' "$CALLS" | grep -qF "Timer set for 1 hour 30 minutes Tea & \$HOME  ·  Ends at at $end"
  grep '^nova-notification-send ' "$CALLS" | grep -qF "\"stop\",\"$name.timer\""
}

@test "what is no time is no timer" {
  for words in 0 -5 tea 2000h '1;ls'; do
    run nova-timer "$words"
    [ "$status" -eq 2 ]
  done
  [ ! -s "$CALLS" ]
}

@test "its end stays on the screen until it is closed, and is heard" {
  nova-timer --over '10 minutes' ''
  grep -q '^nova-notification-send .*-u critical -- Time is up The timer of 10 minutes is over\.$' "$CALLS"
  grep -q '^pw-play ' "$CALLS"
}

@test "without a time it offers those running to stop, then how long" {
  end=$(($(date +%s) + 250))
  printf '[{"unit":"nova-timer-%s-7.timer","description":"Tea"}]' "$end" >"$SCRATCH/units"
  stub nova-menu-select 'printf "%s\n" "$@" >"$SCRATCH/offered"; cut -f 2- <<<"$2"'
  nova-timer
  sed -n 2p "$SCRATCH/offered" | grep -q "Stop “Tea”.Ends at at $end, in 4 minutes"
  grep -qx 'systemctl --user stop nova-timer-[0-9]*-7.timer' "$CALLS"
  stub nova-menu-select 'echo "25 minutes"'
  nova-timer
  grep '^systemd-run ' "$CALLS" | grep -q -- '--over 25 minutes $'
}
