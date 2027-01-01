#!/usr/bin/env bats

# nova-as-root: polkit on a desktop, sudo on a text console.

load ../test_helper

setup() {
  setup_scratch
  mkdir "$SCRATCH/bin"
  export PATH="$SCRATCH/bin:$PATH" CALLS=$SCRATCH/calls NOVA_POLKIT_ACTIONS=$SCRATCH/actions
  mkdir "$NOVA_POLKIT_ACTIONS"
  cp "$REPO_ROOT"/data/*/org.nova.*.policy "$NOVA_POLKIT_ACTIONS/"
  stub pkcheck 'echo "pkcheck $2" >>"$CALLS"; exit "${PKCHECK_STATUS:-0}"'
  stub pkexec 'echo "pkexec $*" >>"$CALLS"; exit 7'
  stub sudo 'echo "sudo $*" >>"$CALLS"; [[ $1 == -v ]] || exit 7'
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

as_root() { "$REPO_ROOT/src/cli/bin/nova-as-root" "$@"; }

@test "on a desktop polkit asks, and the command's own end is the end" {
  WAYLAND_DISPLAY=wayland-1 run as_root true "two words"
  [ "$status" -eq 7 ]
  [ "$(cat "$CALLS")" = "pkexec true two words" ]
  WAYLAND_DISPLAY=wayland-1 run as_root
  [ "$output" = pkexec ]
}

@test "on a text console sudo asks" {
  run as_root true "two words"
  [ "$status" -eq 7 ]
  [ "$(cat "$CALLS")" = $'sudo -v\nsudo -- true two words' ]
  run as_root
  [ "$output" = sudo ]
}

@test "what the person at the computer may do without a password asks for none on a text console, and over ssh sudo does" {
  run as_root /usr/lib/nova/nova-battery-critical-apply
  [ "$(cat "$CALLS")" = $'pkcheck org.nova.battery-critical\npkexec /usr/lib/nova/nova-battery-critical-apply' ]
  rm "$CALLS"
  PKCHECK_STATUS=2 run as_root /usr/lib/nova/nova-locale-apply it_IT.UTF-8
  [ "$(cat "$CALLS")" = $'pkcheck org.nova.locale\nsudo -v\nsudo -- /usr/lib/nova/nova-locale-apply it_IT.UTF-8' ]
}

@test "without the password nothing runs, and it ends as pkexec does" {
  stub sudo 'echo "sudo $*" >>"$CALLS"; exit 1'
  run as_root true
  [ "$status" -eq 126 ]
  [ "$(cat "$CALLS")" = "sudo -v" ]
}
