#!/usr/bin/env bats

# Sleep before the battery runs out: the notice, and root's half, which
# asks UPower itself.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/stub" <<'EOT'
#!/bin/bash
echo "${0##*/} $*" >>"$SCRATCH/calls"
case "${0##*/} $*" in
  nova-hibernation-available*) exit "${CANNOT:-0}" ;;
  nova-notification-send*) echo 7 ;;
  pkexec*) exit "${REFUSED:-0}" ;;
  busctl*Percentage) printf 'u %s\nd %s\n' "$STATE" "$PERCENT" ;;
  systemctl\ hibernate*) exit "${CANNOT:-0}" ;;
  systemctl*is-failed*) exit "${WORKED:-1}" ;;
esac
EOT
  chmod +x "$SCRATCH/bin/stub"
  for name in nova-hibernation-available nova-notification-send busctl systemctl pkexec sleep; do ln -s stub "$SCRATCH/bin/$name"; done
  # UPower's words: 2 is discharging, 1 charging.
  export PATH="$SCRATCH/bin:$PATH" PERCENT=3 STATE=2
  # Root's half sets its own PATH; the stubs go before it.
  sed 's|^export PATH=|&'"$SCRATCH/bin"':|' "$REPO_ROOT/data/battery/nova-battery-critical-apply" >"$SCRATCH/apply"
}

teardown() { teardown_scratch; }

critical="$REPO_ROOT/src/cli/bin/nova-battery-critical"
slept() { grep -oE '^systemctl (hibernate|suspend).*' "$SCRATCH/calls" || true; }

@test "the notice says what comes, and how to stop it" {
  [ "$("$critical" soon 30)" = 7 ]
  grep -q 'Battery nearly empty Hibernating in 30 seconds. Plug in the charger to stop it. -t 30000' "$SCRATCH/calls"
  CANNOT=1 "$critical" soon 30
  grep -q 'Battery nearly empty Sleeping in 30 seconds.' "$SCRATCH/calls"
}

@test "one notice takes the place of the one before, and goes with the charger in" {
  "$critical" soon 10 7
  grep -q '^nova-notification-send -p -r 7 ' "$SCRATCH/calls"
  "$critical" over 7
  grep -q '^busctl .* CloseNotification u 7$' "$SCRATCH/calls"
}

@test "then root's half is asked, through polkit" {
  "$critical" now
  [ "$(cat "$SCRATCH/calls")" = "pkexec /usr/lib/nova/nova-battery-critical-apply" ]
}

@test "a computer that will not sleep says so, and what to do" {
  REFUSED=1 run "$critical" now 7
  [ "$status" -eq 1 ]
  grep -q '^nova-notification-send -p -r 7 .*-u critical .*save your work now' "$SCRATCH/calls"
}

@test "nearly empty: it hibernates past what holds sleep off, or else sleeps" {
  bash "$SCRATCH/apply"
  [ "$(slept)" = "systemctl hibernate --check-inhibitors=no" ]
  CANNOT=1 bash "$SCRATCH/apply"
  [ "$(slept | tail -n 1)" = "systemctl suspend --check-inhibitors=no" ]
}

@test "a hibernation that began and failed ends in sleep" {
  WORKED=0 bash "$SCRATCH/apply"
  [ "$(slept)" = $'systemctl hibernate --check-inhibitors=no\nsystemctl suspend --check-inhibitors=no' ]
}

@test "whoever asks, it does nothing with charge left, or with a charger in" {
  PERCENT=6.2 bash "$SCRATCH/apply"
  PERCENT=100 bash "$SCRATCH/apply"
  STATE=1 bash "$SCRATCH/apply"
  STATE='' PERCENT='' bash "$SCRATCH/apply"
  [ -z "$(slept)" ]
}
