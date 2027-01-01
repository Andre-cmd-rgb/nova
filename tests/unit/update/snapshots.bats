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
  # What the buttons run: the restart after either starts the system itself.
  stub pkexec 'echo "$*" >>"$SCRATCH/did"'
  stub limine-snapper-restore 'echo "restore in $XDG_SESSION_TYPE" >>"$SCRATCH/did"'
  stub nova-system-reboot 'echo restart >>"$SCRATCH/did"'
  mapfile -t argv < <(jq -r '.[0].argv[]' "$SCRATCH/buttons")
  [ "${argv[0]}" = nova-launch-tui ]
  # In its terminal: no second one is opened.
  XDG_SESSION_TYPE=wayland "${argv[@]:2}" </dev/null || true
  [ "$(cat "$SCRATCH/did")" = $'/usr/lib/nova/nova-leave-snapshot\nrestore in tty' ]
  rm "$SCRATCH/did"
  mapfile -t argv < <(jq -r '.[1].argv[]' "$SCRATCH/buttons")
  "${argv[@]}"
  [ "$(cat "$SCRATCH/did")" = $'/usr/lib/nova/nova-leave-snapshot\nrestart' ]
}

@test "what Limine starts next is the system itself, and not the snapshot it was left in" {
  local efivars=$SCRATCH/efivars last
  last=$efivars/LimineLastBootedEntry-03884334-1756-4978-9c8c-86fb8998b4ea
  sed "s,/sys/firmware/efi/efivars,$efivars,; s,PATH=/usr/bin,PATH=$BIN:/usr/bin," "$REPO_ROOT/src/update/nova-leave-snapshot" >"$SCRATCH/leave"
  chmod +x "$SCRATCH/leave"
  stub chattr 'echo "$1 ${2##*/}" >>"$CALLS"'
  # A computer that starts without UEFI has none, one without Limine not this one.
  "$SCRATCH/leave"
  mkdir "$efivars"
  "$SCRATCH/leave"
  [ -z "$(ls "$efivars")" ]
  # Four bytes of attributes, then the path of the entry, as Limine writes it.
  printf '\7\0\0\0CachyOS/linux-cachyos\0' >"$SCRATCH/itself"
  printf '\7\0\0\0CachyOS/Snapshots/9  │ 2027-01-01 21:42:04/linux-cachyos\0' >"$last"
  "$SCRATCH/leave"
  cmp "$last" "$SCRATCH/itself"
  [ "$(cat "$CALLS")" = "-i ${last##*/}"$'\n'"+i ${last##*/}" ]
  printf '\7\0\0\0CachyOS/Snapshots/9 │ a\\/b/linux-cachyos\0' >"$last"
  "$SCRATCH/leave"
  cmp "$last" "$SCRATCH/itself"
  # Anything else is not even written.
  printf '\7\0\0\0Others/Windows\0' >"$last"
  cp "$last" "$SCRATCH/windows"
  : >"$CALLS"
  "$SCRATCH/leave"
  cmp "$last" "$SCRATCH/windows"
  [ ! -s "$CALLS" ]
  # It takes nothing from who calls it.
  run "$SCRATCH/leave" "$last"
  [ "$status" -eq 2 ]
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
