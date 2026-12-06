#!/usr/bin/env bats

# nova-system-sleep-lock against a stubbed shell: a lock that is up in time,
# one that is slow (the screens go off while it is waited for), one that is
# not up before logind suspends anyway (the screens stay off after the wake
# until it is), and the wake side of that. The stub shell is today's, which
# writes the run's token to the secure file once the lock is secure, unless
# a test says otherwise (a shell from before that, one that has gone).

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" XDG_RUNTIME_DIR="$SCRATCH/run" POLLS="$SCRATCH/polls"
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  : >"$POLLS"
  # Asked for (`lock sleep <token>`), the lock is secure SECURE_IN seconds
  # later ("never": not at all), and the token is written then, as the shell
  # does; the status says so as well.
  stub nova-shell 'secure_file=$XDG_RUNTIME_DIR/nova/lock-secure
    case $1:$2 in
      lock:sleep | lock:resumed)
        echo "$3" >"$SCRATCH/token"
        if [[ ${SECURE_IN:-0} != never && ! -e $SCRATCH/shell ]]; then
          : >"$SCRATCH/shell"
          (exec >/dev/null 2>&1 </dev/null
           /usr/bin/sleep "${SECURE_IN:-0}"
           /usr/bin/mkdir -p "${secure_file%/*}"
           echo "$3" >"$secure_file.new" && /usr/bin/mv "$secure_file.new" "$secure_file") &
        fi
        echo ok ;;
      lock:status)
        echo x >>"$POLLS"
        if [[ -s $secure_file && $(<"$secure_file") == $(<"$SCRATCH/token") ]]; then echo "{\"secure\":true}"
        else echo "{\"requested\":true}"; fi ;;
      lock:*) echo ok ;;
    esac'
  stub nova-brightness-display
  stub nova-notification-send
  stub nova-hyprland-monitor-clamshell
  stub busctl 'echo "t 45000000"'
  export PATH="$SCRATCH/bin:$PATH"
  lock="$REPO_ROOT/src/cli/bin/nova-system-sleep-lock"
  marker="$XDG_RUNTIME_DIR/nova/sleep-unsecured"
}

teardown() {
  wait
  teardown_scratch
}

# The shell from before the secure file: it knows `lock now` and `lock lock`,
# not `lock sleep`, and the lock is secure from the SECURE_AFTER'th status
# call on.
old_shell() {
  stub nova-shell 'if [[ $1 == lock && $2 == status ]]; then
      echo x >>"$POLLS"
      if (( $(wc -l <"$POLLS") > ${SECURE_AFTER:-0} )); then echo "{\"secure\":true}"; else echo "{\"requested\":true}"; fi
    elif [[ $1 == lock && ($2 == now || $2 == lock) ]]; then echo ok
    else echo "Function not found." >&2; exit 1
    fi'
}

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

# The secure file is read with no process started: a lock secure within the
# first half second is never asked about over IPC, and no `sleep` runs. Until
# the shell writes it, the file is not there, which says nothing (each look
# would be a line in nova-sessiond's journal).
@test "a lock up in time is seen in the secure file, with no status asked and no sleep run" {
  stub sleep 'exec /usr/bin/sleep "$@"'
  SECURE_IN=0.2 run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -c '^nova-shell' "$CALLS")" -eq 1 ]
  [[ $(grep '^nova-shell' "$CALLS") =~ ^'nova-shell lock sleep '[0-9a-f]{16}$ ]]
  fails grep -q '^sleep' "$CALLS"
  [ ! -s "$POLLS" ]
  [ -z "$output" ]
}

# Nothing that starts a process or opens a file comes before the lock is
# asked for, as one that fails would end the script with the machine about
# to sleep unlocked. Here no file descriptor past the first ten opens, so the
# wait's pipe cannot be had: the lock is asked for first, and seen secure,
# `sleep` waiting instead; logind's window is asked after it.
@test "the wait's pipe not to be had: the lock is still asked for first, and seen secure" {
  stub sleep 'exec /usr/bin/sleep "$@"'
  SECURE_IN=0.2 run bash -c 'ulimit -n 10 && exec "$1"' _ "$lock"
  [ "$status" -eq 0 ]
  [ "$(grep -m1 -oE '^(nova-shell|busctl)' "$CALLS")" = nova-shell ]
  [[ $(grep -m1 '^nova-shell' "$CALLS") == 'nova-shell lock sleep '* ]]
  grep -qx 'sleep 0.02' "$CALLS"
  [ ! -s "$POLLS" ]
  [ ! -e "$marker" ]
}

# A token is the run's own: what an earlier run's lock wrote, or a shell
# that wrote another, is no lock for this one.
@test "a secure file left from another lock is not taken for this one" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  echo 0123456789abcdef >"$XDG_RUNTIME_DIR/nova/lock-secure"
  SECURE_IN=never run "$lock" 1500
  [ "$status" -eq 1 ]
  [[ $output == *"suspending without a secure lock"* ]]
  [ "$(<"$XDG_RUNTIME_DIR/nova/lock-secure")" = 0123456789abcdef ]
  # Two runs, two tokens.
  local first
  first=$(<"$SCRATCH/token")
  rm -f -- "$SCRATCH/shell" "$marker"
  SECURE_IN=0 run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(<"$SCRATCH/token")" != "$first" ]
}

