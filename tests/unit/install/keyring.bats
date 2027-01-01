#!/usr/bin/env bats

# nova-keyring.service's command against a real gnome-keyring, on a D-Bus
# session of its own and a scratch home.

load ../test_helper

setup() {
  setup_scratch
  local tool
  for tool in gnome-keyring-daemon dbus-run-session gdbus secret-tool; do
    command -v "$tool" >/dev/null || needs "$tool"
  done
  export HOME=$SCRATCH/home XDG_RUNTIME_DIR=$SCRATCH/run
  export XDG_DATA_HOME=$HOME/.local/share
  mkdir -p "$XDG_DATA_HOME/keyrings"
  mkdir -pm 700 "$XDG_RUNTIME_DIR"
  echo login >"$XDG_DATA_HOME/keyrings/default"
  COMMAND=$(sed -n 's/^ExecStart=//p' "$REPO_ROOT/src/install/systemd/nova-keyring.service")
}

teardown() { teardown_scratch; }

# A login, then the unit's command, then what an app does. Whether anything
# keeps passwords is asked of the bus: a question to gnome-keyring itself
# would start one.
session() { # the login, the app
  timeout 30 dbus-run-session -- bash -c '
    kept() {
      gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus \
        --method org.freedesktop.DBus.NameHasOwner org.freedesktop.secrets
    }
    eval "$1"
    echo "before $(kept)"
    $3 >/dev/null 2>&1 || exit
    for _ in {1..50}; do [[ $(kept) != *true* ]] || break; sleep 0.1; done
    echo "after $(kept)"
    eval "$2"' _ "$1" "$2" "$COMMAND"
}

@test "the passwords a login opened are open to apps, without another question" {
  run session 'printf "a login password" | gnome-keyring-daemon --daemonize --login >/dev/null 2>&1' \
    'printf kept | secret-tool store --label=test app test && secret-tool lookup app test'
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"before (false,)"*"after (true,)"*kept ]]
}

@test "a login that started no gnome-keyring has one all the same" {
  run session true true
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"before (false,)"*"after (true,)"* ]]
}
