#!/usr/bin/env bats

# nova-power-profile against a busctl that plays power-profiles-daemon and
# UPower: each power source has its own mode. Plugged in it is performance
# unless another is chosen, and that choice is kept for every plug-in after;
# on battery it starts in power-saver, with a mode chosen there kept only
# until the next plug-in. A computer without a battery is always at full
# power, with nothing to choose.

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
  # A laptop's battery (nova-hw-battery's word), unless a test takes it out.
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  write_file "$NOVA_POWER_SUPPLY/BAT0/type" Battery
  # The plugged-in choice is kept in the state directory: the scratch's.
  export HOME="$SCRATCH/home"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  profile="$REPO_ROOT/src/cli/bin/nova-power-profile"
  chosen="$XDG_RUNTIME_DIR/nova/power-profile"
  chosen_ac="$HOME/.local/state/nova/power-profile-plugged-in"
}

teardown() { teardown_scratch; }

@test "plugged in, with nothing chosen: performance, whatever was chosen on battery" {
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

@test "plugged in: the modes are on offer, and one chosen is the plugged-in one, not the battery's" {
  run "$profile" list --active-state
  [ "$status" -eq 0 ]
  [ "$output" = $'power-saver\t0\nbalanced\t1\nperformance\t0' ]
  "$profile" set power-saver
  [ "$(cat "$ACTIVE")" = power-saver ]
  [ "$(cat "$chosen_ac")" = power-saver ]
  [ ! -e "$chosen" ]
}

@test "each power source remembers its own mode, and a plug or an unplug switches between them" {
  # Plugged in, balanced chosen.
  "$profile" set balanced
  # Unplugged: the battery's power-saver, not the plugged-in choice.
  ON_BATTERY=1 "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
  # Plugged in again: balanced is back.
  "$profile" restore
  [ "$(cat "$ACTIVE")" = balanced ]
  # Kept across a restart: the runtime directory is gone, the choice is not.
  rm -rf "$XDG_RUNTIME_DIR"
  echo performance >"$ACTIVE"
  "$profile" restore
  [ "$(cat "$ACTIVE")" = balanced ]
  # On battery, performance chosen for a job: it holds while on battery...
  ON_BATTERY=1 "$profile" restore
  ON_BATTERY=1 "$profile" set performance
  [ "$(cat "$ACTIVE")" = performance ]
  [ "$(cat "$chosen_ac")" = balanced ]
  # ...gives way to the plugged-in choice at a plug-in...
  "$profile" restore
  [ "$(cat "$ACTIVE")" = balanced ]
  # ...and is gone at the next unplug, which starts in power-saver (fact 52).
  ON_BATTERY=1 "$profile" restore
  [ "$(cat "$ACTIVE")" = power-saver ]
}

@test "a plugged-in choice power-profiles-daemon no longer offers: full power" {
  write_file "$chosen_ac" $'turbo\n'
  "$profile" restore
  [ "$(cat "$ACTIVE")" = performance ]
}

@test "no battery: always full power, and nothing to choose" {
  rm -rf "$NOVA_POWER_SUPPLY/BAT0"
  # A wireless mouse's battery is not the computer's.
  write_file "$NOVA_POWER_SUPPLY/hidpp_battery_0/type" Battery
  write_file "$NOVA_POWER_SUPPLY/hidpp_battery_0/scope" Device
  write_file "$chosen_ac" $'power-saver\n'
  run "$profile" list --active-state
  [ "$status" -eq 1 ]
  [[ $output == *"no battery"* ]]
  run "$profile" set power-saver
  [ "$status" -eq 1 ]
  [ "$(cat "$ACTIVE")" = balanced ]
  "$profile" restore
  [ "$(cat "$ACTIVE")" = performance ]
  # Without performance on offer, balanced.
  echo power-saver >"$ACTIVE"
  PROFILES=2 "$profile" restore
  [ "$(cat "$ACTIVE")" = balanced ]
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
  [ ! -e "$chosen_ac" ]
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
