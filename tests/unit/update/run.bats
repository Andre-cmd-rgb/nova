#!/usr/bin/env bats

# nova update run: the password, and then the unit's progress, whoever started
# it. The unit is a stand-in: a program that writes the lines it is given.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin
  export NOVA_UPDATE_RUN=$SCRATCH/run NOVA_SYS=$SCRATCH/sys UNIT=$SCRATCH/unit
  mkdir "$BIN" "$NOVA_UPDATE_RUN"
  export PATH="$BIN:$REPO_ROOT/src/cli/bin:$REPO_ROOT/src/update:$PATH" WAYLAND_DISPLAY=test NOVA_CMDLINE=$SCRATCH/cmdline
  echo 'quiet rw rootflags=subvol=/@ root=UUID=1' >"$NOVA_CMDLINE"
  stub systemd-ac-power 'exit 0'
  stub systemctl 'case "$*" in
    *is-active*) [[ -e $UNIT ]] ;;
    *MainPID*) cat "$UNIT" 2>/dev/null || echo 0 ;;
  esac'
  stub pkexec '[[ $* == /usr/lib/nova/nova-update-system ]] || exit 9; unit >/dev/null 2>&1 & sleep 0.2'
  writes '{"phase":"check","percent":1,"text":"Looking for updates"}' "$DONE"
}

teardown() { teardown_scratch; }

DONE='{"phase":"done","percent":100,"text":"2 packages updated.","detail":"","back":"","restart":false,"pacnew":[]}'
FAILED='{"phase":"failed","percent":40,"text":"The download stopped.","detail":"error: x","back":"Choose number 4.","restart":false,"pacnew":[]}'

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

# What the unit will write, a line every moment.
writes() { # line...
  printf '%s\n' "$@" >"$SCRATCH/lines"
  stub unit 'echo $$ >"$UNIT"; : >"$NOVA_UPDATE_RUN/progress"
    while IFS= read -r line; do sleep 0.3; echo "$line" >>"$NOVA_UPDATE_RUN/progress"; done <"$SCRATCH/lines"
    rm "$UNIT"'
}

update() { "$REPO_ROOT/src/update/nova-update-run" "$@"; }

@test "the password, then each line as it comes, to the last" {
  run update --json-progress
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = '{"phase":"password","percent":0,"text":"Waiting for your password"}' ]
  [ "${lines[1]}" = '{"phase":"check","percent":1,"text":"Looking for updates"}' ]
  [ "${lines[2]}" = "$DONE" ]
  [ "${#lines[@]}" -eq 3 ]
  # nova-update-after need not say it again.
  [ -e "$XDG_RUNTIME_DIR/nova/update-told" ]
}

@test "without --json-progress, the words alone" {
  writes "$FAILED"
  run update
  [ "$status" -eq 1 ]
  [ "$output" = $'Waiting for your password\nThe download stopped.\nerror: x\nChoose number 4.' ]
}

@test "a snapshot is not updated, and no password is asked for" {
  echo 'quiet rw rootflags=subvol=/@/.snapshots/8/snapshot root=UUID=1' >"$NOVA_CMDLINE"
  stub pkexec 'touch "$SCRATCH/asked"'
  run update --json-progress
  [ "$status" -eq 1 ]
  [[ $(jq -r '.phase, .text' <<<"$output") == $'failed\nThis is a snapshot'* ]]
  [ ! -e "$SCRATCH/asked" ]
}

@test "updates that wait for the sake of Nova's bar are looked at once more, and no password is asked for" {
  export XDG_STATE_HOME=$SCRATCH/state
  write_file "$XDG_STATE_HOME/nova/updates.json" '{"held":true,"error":"Not yet."}'
  stub nova-update-check 'echo "$*" >>"$SCRATCH/looked"'
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r '.phase, .text' <<<"$output")" = $'failed\nNot yet.' ]
  [ "$(cat "$SCRATCH/looked")" = "--json --refresh" ]
  # The servers have put it right.
  stub nova-update-check 'echo "{\"held\":false}" >"$XDG_STATE_HOME/nova/updates.json"'
  run update --json-progress
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "$DONE" ]
}

@test "no password, no update" {
  stub pkexec 'exit 126'
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r .phase <<<"${lines[1]}")" = cancelled ]
  stub pkexec 'exit 1'
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r .phase <<<"${lines[1]}")" = failed ]
  # The unit is gone with its failure: only the journal knows.
  [[ $(jq -r .text <<<"${lines[1]}") == *"journalctl -u nova-update"* ]]
}

@test "on a text console sudo asks, and without a password there is no update" {
  unset WAYLAND_DISPLAY
  stub pkexec 'exit 9'
  stub sudo '[[ $1 == -v ]] || { [[ $* == "-- /usr/lib/nova/nova-update-system" ]] || exit 9; unit >/dev/null 2>&1 & sleep 0.2; }'
  run update --json-progress
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = "$DONE" ]
  stub sudo 'exit 1'
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r .phase <<<"${lines[1]}")" = cancelled ]
}

@test "one that runs is followed from its start, and asks for nothing" {
  stub pkexec 'exit 9'
  unit >/dev/null 2>&1 3>&- &
  timeout 5 bash -c 'until [[ -s $NOVA_UPDATE_RUN/progress ]]; do sleep 0.05; done'
  run update --json-progress --if-running
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == '{"phase":"check"'* ]]
  [ "${lines[1]}" = "$DONE" ]
  wait
  run update --if-running
  [ "$status" -eq 3 ]
  [ -z "$output" ]
}

@test "a unit that ends with no last line was stopped" {
  writes '{"phase":"install","percent":50,"text":"Installing 1 of 2: a"}'
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r '"\(.phase) \(.text)"' <<<"${lines[-1]}")" = "failed The update was stopped before it was through. Run it again." ]
}

@test "not on a battery that may run out half way" {
  stub systemd-ac-power 'exit 1'
  write_file "$NOVA_SYS/class/power_supply/BAT1/capacity" 19
  run update --json-progress
  [ "$status" -eq 1 ]
  [ "$(jq -r .text <<<"$output")" = "Plug in the charger first: the battery is at 19 %, and an update must not be cut off." ]
  echo 20 >"$NOVA_SYS/class/power_supply/BAT1/capacity"
  run update --json-progress
  [ "$status" -eq 0 ]
}
