#!/usr/bin/env bats

# The hibernate before a battery that runs out early. nova-battery-critical
# is the shell's half: a notice it is coming, then the root unit started.
# nova-battery-critical-apply is root's half, which the unit runs: it reads
# the batteries itself and hibernates past any lock, or shuts down where the
# computer cannot hibernate at all. Nothing is asked of this machine's own
# systemd, logind or batteries: systemctl, nova-hibernation-available and the
# notification are stubs, and the batteries a folder of the scratch's.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/bin/bash\necho "systemctl $*" >>"$SCRATCH/calls"\n' >"$SCRATCH/bin/systemctl"
  # logind's answer, as nova-hibernation-available --supported gives it: 0
  # can, 1 cannot, 3 no answer.
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/bin/bash\necho "nova-hibernation-available $*" >>"$SCRATCH/asked"\nexit "$(cat "$SCRATCH/can" 2>/dev/null || echo 0)"\n' >"$SCRATCH/bin/nova-hibernation-available"
  # shellcheck disable=SC2016 # expanded when the stub runs
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"$SCRATCH/notices"\n' >"$SCRATCH/bin/nova-notification-send"
  chmod +x "$SCRATCH/bin/"*
  export PATH="$SCRATCH/bin:$PATH"
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  mkdir -p "$NOVA_POWER_SUPPLY/AC"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
}

teardown() { teardown_scratch; }

critical="$REPO_ROOT/src/cli/bin/nova-battery-critical"
apply="$REPO_ROOT/data/battery/nova-battery-critical-apply"

battery() { # name status capacity [energy_now energy_full]
  local bat=$NOVA_POWER_SUPPLY/$1
  mkdir -p "$bat"
  echo Battery >"$bat/type"
  echo "$2" >"$bat/status"
  echo "$3" >"$bat/capacity"
  if (($# == 5)); then
    echo "$4" >"$bat/energy_now"
    echo "$5" >"$bat/energy_full"
  fi
}

calls() { cat "$SCRATCH/calls" 2>/dev/null || true; }

# ------------------------------------------------------------ the shell's half

@test "now starts the root unit, and waits for nothing" {
  run "$critical" now
  [ "$status" -eq 0 ]
  [ "$(calls)" = "systemctl start --no-block nova-battery-critical.service" ]
}

@test "soon says what is coming, for as long as it waits, and does nothing yet" {
  run "$critical" soon 20
  [ "$status" -eq 0 ]
  [ -z "$(calls)" ]
  [[ $(cat "$SCRATCH/notices") == *"Battery nearly empty Hibernating in 20 seconds. Plug in the charger to stop it. -t 20000" ]]
  # Where the computer cannot hibernate at all, it says so; with no answer
  # from logind, the root half tries to hibernate, and so it says that.
  echo 1 >"$SCRATCH/can"
  "$critical" soon 20
  [[ $(tail -n 1 "$SCRATCH/notices") == *"Shutting down in 20 seconds."* ]]
  echo 3 >"$SCRATCH/can"
  "$critical" soon 20
  [[ $(tail -n 1 "$SCRATCH/notices") == *"Hibernating in 20 seconds."* ]]
}

@test "the shell's half refuses anything else, a threshold above all" {
  for args in "" "now 30" "soon" "soon x" "soon 20 30" "hibernate"; do
    # shellcheck disable=SC2086 # the words, as a caller would give them
    run "$critical" $args
    [ "$status" -eq 2 ]
  done
  [ -z "$(calls)" ]
}

# ------------------------------------------------------------- root's half

@test "a battery discharging at the cap or below: it hibernates, past any lock" {
  battery BAT0 Discharging 12
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$(calls)" = "systemctl hibernate --check-inhibitors=no" ]
  [[ $output == "The battery is at 12% and running out: hibernating, past any program holding sleep off." ]]
  [ "$(cat "$SCRATCH/asked")" = "nova-hibernation-available --supported" ]
  rm "$SCRATCH/calls"
  echo 25 >"$NOVA_POWER_SUPPLY/BAT0/capacity"
  "$apply"
  [ "$(calls)" = "systemctl hibernate --check-inhibitors=no" ]
}

@test "logind with no answer: it still tries to hibernate" {
  battery BAT0 Discharging 12
  echo 3 >"$SCRATCH/can"
  "$apply"
  [ "$(calls)" = "systemctl hibernate --check-inhibitors=no" ]
}

@test "where the computer cannot hibernate at all, it shuts down, and says why" {
  battery BAT0 Discharging 12
  echo 1 >"$SCRATCH/can"
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$(calls)" = "systemctl poweroff --check-inhibitors=no" ]
  [[ $output == *"this computer cannot hibernate: shutting down." ]]
}

@test "it checks the battery itself: above the cap, charging, held, or none, it does nothing" {
  battery BAT0 Discharging 26
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == "The battery is at 26%, above 25%: not hibernating." ]]
  for state in Charging "Not charging" Full Unknown; do
    echo 10 >"$NOVA_POWER_SUPPLY/BAT0/capacity"
    echo "$state" >"$NOVA_POWER_SUPPLY/BAT0/status"
    run "$apply"
    [ "$status" -eq 0 ]
    [[ $output == "The battery is at 10% and not discharging: not hibernating." ]]
  done
  rm -r "$NOVA_POWER_SUPPLY/BAT0"
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == "No battery to read: not hibernating." ]]
  [ -z "$(calls)" ]
  [ ! -e "$SCRATCH/asked" ]
}

