#!/usr/bin/env bats

# The whole shell at rest, as it is most of the time on battery: each time it
# wakes the processor costs battery, whatever it then does.

bats_require_minimum_version 1.5.0
load ../test_helper

@test "at rest the shell hardly wakes the processor" {
  root=${NOVA_ROOT:-/tmp/nova-root}
  [[ -f $root/usr/share/nova/shell/shell.qml ]] || needs "an installed tree in NOVA_ROOT"
  for tool in sway qs dbus-run-session dbus-test-tool; do command -v "$tool" >/dev/null || needs "$tool"; done
  setup_scratch
  run --separate-stderr env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" LANG=C.UTF-8 PATH=/usr/bin \
    XDG_CURRENT_DESKTOP=Nova:Hyprland NOVA_LOGIN=password NOVA_PATH="$root/usr/share/nova" NOVA_LIB="$root/usr/lib/nova" \
    DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent/system-bus NOVA_POWER_SUPPLY=/nonexistent/battery \
    dbus-run-session -- "$BATS_TEST_DIRNAME/idle-session" "$root" "$SCRATCH" 20
  teardown_scratch
  echo "# wake-ups a second, and thousandths of a processor: $output" >&3
  [ "$status" -eq 0 ] || echo "$stderr"
  [ "$status" -eq 0 ]
  read -r wakeups busy <<<"$output"
  # 1.6 and 4.0 on a runner, which has neither Hyprland nor a sound server:
  # what listens to them is started again every few seconds.
  ((${wakeups%.*} < 5))
  ((${busy%.*} < 10))
}
