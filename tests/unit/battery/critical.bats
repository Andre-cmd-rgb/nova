#!/usr/bin/env bats

# nova-battery-critical, run by the shell's battery service where Nova
# hibernates before a battery that runs out early: it hibernates where the
# computer can, and shuts down where it cannot, as UPower would. Nothing is
# asked of the machine's own systemd: both are stubs.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/bin/bash\necho "systemctl $*" >>"$SCRATCH/calls"\n' >"$SCRATCH/bin/systemctl"
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/bin/bash\n[[ $(cat "$SCRATCH/can" 2>/dev/null) == yes ]]\n' >"$SCRATCH/bin/nova-hibernation-available"
  chmod +x "$SCRATCH/bin/systemctl" "$SCRATCH/bin/nova-hibernation-available"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

critical="$REPO_ROOT/src/cli/bin/nova-battery-critical"

@test "where the computer can hibernate, it hibernates" {
  echo yes >"$SCRATCH/can"
  run "$critical"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "systemctl hibernate" ]
}

@test "where it cannot, it shuts down, as UPower would" {
  run "$critical"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "systemctl poweroff" ]
}
