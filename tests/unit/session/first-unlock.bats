#!/usr/bin/env bats

# nova-session-first-unlock: says that the password was typed once since the
# start, and opens the welcome of an account that has not seen it.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" XDG_RUNTIME_DIR="$SCRATCH/run" XDG_STATE_HOME="$SCRATCH/state"
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  # The shell, which opens the welcome when asked.
  printf '#!/bin/bash\necho "nova-shell $*" >>"$CALLS"\necho ok\n' >"$SCRATCH/bin/nova-shell"
  ln -s "$REPO_ROOT/src/cli/bin/nova-welcome" "$SCRATCH/bin/nova-welcome"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

unlock() { "$REPO_ROOT/data/session/bin/nova-session-first-unlock"; }

@test "the first unlock is noted, and welcomes an account once" {
  unlock
  [ -e "$XDG_RUNTIME_DIR/nova/unlocked-once" ]
  unlock
  [ "$(cat "$CALLS")" = 'nova-shell shell summon nova.welcome {}' ]
}

@test "a shell that cannot open the welcome leaves the unlock done" {
  printf '#!/bin/bash\necho "nova-shell: the shell is not running" >&2\nexit 1\n' >"$SCRATCH/bin/nova-shell"
  printf '#!/bin/bash\n' >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/sleep"
  run unlock
  [ "$status" -eq 0 ]
  [ -e "$XDG_RUNTIME_DIR/nova/unlocked-once" ]
}
