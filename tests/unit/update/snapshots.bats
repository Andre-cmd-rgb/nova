#!/usr/bin/env bats

# What nova-snapshots says of the snapshots in Limine's menu, with stand-ins
# for the journal and the notification.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin
  mkdir -p "$BIN" "$SCRATCH/proc"
  export PATH="$BIN:$PATH" NOVA_PROC=$SCRATCH/proc XDG_STATE_HOME=$SCRATCH/state CALLS=$SCRATCH/calls SAID=''
  : >"$CALLS"
  started_from /@
  stub limine-snapper-sync ''
  stub journalctl 'echo "journalctl $*" >>"$CALLS"; [[ -z $SAID ]] || printf "%s\n" "$SAID"'
  stub nova-notification-send 'printf "%s\n" "$@" >>"$SCRATCH/sent"'
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

started_from() { # subvolume
  echo "quiet root=UUID=1 rootflags=subvol=$1 rw splash" >"$NOVA_PROC/cmdline"
}

look() { "$REPO_ROOT/src/update/nova-snapshots"; }

@test "nothing to say, nothing said" {
  look
  [ ! -e "$SCRATCH/sent" ]
}

@test "without Limine's snapshots nothing is looked at" {
  rm "$BIN/limine-snapper-sync"
  ! command -v limine-snapper-sync >/dev/null || skip "this computer has them"
  started_from /@/.snapshots/12/snapshot
  look
  [ ! -s "$CALLS" ]
  [ ! -e "$SCRATCH/sent" ]
}

@test "in a snapshot: that it is one, once a session, with the way to keep it and the way out" {
  started_from /@/.snapshots/12/snapshot
  look
  look
  [ "$(grep -cx 'This is a snapshot of the system' "$SCRATCH/sent")" -eq 1 ]
  sed -n '/^--buttons$/,$p' "$SCRATCH/sent" | sed 1d >"$SCRATCH/buttons"
  [ "$(jq -r '[.[].says] | join(" ")' "$SCRATCH/buttons")" = 'Restore now Restart' ]
  [ "$(jq -r '.[1].argv | join(" ")' "$SCRATCH/buttons")" = nova-system-reboot ]
  # What the button runs, in its terminal: no second one is opened.
  stub limine-snapper-restore 'echo "restore in $XDG_SESSION_TYPE" >"$SCRATCH/restored"'
  mapfile -t argv < <(jq -r '.[0].argv[]' "$SCRATCH/buttons")
  [ "${argv[0]}" = nova-launch-tui ]
  XDG_SESSION_TYPE=wayland "${argv[@]:2}" </dev/null || true
  [ "$(cat "$SCRATCH/restored")" = "restore in tty" ]
}

@test "as the session starts, it speaks once there is something that waits for the shell" {
  for unit in nova-snapshots nova-update-unfinished; do
    grep -qx 'After=nova-notification-name.service' "$REPO_ROOT/src/update/units/$unit.service" || { echo "$unit"; false; }
  done
}

@test "the boot menu could not be given a snapshot: said with the reason, and looked for from then on" {
  export SAID=$'an older one\nNot enough free space on /boot'
  look
  grep -qx 'limine-snapper-sync: Not enough free space on /boot' "$SCRATCH/sent"
  grep -q '^journalctl -b ' "$CALLS"
  rm "$SCRATCH/sent"
  SAID='' look
  [ ! -e "$SCRATCH/sent" ]
  tail -n 1 "$CALLS" | grep -q -- '^journalctl --since @[0-9]* '
}
