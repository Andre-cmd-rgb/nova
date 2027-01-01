#!/usr/bin/env bats

# The notifications' name on the session bus: in Nova's session an app that
# notifies before the shell is up starts no other desktop's program, which
# would keep the name, but waits for the shell; and after it, that program is
# the bus's to start again. Run with the unit's own commands on a bus of the
# test's.

load ../test_helper

setup() {
  setup_scratch
  for tool in dbus-daemon gdbus busctl; do command -v "$tool" >/dev/null || needs "$tool"; done
  export XDG_RUNTIME_DIR=$SCRATCH/run XDG_DATA_HOME=$SCRATCH/data XDG_DATA_DIRS=$SCRATCH/none
  mkdir -p "$XDG_DATA_HOME/dbus-1/services"
  mkdir -pm 700 "$XDG_RUNTIME_DIR"
  printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/usr/bin/touch %s/rival\n' "$SCRATCH" \
    >"$XDG_DATA_HOME/dbus-1/services/rival.service"
  exec 9< <(exec dbus-daemon --session --nofork --print-address 2>/dev/null 3>&-)
  bus=$!
  read -r DBUS_SESSION_BUS_ADDRESS <&9
  export DBUS_SESSION_BUS_ADDRESS
}

teardown() {
  kill "$bus" 2>/dev/null || true
  teardown_scratch
}

# The unit's <ExecStart or ExecStopPost> commands, with its folders the test's.
unit() {
  local line
  while IFS= read -r line; do
    line=${line//%t/$XDG_RUNTIME_DIR}
    bash -c "${line//\/usr\/share\/nova\/notifications/$REPO_ROOT/data/notifications}"
  done < <(sed -n "s/^$1=-\{0,1\}//p" "$REPO_ROOT/data/notifications/nova-notification-name.service")
}

notify() {
  gdbus call --session --timeout 2 --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.GetCapabilities
}

@test "an early notification waits for the shell, and starts nothing else" {
  unit ExecStart
  run notify
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/rival" ]
}

@test "after Nova's session, or a start that failed, the name is as it was" {
  unit ExecStart
  unit ExecStopPost
  [ -z "$(find "$XDG_RUNTIME_DIR/dbus-1" -type f)" ]
  run notify
  [ -e "$SCRATCH/rival" ]
}
