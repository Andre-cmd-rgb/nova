#!/usr/bin/env bats

# Cachy-Update's daily look for updates stands still in Nova's session
# (nova-one-updater.service), and goes on after it where it was on before.

load ../test_helper

setup() {
  setup_scratch
  unit=$REPO_ROOT/src/update/units/nova-one-updater.service
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho "$*" >>"%s/calls"\n[ "$3" != is-enabled ] || exit "$DISABLED"\n' "$SCRATCH" >"$SCRATCH/bin/systemctl"
  chmod +x "$SCRATCH/bin/systemctl"
}

teardown() { teardown_scratch; }

# A command of the unit's, as systemd runs it.
command_of() { # Start|Stop [exit status of is-enabled]
  : >"$SCRATCH/calls"
  PATH="$SCRATCH/bin:$PATH" DISABLED=${2:-0} bash -c "$(sed -n "s|^Exec$1=-||p" "$unit" | sed 's|^/usr/bin/||')" || true
}

@test "theirs is stopped with Nova's session, and started again at its end" {
  grep -qx 'PartOf=nova-session.target' "$unit"
  grep -qx 'RemainAfterExit=yes' "$unit"
  command_of Start
  [ "$(cat "$SCRATCH/calls")" = '--user stop arch-update.timer arch-update.service' ]
  command_of Stop
  [ "$(tail -n 1 "$SCRATCH/calls")" = '--user --no-block start arch-update.timer' ]
}

@test "one the person turned off stays off" {
  command_of Stop 1
  [ "$(cat "$SCRATCH/calls")" = '--user --quiet is-enabled arch-update.timer' ]
}