# A shell that has gone, or started again, knows nothing of the lock asked
# for: the status, asked every half second, says so, and it is asked again.
@test "a shell that forgot the lock is asked again, and its token then counts" {
  stub nova-shell 'secure_file=$XDG_RUNTIME_DIR/nova/lock-secure
    case $1:$2 in
      lock:sleep)
        echo x >>"$SCRATCH/asks"
        # The first shell goes without a word; the second locks.
        if (( $(wc -l <"$SCRATCH/asks") > 1 )); then /usr/bin/mkdir -p "${secure_file%/*}"; echo "$3" >"$secure_file"; fi
        echo ok ;;
      lock:status) echo "{\"secure\":false,\"requested\":false}" ;;
    esac'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^nova-shell lock (sleep|status)' "$CALLS" | paste -sd,)" = \
    "nova-shell lock sleep,nova-shell lock status,nova-shell lock sleep" ]
}

# The lock is asked for without the half second it otherwise gives the
# screens to settle where they have (`lock sleep`), and the old ways only of
# a shell from before that, which an update leaves running for a while:
# `lock now`, and `lock lock` of one older still. Such a shell is watched
# over IPC alone.
@test "the lock is asked for at once, and the old ways only of a shell that does not know it" {
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [[ $(grep -m1 '^nova-shell' "$CALLS") == 'nova-shell lock sleep '* ]]
  fails grep -qE '^nova-shell lock (now|lock)$' "$CALLS"
  : >"$CALLS"
  old_shell
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^nova-shell lock (sleep|now|lock|status)' "$CALLS" | paste -sd,)" = 'nova-shell lock sleep,nova-shell lock now,nova-shell lock status' ]
  : >"$CALLS"
  stub nova-shell 'case $1:$2 in
      lock:status) echo "{\"secure\":true}" ;;
      lock:lock) echo ok ;;
      *) echo "Function not found." >&2; exit 1 ;;
    esac'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^nova-shell lock (sleep|now|lock)' "$CALLS" | paste -sd,)" = 'nova-shell lock sleep,nova-shell lock now,nova-shell lock lock' ]
}

# The asks share a second: a shell slow to turn them down leaves `lock lock`
# what is left of it, not a second of its own.
@test "the old way gets what is left of the second, not one more" {
  stub nova-shell 'case $1:$2 in
      lock:status) echo "{\"secure\":true}" ;;
      lock:lock) echo "timeout $NOVA_SHELL_IPC_TIMEOUT" >>"$CALLS"; echo ok ;;
      *) /usr/bin/sleep 0.3; exit 1 ;;
    esac'
  run "$lock" 3000
  [ "$status" -eq 0 ]
  local given
  given=$(sed -n 's/^timeout 0\.\([0-9]*\)$/\1/p' "$CALLS")
  [[ -n $given ]] && ((10#$given <= 400))
}

# The clamshell's check asks Hyprland, which can stall as the lid moves: the
# lock is watched while it runs, not after. The check here takes 0.4 s, and
# the lock is secure at once: the script is done first.
@test "the lock is watched while the clamshell's check runs, not after it" {
  stub nova-hyprland-monitor-clamshell '/usr/bin/sleep 0.35; echo clamshell-done >>"$CALLS"'
  run bash -c '"$1" 3000; echo "done $?" >>"$CALLS"' _ "$lock"
  [ "$(grep -m1 -E '^(done|clamshell-done)' "$CALLS")" = 'done 0' ]
  old_shell
  : >"$CALLS"
  stub nova-hyprland-monitor-clamshell 'for _ in {1..35}; do [[ -s $POLLS ]] && break; /usr/bin/sleep 0.01; done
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
  SECURE_IN=2.5 run "$lock" 6000
  [ "$status" -eq 0 ]
  grep -qx 'nova-brightness-display off' "$CALLS"
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
  [ ! -e "$marker" ]
}

@test "no lock before logind suspends: the screens stay off, and the wake is told" {
  SECURE_IN=never run "$lock" 2500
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
  SECURE_IN=0.5 run "$lock" --resumed
  [ "$status" -eq 0 ]
  [ ! -e "$marker" ]
  # Off from the first look, on only once secure; the lock asked for as
  # one after the sleep, which leaves the fingerprint reader be.
  [ "$(grep -m1 -n 'nova-brightness-display' "$CALLS" | cut -d: -f2)" = 'nova-brightness-display off' ]
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
  [[ $(grep -m1 '^nova-shell' "$CALLS") == 'nova-shell lock resumed '* ]]
  fails grep -q '^nova-shell lock sleep' "$CALLS"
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
  SECURE_IN=3 "$lock" --resumed &
  local first=$!
  sleep 0.5
  run "$lock" --resumed
  [ "$status" -eq 0 ]
  wait "$first"
  [ "$(grep -c 'nova-brightness-display on' "$CALLS")" -eq 1 ]
}

@test "the budget: logind's window less a fifth, and at least a second; its default unread" {
  export SECURE_IN=never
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
  stub nova-shell 'if [[ $1 == lock && $2 != status ]]; then echo missing-pam; fi'
  SECONDS=0
  run "$lock" 30000
  [ "$status" -eq 1 ]
  [[ $output == *"(no lock screen is configured)"* ]]
  ((SECONDS < 5))
  [ -e "$marker" ]
  # Said by today's shell, it is not asked the old ways.
  fails grep -qE '^nova-shell lock (now|lock)$' "$CALLS"
}

@test "a lock turned down is asked again; one on its way is not" {
  # Turned down at the first status, on its way at the second, secure after
  # (said by the status alone, as a shell from before the secure file does).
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
  [ "$(grep -oE '^nova-shell lock (sleep|now|lock|status)' "$CALLS" | paste -sd,)" = \
    "nova-shell lock sleep,nova-shell lock status,nova-shell lock sleep,nova-shell lock status,nova-shell lock status" ]
}
