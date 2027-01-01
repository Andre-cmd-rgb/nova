#!/usr/bin/env bats

# nova caffeine: a switch the shell and the lid read.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  export NOVA_LID_PATH="$SCRATCH/lid" NOVA_DMI_PATH="$SCRATCH/dmi"
  mkdir -p "$SCRATCH/bin" "$NOVA_LID_PATH/LID0"
  : >"$NOVA_LID_PATH/LID0/state"
  for name in nova-shell nova-system-lid; do
    printf '#!/bin/sh\necho "%s $*" >>"$CALLS"\n' "$name" >"$SCRATCH/bin/$name"
  done
  chmod +x "$SCRATCH/bin/"*
}

teardown() { teardown_scratch; }

@test "on, off and toggle turn the switch and tell the shell" {
  run nova-caffeine on Rendering
  [ "$status" -eq 0 ]
  [ "$output" = "Caffeine is on: the screen stays on. A closed lid locks it, and programs run on." ]
  nova-caffeine armed
  [ "$(nova-caffeine)" = "on: Rendering" ]
  [ "$(cat "$XDG_RUNTIME_DIR/nova/caffeine")" = Rendering ]
  nova-caffeine toggle
  fails nova-caffeine armed
  [ "$(nova-caffeine status)" = off ]
  rm -r "$NOVA_LID_PATH"
  run nova-caffeine toggle
  [ "$output" = "Caffeine is on: the screen stays on." ]
  nova-caffeine off
  fails nova-caffeine armed
  [ "$(sort -u "$CALLS")" = "nova-shell -q idle refresh" ]
  [ "$(wc -l <"$CALLS")" -eq 4 ]
}

@test "turned off with the lid shut, by a job that is done say, the lid is looked at" {
  echo "state: closed" >"$NOVA_LID_PATH/LID0/state"
  nova-caffeine on >/dev/null
  fails grep -q nova-system-lid "$CALLS"
  nova-caffeine off
  [ "$(tail -n 1 "$CALLS")" = "nova-system-lid check" ]
}

@test "a low battery ends it, and has the lid looked at; off already, it does nothing" {
  echo "state: closed" >"$NOVA_LID_PATH/LID0/state"
  nova-caffeine on >/dev/null
  run nova-caffeine low-battery
  [ "$status" -eq 0 ]
  fails nova-caffeine armed
  [ "$(tail -n 1 "$CALLS")" = "nova-system-lid check" ]
  : >"$CALLS"
  nova-caffeine low-battery
  [ ! -s "$CALLS" ]
}

@test "another word is a usage error" {
  run nova-caffeine on for now
  [ "$status" -eq 2 ]
  [[ $output == "Usage: "* ]]
}
