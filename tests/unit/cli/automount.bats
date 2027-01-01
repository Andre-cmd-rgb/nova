#!/usr/bin/env bats

# nova-automount, which the lock screen runs: the switch nova-sessiond mounts
# drives by, which names the session it was turned on in. The daemon's side
# is tested with it in src/session/daemon (automount.rs).

load ../test_helper

setup() {
  setup_scratch
  export HYPRLAND_INSTANCE_SIGNATURE=this-session
}

teardown() { teardown_scratch; }

helper="$REPO_ROOT/src/cli/bin/nova-automount"
switch() { echo "$XDG_RUNTIME_DIR/nova/automount"; }

@test "on writes this session's instance into the switch, whole and private" {
  run "$helper" on
  [ "$status" -eq 0 ]
  [ "$(cat "$(switch)")" = this-session ]
  [ "$(stat -c %a "$XDG_RUNTIME_DIR/nova")" = 700 ]
  # Written aside and moved in: nothing half-written is left.
  [ "$(ls -A "$XDG_RUNTIME_DIR/nova")" = automount ]
}

@test "on takes over a switch an earlier session left" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  echo an-earlier-session >"$(switch)"
  run "$helper" on
  [ "$status" -eq 0 ]
  [ "$(cat "$(switch)")" = this-session ]
}

@test "off removes the switch, and is no failure when it is not there" {
  "$helper" on
  run "$helper" off
  [ "$status" -eq 0 ]
  [ ! -e "$(switch)" ]
  run "$helper" off
  [ "$status" -eq 0 ]
}

@test "outside a Hyprland session on turns nothing on" {
  unset HYPRLAND_INSTANCE_SIGNATURE
  run "$helper" on
  [ "$status" -eq 1 ]
  [ "$output" = "nova-automount: not running inside a Hyprland session" ]
  [ ! -e "$(switch)" ]
  HYPRLAND_INSTANCE_SIGNATURE=../elsewhere run "$helper" on
  [ "$status" -eq 1 ]
  [ ! -e "$(switch)" ]
}

# A stick with two partitions, the second encrypted and open. udisks does as
# <body> says.
a_stick() { # body
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/drives.json" <<'END'
{"blockdevices": [{"name": "/dev/sdx", "type": "disk", "mountpoints": [null], "children": [
  {"name": "/dev/sdx1", "type": "part", "mountpoints": ["/run/media/ada/My Photos"]},
  {"name": "/dev/sdx2", "type": "part", "mountpoints": [null], "children": [
    {"name": "/dev/mapper/safe", "type": "crypt", "mountpoints": ["/run/media/ada/Safe"]}]}]}]}
END
  stand_in findmnt 'echo /dev/sdx1'
  stand_in lsblk "case \$1 in -J*) cat '$SCRATCH/drives.json' ;; *) printf '/dev/sdx1\n/dev/sdx\n' ;; esac"
  stand_in nova-notification-send "echo \"said \$*\" >>'$SCRATCH/calls'; echo 5"
  stand_in udisksctl "echo \"\$*\" >>'$SCRATCH/calls'; $1"
  export PATH="$SCRATCH/bin:$PATH"
}
stand_in() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "eject unmounts all of a drive, locks what was encrypted, and says when it can be pulled out" {
  a_stick :
  run "$helper" eject '/run/media/ada/My Photos'
  [ "$status" -eq 0 ]
  mapfile -t calls <"$SCRATCH/calls"
  [[ ${calls[0]} == *'Ejecting “My Photos”…'* ]]
  [ "${calls[1]}" = 'unmount --no-user-interaction -b /dev/sdx1' ]
  [ "${calls[2]}" = 'unmount --no-user-interaction -b /dev/mapper/safe' ]
  [ "${calls[3]}" = 'lock --no-user-interaction -b /dev/sdx2' ]
  [[ ${calls[4]} == *'-r 5 -- You can pull out “My Photos” now'* ]]
  [ "${#calls[@]}" -eq 5 ]
}

@test "a drive in use is not said to be ejected" {
  a_stick 'exit 1'
  run "$helper" eject '/run/media/ada/My Photos'
  [ "$status" -eq 1 ]
  [[ $(tail -n 1 "$SCRATCH/calls") == *'“My Photos” is still in use'*'nova-automount eject /run/media/ada/My Photos' ]]
}

@test "anything else is a usage error" {
  run "$helper" maybe
  [ "$status" -eq 2 ]
  run "$helper"
  [ "$status" -eq 2 ]
  run "$helper" on off
  [ "$status" -eq 2 ]
}
