#!/usr/bin/env bats

# `nova sleep report` (nova-sleep-report) reading what nova-sleep, the
# system-sleep hook, wrote of a made-up night, beside the kernel's, logind's
# and the lock's lines, as `journalctl -o export` gives them: each sleep in
# plain words, and its options. How it reads each line, makes them into
# sleeps and words them, its Rust tests (cargo test) try one by one.

load ../test_helper
load fake-computer

# The report is built once for these, as `cargo test` builds only its tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-sleep)
  fi
}

setup() {
  setup_scratch
  REPORT=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-sleep-report
  [[ -x $REPORT ]] || needs "cargo, to build nova-sleep-report"
  fake_computer
  # Times as UTC, whatever the computer running the tests is set to.
  export TZ=UTC
  # 2026-12-02, a Wednesday, 23:00 UTC.
  T=1796252400000000
}

teardown() { teardown_scratch; }

# The clock the hook's entries are stamped with as they reach the journal
# (fake-computer.bash's stand-in for it).
at() { echo "$1" >"$SCRATCH/now"; }

# An entry of the journal's export format at <µs>, its fields as name=value.
entry() { # µs field...
  local at=$1 field
  shift
  {
    echo "__REALTIME_TIMESTAMP=$at"
    echo "_BOOT_ID=b1"
    for field in "$@"; do echo "$field"; done
    echo
  } >>"$JOURNAL"
}

kernel() { entry "$1" _TRANSPORT=kernel PRIORITY=6 "_SOURCE_MONOTONIC_TIMESTAMP=$2" "MESSAGE=$3"; }
logind() { entry "$1" SYSLOG_IDENTIFIER=systemd-logind _UID=0 PRIORITY=6 "MESSAGE=$2"; }

# A note of the lock's as the shell logs it: coloured, so that the export
# format gives its MESSAGE as a length and the bytes.
lock_note() { # µs iso event
  local message length bytes='' i
  message=$(printf '\e[34m INFO\e[0m qml: nova lock %s %s' "$2" "$3")
  length=$(LC_ALL=C; echo "${#message}")
  for i in 0 1 2 3 4 5 6 7; do printf -v bytes '%s\\x%02x' "$bytes" $(((length >> (8 * i)) & 255)); done
  {
    echo "__REALTIME_TIMESTAMP=$1"
    echo "_BOOT_ID=b1"
    echo "SYSLOG_IDENTIFIER=nova-shell"
    echo MESSAGE
    printf "$bytes"
    printf '%s\n' "$message"
    echo
  } >>"$JOURNAL"
}

# The night: the lid shut at 23:00, the lock secure 0.3 s after, the hook
# before the sleep at 0.9 s; an hour suspended, 95% of it in S0ix, the
# battery from 80 to 79.5 Wh, woken by the firmware as the lid opened; the
# fingerprint reader listening 1.4 s after the hook saw the wake.
night() {
  local wake=$((T + 3600000000))
  logind "$T" "Lid closed."
  lock_note $((T + 100000)) 2026-12-02T23:00:00.100Z lock-requested
  lock_note $((T + 300000)) 2026-12-02T23:00:00.300Z secure=true
  logind $((T + 400000)) "Suspending, then hibernating..."
  at $((T + 900000))
  SYSTEMD_SLEEP_ACTION=suspend "$hook" pre suspend-then-hibernate
  kernel $((T + 950000)) 5000000000 "PM: suspend entry (s2idle)"
  # The hour asleep.
  put "$NOVA_SYS/class/power_supply/BAT0/energy_now" 79500000
  put "$NOVA_SYS/class/power_supply/BAT0/capacity" 88
  put "$NOVA_SYS/devices/system/cpu/cpuidle/low_power_idle_system_residency_us" $((1000 + 3420000000))
  put "$NOVA_SYS/firmware/acpi/interrupts/sci" '    5004'
  put "$NOVA_SYS/power/pm_wakeup_irq" 9
  put "$NOVA_SYS/class/wakeup/wakeup34/event_count" 8
  kernel "$wake" 5000400000 "PM: suspend-to-idle"
  kernel "$wake" 5000410000 "PM: Triggering wakeup from IRQ 9"
  kernel "$wake" 5000420000 "PM: resume from suspend-to-idle"
  kernel $((wake + 600000)) 5001000000 "PM: suspend exit"
  logind $((wake + 500000)) "Lid opened."
  at $((wake + 1000000))
  SYSTEMD_SLEEP_ACTION=suspend "$hook" post suspend-then-hibernate
  lock_note $((wake + 2400000)) 2026-12-03T00:00:02.400Z fingerprint-listening
}

