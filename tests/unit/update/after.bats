#!/usr/bin/env bats

# After packages changed: the count, the end of an update nobody watched, and
# the shell started anew when its files were replaced.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin DB=$SCRATCH/db
  export NOVA_UPDATE_UNFINISHED=$SCRATCH/unfinished NOVA_UPDATE_RUN=$SCRATCH/run NOVA_UPDATE_SEEN=0 CALLS=$SCRATCH/calls WINDOWS='[]'
  export LAYERS='{"DP-1":{"levels":{"0":[{"namespace":"nova-background"}],"2":[{"namespace":"nova-bar"},{"namespace":"waybar"}]}}}'
  mkdir -p "$BIN" "$DB/local/quickshell-0.3.1-2" "$DB/local/hyprland-0.57.2-1" "$NOVA_UPDATE_RUN"
  touch -d '2 days ago' "$DB/local/quickshell-0.3.1-2/desc" "$DB/local/hyprland-0.57.2-1/desc"
  : >"$CALLS"
  export PATH="$BIN:$PATH"
  stub pacman-conf "echo $DB/"
  stub systemctl 'exit 3'
  stub hyprctl '[[ $* == *layers* ]] && echo "$LAYERS" || echo "$WINDOWS"'
  stub nova-update-restart-needed 'exit 1'
  stub Hyprland '[[ $* == --version ]]'
  stub nova-hyprland-session-locked 'exit 1'
  # The shell and Hyprland have run for an hour.
  stub nova-session-pgrep 'echo 77'
  stub nova-in-snapshot 'exit 1'
  stub ps 'echo " 3600"'
  for name in nova-update-check nova-notification-send nova-restart-shell; do
    stub "$name" "echo \"$name \$*\" >>\"\$CALLS\""
  done
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

after() { env "$@" "$REPO_ROOT/src/update/nova-update-after"; }

calls() { grep -c -- "$1" "$CALLS" || true; }

ended() { # phase back
  printf '{"phase":"%s","percent":100,"text":"2 packages updated.","detail":"","back":"%s"}\n' "$1" "$2" >"$NOVA_UPDATE_RUN/last"
}

@test "packages changed by something else: the count is made again, and nothing more" {
  after
  [ "$(cat "$CALLS")" = "nova-update-check --offline" ]
}

@test "the session's entries of apps with sign-ins of Plasma's are made again" {
  stub nova-launch 'echo "nova-launch $*" >>"$CALLS"'
  mkdir -p "$XDG_RUNTIME_DIR/nova/sign-ins"
  after
  [ "$(calls 'nova-launch --sign-ins')" -eq 1 ]
}

@test "the end of an update nobody watched is said, once" {
  ended done ''
  after
  [ "$(calls 'nova-notification-send .*-- Updates installed 2 packages updated.$')" -eq 1 ]
  after
  [ "$(calls nova-notification-send)" -eq 1 ]
  touch -d '1 minute ago' "$XDG_RUNTIME_DIR/nova/update-told"
  ended failed 'Choose number 4.'
  after
  [ "$(calls 'nova-notification-send -u critical .*The update did not finish 2 packages updated. Choose number 4.$')" -eq 1 ]
}

@test "one that was watched is not said again, nor one of long ago" {
  ended done ''
  touch -d '1 minute ago' "$NOVA_UPDATE_RUN/last"
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  touch "$XDG_RUNTIME_DIR/nova/update-told"
  after
  rm "$XDG_RUNTIME_DIR/nova/update-told"
  touch -d '1 hour ago' "$NOVA_UPDATE_RUN/last"
  after
  [ "$(calls nova-notification-send)" -eq 0 ]
}

@test "an update that the power cut off is said at the next login, once, with the way to finish it" {
  echo linux >"$NOVA_UPDATE_UNFINISHED"
  # It left its lock too, a minute ago, and the computer has started since.
  touch -d '1 minute ago' "$DB/db.lck"
  stub uptime 'date "+%F %T"'
  timeout 20 env "$REPO_ROOT/src/update/nova-update-after"
  [ "$(calls 'nova-notification-send -u critical .*An update was cut off .*--button Finish it --exec nova-settings updates$')" -eq 1 ]
  after
  [ "$(calls nova-notification-send)" -eq 1 ]
}

@test "but not in a snapshot, where it cannot be finished" {
  echo linux >"$NOVA_UPDATE_UNFINISHED"
  stub nova-in-snapshot ''
  after
  [ "$(calls nova-notification-send)" -eq 0 ]
}

@test "that word goes once the update was finished, in a terminal say" {
  echo linux >"$NOVA_UPDATE_UNFINISHED"
  stub nova-notification-send 'echo 7'
  stub busctl 'echo "busctl $*" >>"$CALLS"; [[ $* != *GetNameOwner* ]] || echo "s \":1.34\""'
  after
  after
  [ "$(calls CloseNotification)" -eq 0 ]
  rm "$NOVA_UPDATE_UNFINISHED"
  after
  after
  [ "$(calls '^busctl .*call :1\.34 .*CloseNotification u 7$')" -eq 1 ]
}

@test "one that failed, and said so, is not said to be cut off too" {
  echo linux >"$NOVA_UPDATE_UNFINISHED"
  touch -d '1 minute ago' "$NOVA_UPDATE_UNFINISHED"
  ended failed ''
  after
  [ "$(calls nova-notification-send)" -eq 1 ]
  [ "$(calls 'The update did not finish')" -eq 1 ]
}

