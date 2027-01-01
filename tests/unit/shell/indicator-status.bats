#!/usr/bin/env bats

# `nova battery indicator` with no state: whether Battery Life is on the bar,
# said from the layout in shell.json.

load ../test_helper

setup_file() {
  (cd "$REPO_ROOT" && cargo build --quiet --package nova-battery)
}

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_CONFIG_HOME=$SCRATCH/config NOVA_PATH=$SCRATCH/nova
  mkdir -p "$XDG_CONFIG_HOME/nova" "$NOVA_PATH/default"
}

teardown() { teardown_scratch; }

says() { # answer file right-section
  echo "{\"bar\": {\"layout\": {\"left\": [], \"center\": [], \"right\": $3}}}" >"$2"
  [ "$("${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-battery" indicator)" = "The plugin is $1 the bar layout." ]
}

@test "on the bar, off it, switched off in its place, a bare id, and Nova's layout where there is no shell.json" {
  says in "$NOVA_PATH/default/shell.json" '[{"id": "nova.batterylife"}]'
  local own=$XDG_CONFIG_HOME/nova/shell.json
  says in "$own" '[{"id": "nova.tray"}, {"id": "nova.batterylife"}]'
  says "not in" "$own" '[{"id": "nova.tray"}]'
  says "not in" "$own" '[{"id": "nova.batterylife", "off": true}]'
  says in "$own" '["nova.tray", "nova.batterylife"]'
}
