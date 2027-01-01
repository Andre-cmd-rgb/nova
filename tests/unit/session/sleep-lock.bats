#!/usr/bin/env bats

# nova-system-sleep-lock against a stand-in for the shell: a lock that is up in
# time, one that is slow (the screens go off while it is waited for), one that
# is late for logind's sleep (they stay off after the wake until it is up).

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" POLLS="$SCRATCH/polls" PATH="$SCRATCH/bin:$PATH"
  mkdir -p "$SCRATCH/bin"
  : >"$POLLS"
  : >"$CALLS"
  # Secure from the SECURE_AFTER'th look on, and on its way once asked for.
  stub nova-shell 'case $2 in
    status) echo x >>"$POLLS"
      if (($(wc -l <"$POLLS") > ${SECURE_AFTER:-0})); then echo "{\"secure\":true}"
      elif grep -q "lock now" "$CALLS"; then echo "{\"requested\":true}"
      else echo "{}"; fi ;;
    now) echo ok ;;
  esac'
  stub nova-brightness-display
  stub nova-notification-send
  stub nova-restart-shell
  stub hyprctl
  # logind'"'"'s own window, 5 s.
  stub busctl 'echo "t 5000000"'
  lock="$REPO_ROOT/src/cli/bin/nova-system-sleep-lock"
  late="$XDG_RUNTIME_DIR/nova/sleep-unsecured"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

asked() { grep -c '^nova-shell lock now' "$CALLS" || true; }

@test "a lock that is up already is asked for all the same, as a password may be on its way to open it" {
  run "$lock"
  [ "$status" -eq 0 ]
  [ "$(asked)" -eq 1 ]
  fails grep -q nova-brightness-display "$CALLS"
  [ ! -e "$late" ]
}

@test "a lock is asked for once, and waited for" {
  SECURE_AFTER=5 run "$lock" 3
  [ "$status" -eq 0 ]
  [ "$(asked)" -eq 1 ]
  fails grep -q nova-brightness-display "$CALLS"
}

@test "a lock another locker took over and opened is not taken for one" {
  stub hyprctl '[[ $1 != locked ]] || { (($(grep -c "lock now" "$CALLS") > 1)) && echo true || echo false; }'
  run "$lock" 3
  [ "$status" -eq 0 ]
  [ "$(asked)" -eq 2 ]
}

@test "a shell that is starting again is asked until it answers" {
  stub nova-shell 'echo x >>"$POLLS"
    (($(wc -l <"$POLLS") > 6)) || exit 1
    [[ $2 != status ]] || echo "{\"secure\":true}"'
  run "$lock" 3
  [ "$status" -eq 0 ]
  [ "$(asked)" -eq 4 ]
}

@test "a slow lock: the screens go off while it is waited for, and come back on it" {
  SECURE_AFTER=22 run "$lock" 6
  [ "$status" -eq 0 ]
  grep -qx 'nova-brightness-display off' "$CALLS"
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
}

@test "no lock in the time given: it says so, and leaves nothing for a wake" {
  SECURE_AFTER=100000 run "$lock" 1
  [ "$status" -eq 1 ]
  [[ $output == *"not locked"* ]]
  [ ! -e "$late" ]
  fails grep -q nova-notification-send "$CALLS"
}

@test "no lock in logind's time, less a margin: the screens stay off, and the wake is told" {
  export SECURE_AFTER=100000
  stub busctl 'echo "t 2500000"'
  SECONDS=0
  run "$lock"
  [ "$status" -eq 1 ]
  ((SECONDS <= 3))
  [ -e "$late" ]
  grep -qx 'nova-brightness-display off' "$CALLS"
  fails grep -qx 'nova-brightness-display on' "$CALLS"
  # Nor does a key light the open session.
  grep -q '^hyprctl eval .*key_press_enables_dpms = false' "$CALLS"
  until grep -q '^nova-notification-send .*not locked before sleep' "$CALLS"; do sleep 0.05; done
}

@test "woken after a late lock: the screens stay off until it is up; after one in time, nothing" {
  run "$lock" --resumed
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
  write_file "$late"
  SECURE_AFTER=5 run "$lock" --resumed
  [ "$status" -eq 0 ]
  [ ! -e "$late" ]
  [ "$(head -n 1 "$CALLS")" = 'nova-brightness-display off' ]
  # Hyprland's own settings are back before a key is pressed on the lock.
  [ "$(tail -n 2 "$CALLS")" = "hyprctl reload
nova-brightness-display on" ]
}

@test "woken with a shell that stays dead: the session is kept dark for as long as that, and the shell started again" {
  write_file "$late"
  stub nova-shell '[[ -e $SCRATCH/back ]] || exit 1
    [[ $2 != status ]] || echo "{\"secure\":true}"'
  NOVA_LOCK_PATIENCE=1 "$lock" --resumed 3>&- &
  local waiting=$!
  sleep 6
  running "$waiting"
  [ -e "$late" ]
  [ "$(grep -c '^nova-restart-shell' "$CALLS")" -eq 1 ]
  grep -q '^hyprctl eval .*mouse_move_enables_dpms = false' "$CALLS"
  fails grep -qx 'nova-brightness-display on' "$CALLS"
  : >"$SCRATCH/back"
  wait "$waiting"
  [ ! -e "$late" ]
  [ "$(tail -n 1 "$CALLS")" = 'nova-brightness-display on' ]
}

@test "the wake side runs once at a time" {
  write_file "$late"
  SECURE_AFTER=30 "$lock" --resumed &
  local first=$!
  sleep 0.5
  run "$lock" --resumed
  [ "$status" -eq 0 ]
  wait "$first"
  [ "$(grep -c 'nova-brightness-display on' "$CALLS")" -eq 1 ]
}

@test "the daemon that locks before a sleep starts again however it ended, and is never given up" {
  local unit="$REPO_ROOT/src/session/systemd/nova-sessiond.service"
  # A stray SIGTERM ends it as a clean exit.
  grep -qx 'Restart=always' "$unit"
  grep -qx 'StartLimitIntervalSec=0' "$unit"
}