@test "a shell that could not start is tried again with what was installed" {
  stub nova-session-pgrep '[[ $* != "-f nova-launch-shell" ]] && echo 77'
  after
  [ "$(calls '^nova-restart-shell')" -eq 1 ]
}

@test "a shell whose files were replaced is started anew, once" {
  touch "$DB/local/quickshell-0.3.1-2/desc"
  after
  [ "$(calls nova-restart-shell)" -eq 1 ]
  sleep 0.1
  after
  [ "$(calls nova-restart-shell)" -eq 1 ]
}

# The running shell takes it up (PluginRegistry.qml), and it is as new as Nova.
@test "dictation being installed does not restart the shell" {
  mkdir "$DB/local/nova-dictation-2.0.0-1"
  touch "$DB/local/nova-dictation-2.0.0-1/desc"
  after
  [ "$(calls nova-restart-shell)" -eq 0 ]
}

@test "the shell is not restarted under a window of its own, or under the lock: a button does it" {
  touch "$DB/local/quickshell-0.3.1-2/desc"
  # The quarter of an hour it waits has passed.
  after SECONDS=901 WINDOWS='[{"class":"org.quickshell"}]'
  [ "$(calls '^nova-restart-shell')" -eq 0 ]
  [ "$(calls 'nova-notification-send .*--button Refresh --exec nova-restart-shell$')" -eq 1 ]
  rm "$XDG_RUNTIME_DIR/nova/newer-quickshell"
  stub nova-hyprland-session-locked 'exit 0'
  after SECONDS=901
  [ "$(calls '^nova-restart-shell')" -eq 0 ]
}

@test "nor under a question, a panel or a toast, nor where nobody can say whether it is locked" {
  local name
  for name in nova-keyboard-panel nova-polkit nova-menu nova-notifications; do
    touch "$DB/local/quickshell-0.3.1-2/desc"
    rm -f "$XDG_RUNTIME_DIR/nova/newer-quickshell"
    after SECONDS=901 LAYERS="{\"DP-1\":{\"levels\":{\"3\":[{\"namespace\":\"$name\"}]}}}"
  done
  rm "$XDG_RUNTIME_DIR/nova/newer-quickshell"
  stub nova-hyprland-session-locked 'exit 2'
  after SECONDS=901
  [ "$(calls '^nova-restart-shell')" -eq 0 ]
  [ "$(calls 'nova-notification-send .*--button Refresh')" -eq 5 ]
}

@test "a restart that was refused is offered" {
  touch "$DB/local/quickshell-0.3.1-2/desc"
  stub nova-restart-shell 'echo "nova-restart-shell" >>"$CALLS"; exit 75'
  after
  [ "$(calls 'nova-notification-send .*--button Refresh')" -eq 1 ]
}

@test "packages changed while it waited are counted too" {
  touch "$DB/local/quickshell-0.3.1-2/desc"
  stub nova-restart-shell '[[ -e $SCRATCH/once ]] || { touch "$SCRATCH/once"; sleep 0.1; mkdir "$SCRATCH/db/local/app-1-1"; }'
  after
  [ "$(calls 'nova-update-check --offline')" -eq 2 ]
}

@test "they are counted once where the clock is behind what was installed" {
  touch -d '1 hour' "$DB/local"
  timeout 20 env "$REPO_ROOT/src/update/nova-update-after"
  [ "$(calls 'nova-update-check --offline')" -eq 1 ]
}

@test "what an update started ends with the session: no other desktop sees it" {
  local unit
  for unit in "$REPO_ROOT"/src/update/units/*; do
    grep -qx PartOf=nova-session.target "$unit" || { echo "$unit"; return 1; }
  done
}

@test "the shell is restarted as soon as its window closes" {
  touch "$DB/local/quickshell-0.3.1-2/desc"
  stub hyprctl '[[ ! -e $SCRATCH/closed ]] || { echo "[]"; exit; }; touch "$SCRATCH/closed"; echo "[{\"class\":\"org.quickshell\"}]"'
  stub sleep 'exit 0'
  after
  [ "$(calls '^nova-restart-shell')" -eq 1 ]
}

@test "a new Hyprland asks for a logout, unless the computer has to restart" {
  touch "$DB/local/hyprland-0.57.2-1/desc"
  after
  [ "$(calls 'Log out to finish the update.*--exec nova-system-logout$')" -eq 1 ]
  rm "$XDG_RUNTIME_DIR/nova/newer-Hyprland"
  stub nova-update-restart-needed 'exit 0'
  after
  [ "$(calls 'Log out to finish the update')" -eq 1 ]
}

@test "a session that ends while it runs is no failure of it" {
  grep -qx 'SuccessExitStatus=SIGTERM' "$REPO_ROOT/src/update/units/nova-update-after.service"
}

@test "a new Hyprland that does not start asks for no logout: what runs is to be kept" {
  touch "$DB/local/hyprland-0.57.2-1/desc"
  stub Hyprland 'echo "error while loading shared libraries: libaquamarine.so.11" >&2; exit 127'
  after
  [ "$(calls 'Log out to finish the update')" -eq 0 ]
  [ "$(calls 'nova-notification-send -u critical .*Do not log out or restart yet')" -eq 1 ]
}
