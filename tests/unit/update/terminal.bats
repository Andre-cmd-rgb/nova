#!/usr/bin/env bats

# nova update in a terminal, with stand-ins for the look and the run.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin
  mkdir "$BIN"
  export NOVA_ETC=$SCRATCH/etc PATH="$BIN:$PATH" WAITING='[{"kind":"system"}]' ERROR=null
  stub systemctl 'exit 3'
  stub nova-update-check 'echo "$*" >>"$SCRATCH/looked"
    case "$*" in
      *--offline*) ;;
      *--json*) echo "{\"error\":$ERROR,\"updates\":$WAITING}" ;;
      *) echo "THE LIST" ;;
    esac'
  runs '{"phase":"done","percent":100,"text":"2 packages updated.","detail":"","back":"","restart":false,"pacnew":["/etc/a.pacnew"]}'
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

runs() { # last line
  printf '%s\n' '{"phase":"password","percent":0,"text":"Waiting for your password"}' \
    '{"phase":"install","percent":50,"text":"Installing 1 of 2: a"}' "$1" >"$SCRATCH/lines"
  stub nova-update-run '[[ $* == --json-progress ]] && cat "$SCRATCH/lines"'
}

update() { "$REPO_ROOT/src/update/nova-update" "$@"; }

# In a terminal of its own, its keys from standard input.
in_terminal() { script -qec "$REPO_ROOT/src/update/nova-update" /dev/null | sed $'s/\e\\[[0-9;]*[mK]//g; s/\r/\\n/g'; }

@test "the list, the password, the progress, and what there is to do after" {
  run update
  [ "$status" -eq 0 ]
  [ "$output" = $'THE LIST\n\nWaiting for your password\nInstalling 1 of 2: a\n2 packages updated.\nNew settings to compare with yours (sudo pacdiff): /etc/a.pacnew' ]
  # The bar's count is made again.
  [ "$(tail -n 1 "$SCRATCH/looked")" = --offline ]
}

@test "new settings of updates before are named too, until they are compared" {
  write_file "$NOVA_ETC/pacman.d/b.pacnew" x
  write_file "$NOVA_ETC/pacman.conf" x
  run update
  [ "$(tail -n 1 <<<"$output")" = "New settings to compare with yours (sudo pacdiff): /etc/a.pacnew, $NOVA_ETC/pacman.d/b.pacnew" ]
  rm "$NOVA_ETC/pacman.d/b.pacnew"
  runs '{"phase":"done","percent":100,"text":"2 packages updated.","detail":"","back":"","restart":false,"pacnew":[]}'
  run update
  [ "$(tail -n 1 <<<"$output")" = "2 packages updated." ]
}

@test "nothing waiting, nothing asked" {
  stub nova-update-run 'touch "$SCRATCH/ran"'
  WAITING='[]' run update
  [ "$status" -eq 0 ]
  [ "$output" = "THE LIST" ]
  # The AUR's alone are not for Nova to install.
  WAITING='[{"kind":"aur"}]' run update
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/ran" ]
  ERROR='"The package servers did not answer."' run update
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/ran" ]
}

@test "a failure says how to go back, and is one for a script" {
  runs '{"phase":"failed","percent":50,"text":"The download stopped.","detail":"error: x","back":"Choose number 4.","restart":false,"pacnew":[]}'
  run update
  [ "$status" -eq 1 ]
  [[ $output == *$'The download stopped.\nerror: x\nChoose number 4.' ]]
}

@test "in a terminal a bar fills, and the AUR's are offered" {
  stub paru 'echo "PARU $*"'
  export WAITING='[{"kind":"system"},{"kind":"aur"}]' TERM=xterm
  echo y | in_terminal >"$SCRATCH/screen"
  grep -F ' 50 %  Installing 1 of 2: a' "$SCRATCH/screen"
  grep -F '━━━' "$SCRATCH/screen"
  grep -F "Update the AUR's packages too, with paru?" "$SCRATCH/screen"
  # Another program is called nova there.
  grep -F 'PARU -Sua --ignore nova,' "$SCRATCH/screen"
  echo n | in_terminal >"$SCRATCH/screen"
  fails grep -F 'PARU' "$SCRATCH/screen"
}

@test "Ctrl+C: the update goes on, but not one that has not begun" {
  stub nova-update-run 'sed -n 1p "$SCRATCH/lines"; exec sleep 10'
  run timeout -s INT 2 "$REPO_ROOT/src/update/nova-update"
  [[ $output == *"Waiting for your password"* ]]
  [[ $output != *"goes on"* ]]
  stub systemctl ''
  run timeout -s INT 2 "$REPO_ROOT/src/update/nova-update"
  [[ $output == *"The update goes on without this window."* ]]
}

@test "nova update takes no words it does not know" {
  run update --yes
  [ "$status" -eq 2 ]
}
