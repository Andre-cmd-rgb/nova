#!/usr/bin/env bats

# The lock from the command line: nova-system-lock, and what
# nova-hyprland-session-locked says of it, against stubs.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin"
  stub nova-shell 'echo ok'
  stub nova-session-pgrep 'exit 1'
  stub 1password
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "the shell locks; without 1Password nothing else is asked" {
  run nova-system-lock
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf '%s\n' 'nova-shell lock lock' 'nova-session-pgrep -x 1password')" ]
}

@test "a lock that was not taken is said, and fails" {
  for answer in 'exit 1' 'echo failed'; do
    stub nova-shell "$answer"
    run nova-system-lock
    [ "$status" -eq 1 ]
    [[ $output == *"the screen is not locked"* ]]
  done
}

@test "1Password running is locked too, and a lock of it under way is not doubled" {
  stub nova-session-pgrep 'exit 0'
  run nova-system-lock
  [ "$status" -eq 0 ]
  for _ in {1..40}; do grep -q '^1password' "$CALLS" && break; sleep 0.05; done
  grep -qx '1password --lock' "$CALLS"
  : >"$CALLS"
  exec {held}>"$XDG_RUNTIME_DIR/nova-1password-lock.lock"
  flock "$held"
  run nova-system-lock
  sleep 0.3
  exec {held}>&-
  fails grep -q '^1password' "$CALLS"
}

@test "a session is locked, unlocked, or Hyprland does not say" {
  says() { stub hyprctl "$1"; run nova-hyprland-session-locked; [ "$status" -eq "$2" ]; }
  says 'echo true' 0
  says 'printf false' 1
  says 'echo "unknown request"' 2
  says 'exit 1' 2
}
