#!/usr/bin/env bats

# The whole shell at rest, as it is most of the time on battery: each time it
# wakes the processor costs battery, whatever it then does.

bats_require_minimum_version 1.5.0
load ../test_helper

@test "at rest the shell hardly wakes the processor" {
  root=${NOVA_ROOT:-/tmp/nova-root}
  [[ -f $root/usr/share/nova/shell/shell.qml ]] || needs "an installed tree in NOVA_ROOT"
  for tool in sway qs dbus-run-session; do command -v "$tool" >/dev/null || needs "$tool"; done
  setup_scratch
  run --separate-stderr dbus-run-session -- "$BATS_TEST_DIRNAME/idle-session" "$root" "$SCRATCH" 20
  teardown_scratch
  echo "# wake-ups a second, and thousandths of a processor: $output" >&3
  [ "$status" -eq 0 ] || echo "$stderr"
  [ "$status" -eq 0 ]
  read -r wakeups busy <<<"$output"
  ((${wakeups%.*} < 10))
  ((${busy%.*} < 10))
}
