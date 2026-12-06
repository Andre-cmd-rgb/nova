#!/usr/bin/env bats

# nova-session-first-unlock: a new account's first unlock opens the welcome,
# until the welcome is closed; an account without the marker from Nova's
# skel never sees it. A login keyring still locked is reported, and only then.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" XDG_RUNTIME_DIR="$SCRATCH/run" XDG_STATE_HOME="$SCRATCH/state"
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  # gnome-keyring as a new client's first question finds it now and then: a
  # collection's property asked before the daemon has taken the client in
  # aborts it, and it comes back with every keyring locked. busctl's one call
  # is always a client's first.
  printf '#!/bin/bash\necho "busctl $*" >>"$CALLS"\necho "Failed to get property Locked on interface org.freedesktop.Secret.Collection: Message recipient disconnected from message bus without replying" >&2\nexit 1\n' >"$SCRATCH/bin/busctl"
  # Asked on one connection, a property of the service first: open.
  printf '#!/bin/bash\necho "nova-keyring-migrate $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-keyring-migrate"
  for name in systemctl logger; do
    printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n' "$name" >"$SCRATCH/bin/$name"
  done
  # The shell, which opens the welcome when asked.
  printf '#!/bin/bash\necho "nova-shell $*" >>"$CALLS"\necho ok\n' >"$SCRATCH/bin/nova-shell"
  ln -s "$REPO_ROOT/src/cli/bin/nova-welcome" "$SCRATCH/bin/nova-welcome"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

unlock() { "$REPO_ROOT/data/session/bin/nova-session-first-unlock"; }

@test "a new account is welcomed at each start until it closes the welcome" {
  mkdir -p "$XDG_STATE_HOME/nova"
  cp "$REPO_ROOT/data/skel/.local/state/nova/welcome-pending" "$XDG_STATE_HOME/nova/"
  run unlock
  [ "$status" -eq 0 ]
  grep -qx 'nova-shell shell summon nova.welcome {}' "$CALLS"
  # Not closed yet: the next start opens it again.
  : >"$CALLS"
  run unlock
  grep -qx 'nova-shell shell summon nova.welcome {}' "$CALLS"
  # Closed, on any page: never again.
  nova-welcome done
  [ ! -e "$XDG_STATE_HOME/nova/welcome-pending" ]
  : >"$CALLS"
  run unlock
  [ "$status" -eq 0 ]
  fails grep -q '^nova-shell' "$CALLS"
}

@test "an account made before the welcome existed is not welcomed" {
  run unlock
  [ "$status" -eq 0 ]
  grep -qx 'systemctl --user start --no-block nova-unlocked.target' "$CALLS"
  fails grep -q '^nova-shell' "$CALLS"
}

@test "a shell that cannot open the welcome leaves the unlock done, and the welcome for the next start" {
  mkdir -p "$XDG_STATE_HOME/nova"
  : >"$XDG_STATE_HOME/nova/welcome-pending"
  printf '#!/bin/bash\necho "nova-shell: the shell is not running" >&2\nexit 1\n' >"$SCRATCH/bin/nova-shell"
  run unlock
  [ "$status" -eq 0 ]
  [ -e "$XDG_RUNTIME_DIR/nova/unlocked-once" ]
  [ -e "$XDG_STATE_HOME/nova/welcome-pending" ]
}

@test "an open login keyring is asked on one connection, never by a one-shot busctl call, and not reported" {
  run unlock
  [ "$status" -eq 0 ]
  grep -qx 'nova-keyring-migrate --check-login' "$CALLS"
  fails grep -q '^busctl' "$CALLS"
  fails grep -q '^logger' "$CALLS"
}

@test "a login keyring still locked is reported, and the unlock goes on" {
  printf '#!/bin/bash\necho "nova-keyring-migrate: the login keyring is locked" >&2\nexit 1\n' >"$SCRATCH/bin/nova-keyring-migrate"
  printf '#!/bin/bash\necho "b true"\n' >"$SCRATCH/bin/busctl"
  run unlock
  [ "$status" -eq 0 ]
  grep -qx 'logger -t nova-session -p user.warning the login keyring is still locked after the first unlock' "$CALLS"
  grep -qx 'systemctl --user start --no-block nova-unlocked.target' "$CALLS"
}
