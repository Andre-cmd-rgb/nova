#!/usr/bin/env bats

# nova-system-sleep-lock against a stubbed shell: a lock that is up in time,
# one that is slow (the screens go off while it is waited for), one that is
# not up before logind suspends anyway (the screens stay off after the wake
# until it is), and the wake side of that.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" XDG_RUNTIME_DIR="$SCRATCH/run" POLLS="$SCRATCH/polls"
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  : >"$POLLS"
  # The lock is secure from the SECURE_AFTER'th status call on; asked for,
  # it says ok, as a shell that knows `lock now` does.
  stub nova-shell 'if [[ $1 == lock && $2 == status ]]; then
      echo x >>"$POLLS"
      if (( $(wc -l <"$POLLS") > ${SECURE_AFTER:-0} )); then echo "{\"secure\":true}"; else echo "{\"requested\":true}"; fi
    elif [[ $1 == lock ]]; then echo ok
    fi'
  stub nova-brightness-display
  stub nova-notification-send
  stub nova-hyprland-monitor-clamshell
  stub busctl 'echo "t 45000000"'
  export PATH="$SCRATCH/bin:$PATH"
  lock="$REPO_ROOT/src/cli/bin/nova-system-sleep-lock"
  marker="$XDG_RUNTIME_DIR/nova/sleep-unsecured"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "a lock up in time: nothing turned off, nothing left behind" {
  run "$lock" 3000
  [ "$status" -eq 0 ]
  fails grep -q nova-brightness-display "$CALLS"
  [ ! -e "$marker" ]
}

# The lock is asked for without the half second it otherwise gives the
# screens to settle where they have (`lock now`), and `lock lock` only of a
# shell from before that, which an update leaves running for a while.
@test "the lock is asked for at once, and the old way only of a shell that does not know it" {
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -m1 '^nova-shell' "$CALLS")" = 'nova-shell lock now' ]
  fails grep -qx 'nova-shell lock lock' "$CALLS"
  : >"$CALLS"
  stub nova-shell 'case $1:$2 in
      lock:status) echo "{\"secure\":true}" ;;
      lock:lock) echo ok ;;
      *) echo "no function now" >&2; exit 1 ;;
    esac'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^nova-shell lock (now|lock)' "$CALLS" | paste -sd,)" = 'nova-shell lock now,nova-shell lock lock' ]
}

