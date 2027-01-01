#!/usr/bin/env bats

# install.sh before its first question: whether CachyOS's Quickshell goes with
# its Qt, asked of the real pacman and a repository of the test's own.

load ../test_helper
load ../update/computer

setup_file() { make_computer; }

setup() {
  setup_scratch
  take_computer
  export CALLS=$SCRATCH/calls TMPDIR=$SCRATCH/tmp
  mkdir "$TMPDIR"
  : >"$SCRATCH/nova.pkg.tar.zst"
  stub sudo 'echo sudo >>"$CALLS"'
  stub curl '[[ ${*: -1} != file://* ]] || exec /usr/bin/curl "$@"; exit 1'
  write_file "$FILES/quickshell/.BUILDINFO" $'format = 2\ninstalled = qt6-base-6.12.0-2-x86_64\ninstalled = sway-1.11-1-x86_64\n'
  offer quickshell 0.3.2-1.1
}

teardown() { teardown_scratch; }

put_on() {
  : >"$CALLS"
  run setsid -w bash "$REPO_ROOT/install.sh" --yes --package "$SCRATCH/nova.pkg.tar.zst" </dev/null
}

@test "with a Quickshell for another Qt it says when to come back, and asks nothing" {
  offer qt6-base 6.13.0-1.1
  put_on
  [ "$status" -eq 1 ]
  [[ $output == *"CachyOS has Qt 6.13, and Quickshell for Qt 6.12."*"Run this again in a day or two."* ]]
  [[ $output != *"This will:"* ]]
  [ ! -s "$CALLS" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "a patch release of Qt is no reason to wait" {
  offer qt6-base 6.12.1-1.1
  put_on
  [ "$status" -eq 0 ]
  grep -qx sudo "$CALLS"
}

@test "where it cannot tell, it goes on" {
  offer qt6-base 6.13.0-1.1
  stub curl 'exit 1'
  put_on
  [ "$status" -eq 0 ]
  rm -r "$COMPUTER/repos/cachyos"
  put_on
  [ "$status" -eq 0 ]
  grep -qx sudo "$CALLS"
}
