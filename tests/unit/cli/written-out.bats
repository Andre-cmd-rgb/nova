#!/usr/bin/env bats

# nova-written-out: what an installation or a removal changes is on the disk
# by its end, and the boot menu all the while.

load ../test_helper

setup() {
  setup_scratch
  mkdir "$SCRATCH/bin"
  export PATH="$SCRATCH/bin:$PATH" CALLS=$SCRATCH/calls
  stub sync 'echo "sync $*" >>"$CALLS"'
  stub stat '[[ $4 == /boot ]] && echo msdos || echo btrfs'
  # The snapshots' service is at it still as the command ends.
  stub pgrep 'if [[ -e $SCRATCH/menu ]]; then echo "the menu is written" >>"$CALLS"; exit 1; fi; : >"$SCRATCH/menu"'
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

written_out=$REPO_ROOT/src/cli/bin/nova-written-out

@test "the boot menu while the command runs, everything after it and its service, and its own end is the end" {
  stub work 'sleep 1; echo "$* is done" >>"$CALLS"; exit 7'
  run "$written_out" work "two words"
  [ "$status" -eq 7 ]
  [ "$(head -n 2 "$CALLS")" = $'sync -f /boot\nsync /boot' ]
  # One more of the boot menu may be under way as the command ends.
  [ "$(tail -n 6 "$CALLS")" = $'the menu is written\nsync -f /boot\nsync /boot\nsync -f / /var\nsync -f /boot\nsync /boot' ]
}

@test "a script reads it in, and names the folders it changed besides" {
  run bash -euc "source '$written_out'; [[ ! -e \$CALLS ]]; : >\"\$SCRATCH/menu\"; settled /home"
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = $'the menu is written\nsync -f /boot\nsync /boot\nsync -f / /var /home\nsync -f /boot\nsync /boot' ]
}