# The two asks share a second: a shell slow to turn `lock now` down leaves
# `lock lock` what is left of it, not a second of its own.
@test "the old way gets what is left of the second, not one more" {
  stub nova-shell 'case $1:$2 in
      lock:status) echo "{\"secure\":true}" ;;
      lock:lock) echo "timeout $NOVA_SHELL_IPC_TIMEOUT" >>"$CALLS"; echo ok ;;
      *) sleep 0.6; exit 1 ;;
    esac'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  local given
  given=$(sed -n 's/^timeout 0\.\([0-9]*\)$/\1/p' "$CALLS")
  [[ -n $given ]] && ((10#$given <= 400))
}

# The clamshell's check asks Hyprland, which can stall as the lid moves: the
# lock is watched while it runs, not after. The check here lasts until the
# lock is first looked at, or nearly its 0.4 s, and says when it ends.
@test "the lock is watched while the clamshell's check runs, not after it" {
  stub nova-hyprland-monitor-clamshell 'for _ in {1..35}; do [[ -s $POLLS ]] && break; sleep 0.01; done
    echo clamshell-done >>"$CALLS"'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -m1 -E '^(nova-shell lock status|clamshell-done)' "$CALLS")" = 'nova-shell lock status' ]
}

@test "logind's shipped window gives a slow lock 36 seconds" {
  grep -qx 'InhibitDelayMaxSec=45' "$REPO_ROOT/data/systemd/logind.conf.d/10-nova.conf"
  # The budget is logind's window less a fifth: asked with no lock coming,
  # the script would wait it out, so it is read from the code instead.
  grep -qx 'budget_max_ms=36000' "$lock"
}

@test "a slow lock: the screens go off while it is waited for, and come back on it" {
  # About 2.5 seconds of polling before it is secure.
  SECURE_AFTER=25 run "$lock" 6000
  [ "$status" -eq 0 ]
  grep -qx 'nova-brightness-display off' "$CALLS"
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
  [ ! -e "$marker" ]
}

@test "no lock before logind suspends: the screens stay off, and the wake is told" {
  SECURE_AFTER=100000 run "$lock" 2500
  [ "$status" -eq 1 ]
  [[ $output == *"suspending without a secure lock"* ]]
  [ -e "$marker" ]
  grep -qx 'nova-brightness-display off' "$CALLS"
  fails grep -qx 'nova-brightness-display on' "$CALLS"
  grep -q '^nova-notification-send .*Screen did not lock before suspend' "$CALLS"
}

@test "woken after that: the screens stay off until the lock is up, then come on" {
  mkdir -p "${marker%/*}"
  : >"$marker"
  SECURE_AFTER=5 run "$lock" --resumed
  [ "$status" -eq 0 ]
  [ ! -e "$marker" ]
  # Off from the first poll, on only once secure.
  [ "$(grep -m1 -n 'nova-brightness-display' "$CALLS" | cut -d: -f2)" = 'nova-brightness-display off' ]
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
  [ "$(wc -l <"$POLLS")" -eq 6 ]
}

@test "woken after a suspend that was locked: nothing to do" {
  run "$lock" --resumed
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

@test "the wake side runs once at a time" {
  mkdir -p "${marker%/*}"
  : >"$marker"
  # Two at once: the second finds the first holding it.
  SECURE_AFTER=30 "$lock" --resumed &
  local first=$!
  sleep 0.5
  run "$lock" --resumed
  [ "$status" -eq 0 ]
  wait "$first"
  [ "$(grep -c 'nova-brightness-display on' "$CALLS")" -eq 1 ]
}

@test "the budget: logind's window less a fifth, and at least a second; its default unread" {
  export SECURE_AFTER=100000
  # Each run waits its budget out, so they run side by side.
  budget() { # name busctl-body [argument]
    mkdir -p "$SCRATCH/$1"
    printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/$1/busctl"
    chmod +x "$SCRATCH/$1/busctl"
    PATH="$SCRATCH/$1:$PATH" "$lock" ${3:+"$3"} 2>"$SCRATCH/$1/said" &
  }
  budget short 'echo "t 1500000"'
  budget too-long 'echo "t 1500000"' 99999
  budget not-a-number 'echo "t 1500000"' soon
  budget long 'echo "t 6000000"'
  budget unread 'exit 1'
  budget zero 'echo "t 0"'
  wait || true
  for case in short:500 too-long:500 not-a-number:500 long:4800 unread:4000 zero:4000; do
    grep -q "within ${case#*:}ms" "$SCRATCH/${case%:*}/said" || { echo "$case: $(cat "$SCRATCH/${case%:*}/said")"; false; }
  done
}

@test "no lock screen configured: given up at once, and the wake told" {
  stub nova-shell 'if [[ $1 == lock && ($2 == now || $2 == lock) ]]; then echo missing-pam; fi'
  SECONDS=0
  run "$lock" 30000
  [ "$status" -eq 1 ]
  [[ $output == *"(no lock screen is configured)"* ]]
  ((SECONDS < 5))
  [ -e "$marker" ]
}

@test "a lock turned down is asked again; one on its way is not" {
  # Turned down at the first status, on its way at the second, secure after.
  stub nova-shell 'if [[ $1 == lock && $2 == status ]]; then
      echo x >>"$POLLS"
      case $(wc -l <"$POLLS") in
        1) echo "{\"secure\":false,\"requested\":false}" ;;
        2) echo "{\"requested\":true}" ;;
        *) echo "{\"secure\":true}" ;;
      esac
    elif [[ $1 == lock ]]; then echo ok
    fi'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^nova-shell lock (now|lock|status)' "$CALLS" | paste -sd,)" = \
    "nova-shell lock now,nova-shell lock status,nova-shell lock now,nova-shell lock status,nova-shell lock status" ]
}
