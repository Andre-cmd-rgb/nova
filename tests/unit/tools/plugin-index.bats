#!/usr/bin/env bats

# tools/plugin-index: the index lists every plugin with where it is, and a
# manifest the shell could not load fails the build, saying which and why.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/plugins"
  cp -r "$REPO_ROOT/src/shell/plugins/readouts" "$SCRATCH/plugins/"
}

teardown() { teardown_scratch; }

refused() { # <jq program> <words>
  jq "$1" "$SCRATCH/plugins/readouts/Cpu.manifest.json" >"$SCRATCH/new"
  mv "$SCRATCH/new" "$SCRATCH/plugins/readouts/Cpu.manifest.json"
  run "$REPO_ROOT/tools/plugin-index" "$SCRATCH/plugins"
  [ "$status" -ne 0 ]
  [[ $output == *"$2"* ]]
}

@test "Nova's plugins: each once, with its folder" {
  run "$REPO_ROOT/tools/plugin-index" "$REPO_ROOT/src/shell/plugins"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.[] | select(.manifest.id == "nova.audio") | .dir' <<<"$output")" = panels/audio ]
  [ "$(jq 'map(.manifest.id) | length == (unique | length)' <<<"$output")" = true ]
}

@test "a plugin without an id, or with one that is taken, fails the build" {
  refused 'del(.id)' "readouts/Cpu.manifest.json: id is missing"
  refused '.id = "nova.memory"' "plugin ids used twice: nova.memory"
}

@test "a kind it does not know, or without its file, fails the build" {
  refused '.kinds = ["gadget"]' "unknown kind gadget"
  refused '.kinds = ["panel"]' "no entry point for panel"
  refused '.entryPoints.panel = "Nowhere.qml"' "entry point Nowhere.qml does not exist"
}

@test "an option that is not what it should be fails the build" {
  refused '.enabledByDefault = "no"' "enabledByDefault is not true or false"
  refused '.barWidget.defaultSection = "top"' "barWidget.defaultSection is not left, center or right"
}
