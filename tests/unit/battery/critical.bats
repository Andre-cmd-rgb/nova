#!/usr/bin/env bats

# Sleep before the battery runs out: the notice, and root's half, which
# reads the battery itself.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/stub" <<'EOT'
#!/bin/bash
echo "${0##*/} $*" >>"$SCRATCH/calls"
case ${0##*/} in
  nova-hibernation-available) exit "${CANNOT:-0}" ;;
  nova-battery) printf 'percentage\t%s%%\nstate\t%s\n' "$PERCENT" "$STATE" ;;
  systemctl) [[ $1 != hibernate ]] || exit "${CANNOT:-0}" ;;
esac
EOT
  chmod +x "$SCRATCH/bin/stub"
  for name in nova-hibernation-available nova-notification-send nova-battery systemctl pkexec; do ln -s stub "$SCRATCH/bin/$name"; done
  export PATH="$SCRATCH/bin:$PATH" PERCENT=3 STATE=discharging
  # Root's half sets its own PATH; the stubs go before it.
  sed 's|^export PATH=|&'"$SCRATCH/bin"':|' "$REPO_ROOT/data/battery/nova-battery-critical-apply" >"$SCRATCH/apply"
}

teardown() { teardown_scratch; }

critical="$REPO_ROOT/src/cli/bin/nova-battery-critical"
slept() { grep '^systemctl' "$SCRATCH/calls" || true; }

@test "the notice says what comes, and how to stop it" {
  "$critical" soon 30
  grep -q 'Battery nearly empty Hibernating in 30 seconds. Plug in the charger to stop it. -t 30000' "$SCRATCH/calls"
  CANNOT=1 "$critical" soon 30
  grep -q 'Battery nearly empty Sleeping in 30 seconds.' "$SCRATCH/calls"
}

@test "then root's half is asked, through polkit" {
  "$critical" now
  [ "$(cat "$SCRATCH/calls")" = "pkexec /usr/lib/nova/nova-battery-critical-apply" ]
}

@test "nearly empty: it hibernates past what holds sleep off, or else sleeps" {
  bash "$SCRATCH/apply"
  [ "$(slept)" = "systemctl hibernate --check-inhibitors=no" ]
  CANNOT=1 bash "$SCRATCH/apply"
  [ "$(slept | tail -n 1)" = "systemctl suspend --check-inhibitors=no" ]
}

@test "whoever asks, it does nothing with charge left, or with a charger in" {
  PERCENT=6 bash "$SCRATCH/apply"
  PERCENT=100 bash "$SCRATCH/apply"
  STATE=charging bash "$SCRATCH/apply"
  STATE='' PERCENT='' bash "$SCRATCH/apply"
  [ -z "$(slept)" ]
}
