#!/usr/bin/env bats

# nova-power-profile against a busctl that plays power-profiles-daemon and
# UPower: plugged in it is always performance, and on battery it starts in
# power-saver, with a mode chosen there kept only until the next plug-in.

load ../test_helper

setup() {
  setup_scratch
  export XDG_RUNTIME_DIR="$SCRATCH/run" ACTIVE="$SCRATCH/active" CALLS="$SCRATCH/calls"
  # The power policy's own word, which this computer's /run may hold.
  export NOVA_POWER_SOURCE="$SCRATCH/power-source"
  mkdir -p "$SCRATCH/bin"
  echo balanced >"$ACTIVE"
  : >"$CALLS"
  cat >"$SCRATCH/bin/busctl" <<'EOF'
#!/bin/bash
case "$*" in
  *OnBattery) if [[ ${ON_BATTERY:-} == 1 ]]; then echo "b true"; else echo "b false"; fi ;;
  *get-property*' Profiles')
    # With no driver for performance (PROFILES=2) it has the other two alone.
    if [[ ${PROFILES:-3} == 2 ]]; then
      echo '{"type":"aa{sv}","data":[{"Profile":{"type":"s","data":"power-saver"}},{"Profile":{"type":"s","data":"balanced"}}]}'
    else
      echo '{"type":"aa{sv}","data":[{"Profile":{"type":"s","data":"power-saver"}},{"Profile":{"type":"s","data":"balanced"}},{"Profile":{"type":"s","data":"performance"}}]}'
    fi ;;
  *get-property*' ActiveProfile') printf '{"type":"s","data":"%s"}\n' "$(cat "$ACTIVE")" ;;
  *set-property*) echo "${*: -1}" >"$ACTIVE"; echo "set ${*: -1}" >>"$CALLS" ;;
esac
EOF
  chmod +x "$SCRATCH/bin/busctl"
  export PATH="$SCRATCH/bin:$PATH"
  profile="$REPO_ROOT/src/cli/bin/nova-power-profile"
  chosen="$XDG_RUNTIME_DIR/nova/power-profile"
}

teardown() { teardown_scratch; }

@test "plugged in: always performance, whatever was chosen on battery" {
  write_file "$chosen" $'power-saver\n'
  run "$profile" restore
  [ "$status" -eq 0 ]
  [ "$(cat "$ACTIVE")" = performance ]
}

# power-profiles-daemon offers performance only with a driver for it: a
# platform profile, or a CPU driver it can set (intel_pstate, amd-pstate-epp).
# With acpi-cpufreq alone, or in a virtual machine, it has the other two.
@test "plugged in where there is no performance: balanced, not the last unplug's power-saver" {
  export PROFILES=2 ON_BATTERY=1
  "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
  ON_BATTERY=0 "$profile" restore
  [ "$(cat "$ACTIVE")" = balanced ]
}

@test "plugged in: nothing to choose, and nothing kept for the battery" {
  run "$profile" list --active-state
  [ "$status" -eq 1 ]
  [[ $output == *"always full power"* ]]
  run "$profile" set balanced
  [ "$status" -eq 1 ]
  [[ $output == *"starts in power-saver"* ]]
  [ ! -e "$chosen" ]
  [ "$(cat "$ACTIVE")" = balanced ]
  [ ! -s "$CALLS" ]
}

@test "on battery: a mode chosen lasts until the next plug-in" {
  export ON_BATTERY=1
  run "$profile" list --active-state
  [ "$output" = $'power-saver\t0\nbalanced\t1\nperformance\t0' ]
  "$profile" set performance
  [ "$(cat "$ACTIVE")" = performance ]
  # The shell starting again on battery keeps it.
  echo balanced >"$ACTIVE"
  "$profile" restore
  [ "$(cat "$ACTIVE")" = performance ]
  # A plug-in ends it, and the next unplug starts in power-saver.
  ON_BATTERY=0 "$profile" restore
  [ "$(cat "$ACTIVE")" = performance ]
  [ ! -e "$chosen" ]
  "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
}

@test "on battery with no mode chosen: power-saver, whatever was active" {
  export ON_BATTERY=1
  echo performance >"$ACTIVE"
  "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
}

@test "on battery, a chosen mode power-profiles-daemon no longer offers: power-saver" {
  export ON_BATTERY=1
  write_file "$chosen" $'turbo\n'
  "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
}

@test "a mode power-profiles-daemon does not offer is refused" {
  export ON_BATTERY=1
  run "$profile" set turbo
  [ "$status" -eq 1 ]
  [ ! -e "$chosen" ]
}

@test "where Nova's power policy runs, its word: a USB-C charger under the battery's" {
  # UPower says plugged in; the policy says battery.
  echo battery >"$NOVA_POWER_SOURCE"
  run "$profile" list --active-state
  [ "$status" -eq 0 ]
  [ "$output" = $'power-saver\t0\nbalanced\t1\nperformance\t0' ]
  "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
  "$profile" set balanced
  [ "$(cat "$chosen")" = balanced ]
  # The slim-tip adapter: the policy's plugged in, though UPower said battery.
  echo ac >"$NOVA_POWER_SOURCE"
  ON_BATTERY=1 "$profile" restore
  [ "$(cat "$ACTIVE")" = performance ]
  [ ! -e "$chosen" ]
  # Anything else in the file is no word, and UPower's holds.
  echo banana >"$NOVA_POWER_SOURCE"
  ON_BATTERY=1 "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
}