@test "it takes nothing from whoever started it" {
  battery BAT0 Discharging 40
  # No argument, and no environment but its seams, changes what it does.
  run "$apply" 50
  [[ $output == *"above 25%"* ]]
  CAP=50 run "$apply"
  [[ $output == *"above 25%"* ]]
  [ -z "$(calls)" ]
}

@test "a mouse's battery, or one out of its bay, is not the computer's" {
  battery BAT0 Discharging 60
  battery hidpp_battery_0 Discharging 5
  echo Device >"$NOVA_POWER_SUPPLY/hidpp_battery_0/scope"
  battery BAT1 Discharging 3
  echo 0 >"$NOVA_POWER_SUPPLY/BAT1/present"
  run "$apply"
  [[ $output == *"at 60%, above 25%"* ]]
  [ -z "$(calls)" ]
}

@test "two batteries count together, by their energy, as UPower counts them" {
  # 4 Wh of 23 and 2 Wh of 23: 13% together, though one reads 17%.
  battery BAT0 "Not charging" 17 4000000 23000000
  battery BAT1 Discharging 8 2000000 23000000
  run "$apply"
  [[ $output == "The battery is at 13% and running out: hibernating"* ]]
  # The one inside nearly full, the other empty: 52%, nothing to do.
  battery BAT0 "Not charging" 100 23000000 23000000
  battery BAT1 Discharging 4 1000000 23000000
  run "$apply"
  [[ $output == *"at 52%, above 25%"* ]]
}

# The cap is Battery Life's EMPTY_MAX: what it learns never asks for a
# hibernate the root half refuses.
@test "the root half's cap is the most Battery Life learns" {
  local cap learned
  cap=$(sed -n 's/^CAP=\([0-9]*\)$/\1/p' "$apply")
  learned=$(sed -n 's/^EMPTY_MAX=\([0-9]*\)$/\1/p' "$REPO_ROOT/src/shell/plugins/batterylife/bin/batterylife")
  [ -n "$cap" ]
  [ "$cap" = "$learned" ]
}

# The polkit rule lets the person at the computer start the one unit, and
# nothing else (the rule itself is run in tests/qml/polkit-rules-test.qml).
@test "the unit runs the root half, and the rule names that unit alone" {
  local unit="$REPO_ROOT/data/battery/nova-battery-critical.service" rules="$REPO_ROOT/data/battery/50-nova-battery-critical.rules"
  grep -qx 'ExecStart=/usr/lib/nova/nova-battery-critical-apply' "$unit"
  grep -qx 'Type=oneshot' "$unit"
  [ "$(grep -c 'action.lookup("unit") == "nova-battery-critical.service"' "$rules")" -eq 1 ]
  grep -q 'install -Dm755 data/battery/nova-battery-critical-apply $(DESTDIR)$(NOVA_LIB)/nova-battery-critical-apply' "$REPO_ROOT/data/battery/install.mk"
  grep -q 'data/battery/50-nova-battery-critical.rules $(DESTDIR)$(PREFIX)/share/polkit-1/rules.d/50-nova-battery-critical.rules' "$REPO_ROOT/data/battery/install.mk"
  grep -q 'data/battery/nova-battery-critical.service $(DESTDIR)$(SYSTEMD_SYSTEM)/nova-battery-critical.service' "$REPO_ROOT/data/battery/install.mk"
}