@test "a night the hook wrote down, in plain words: when, how deep, the battery, what woke it" {
  night
  run "$REPORT" --from "$JOURNAL"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Wed 2 Dec 23:00 to Thu 3 Dec 00:00, 1 h 0 min, on battery" ]]
  [[ $output == *"went to sleep  0.90 s after the lid shut; locked 0.30 s after it"* ]]
  [[ $output == *"asleep         1 h 0 min suspended, in deep sleep (S0ix) 95% of it"* ]]
  [[ $output == *"battery        89% to 88%"*"(0.50 W)"* ]]
  [[ $output == *"woke           the lid opening"*"the fingerprint reader listened 1.4 s after"* ]]
  [[ $output == *"could not wake "*"the keyboard"*"(the lid was shut)"* ]]
  [[ $output != *"likely why"* ]]
  # What the hook turned off is on again.
  [ "$(cat "$NOVA_SYS/bus/serio/devices/serio0/power/wakeup")" = enabled ]
}

@test "a night that missed its deep sleep, with an NVIDIA card that may not sleep: the likely why" {
  night
  # The same night, with the S0ix counter that hardly moved.
  sed -i "s/^NOVA_SLEEP_S0IX_US=$((1000 + 3420000000))\$/NOVA_SLEEP_S0IX_US=2000/" "$JOURNAL"
  grep -q '^NOVA_SLEEP_S0IX_US=2000$' "$JOURNAL"
  run "$REPORT" --from "$JOURNAL"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"deep sleep (S0ix) 0% of it"* || $output == *"no deep sleep"* || $output == *"never in deep sleep"* ]]
  [[ $output == *"likely why"*"NVIDIA"* ]]
}

@test "only the file's last days: a sleep older than --days before its last entry is left out" {
  night
  logind $((T + 10 * 86400000000)) "Lid closed."
  run "$REPORT" --from "$JOURNAL" --days 3
  [ "$status" -eq 0 ]
  [ "$output" = "No sleep in the file's last 3 days." ]
  run "$REPORT" --from "$JOURNAL" --days 30
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Wed 2 Dec 23:00 to Thu 3 Dec 00:00"* ]]
}

@test "a file with no sleep in it, an empty one, and one that is not there" {
  logind "$T" "Lid closed."
  kernel "$T" 1 "PM: hibernation: Registered nosave memory"
  run "$REPORT" --from "$JOURNAL"
  [ "$status" -eq 0 ]
  [ "$output" = "No sleep in the file's last 7 days." ]
  : >"$SCRATCH/empty"
  run "$REPORT" --from "$SCRATCH/empty" --days 1
  [ "$status" -eq 0 ]
  [ "$output" = "No sleep in the file's last day." ]
  run "$REPORT" --from "$SCRATCH/nothing"
  [ "$status" -eq 1 ]
  [[ $output == "nova-sleep-report: $SCRATCH/nothing: "* ]]
}

@test "its help, and options it does not know or cannot use" {
  run "$REPORT" --help
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Usage: nova-sleep-report [--days <n>] [--from <file>]" ]]
  run "$REPORT" --days 0
  [ "$status" -eq 2 ]
  [[ ${lines[0]} == *"--days wants a number of days from 1 to 3650, not \"0\""* ]]
  run "$REPORT" --days
  [ "$status" -eq 2 ]
  run "$REPORT" --from
  [ "$status" -eq 2 ]
  run "$REPORT" --loud
  [ "$status" -eq 2 ]
  [[ ${lines[0]} == "nova-sleep-report: no option --loud" ]]
}
