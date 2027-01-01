#!/usr/bin/env bats

# How the commands write the user's shell.json (nova-shell-config's commit):
# two at once both count, a link stays one, and a file made read-only is left
# as it is. The shell is a stub.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/nova"
  CONFIG="$HOME/.config/nova/shell.json"
  mkdir -p "$HOME/.config/nova" "$NOVA_PATH/default" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/shell.json"
  printf '#!/bin/bash\n' >"$SCRATCH/bin/nova-shell"
  chmod +x "$SCRATCH/bin/nova-shell"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

change() { # <jq program>
  bash -c 'source nova-shell-config; commit "$1"' change "$1"
}

@test "twelve changes at once are all kept" {
  local n pids=()
  for n in {1..12}; do
    change ".test$n = $n" &
    pids+=($!)
  done
  for n in "${pids[@]}"; do wait "$n"; done
  [ "$(jq '[to_entries[] | select(.key | startswith("test"))] | length' "$CONFIG")" -eq 12 ]
  [ "$(ls "$HOME/.config/nova")" = shell.json ]
}

@test "a shell.json that is a link stays one, and what it names is changed" {
  mkdir "$HOME/dotfiles"
  echo '{"version":1}' >"$HOME/dotfiles/shell.json"
  ln -s ../../dotfiles/shell.json "$CONFIG"
  change '.test = 1'
  [ -L "$CONFIG" ]
  [ "$(jq .test "$HOME/dotfiles/shell.json")" -eq 1 ]
}

@test "one made read-only is refused, and left as it is" {
  echo '{"version":1}' >"$CONFIG"
  chmod 444 "$CONFIG"
  run change '.test = 1'
  [ "$status" -eq 1 ]
  [[ $output == *read-only* ]]
  [ "$(cat "$CONFIG")" = '{"version":1}' ]
}
