#!/usr/bin/env bats

# Which apps it offers, and that the one picked is gone. Hyprland and the menu
# are stubs; what it ends is a real process, stopped as one that hangs is.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_DATA_HOME="$SCRATCH/home/.local/share" XDG_DATA_DIRS="$SCRATCH/share"
  mkdir -p "$SCRATCH/bin"
  sleep 300 3>&- &
  hung=$!
  sleep 300 3>&- &
  other=$!
  kill -STOP "$hung"
  write_file "$XDG_DATA_DIRS/applications/org.example.Editor.desktop" $'[Desktop Entry]\nName=Editor\nName[it]=Redattore\n'
  jq -n --argjson hung "$hung" --argjson other "$other" '
    def window(pid; class; title; order): { mapped: true, pid: pid, class: class, title: title, focusHistoryID: order, workspace: { name: "2" } };
    [window($other; "foot"; "Essay"; 1), window($hung; "org.example.Editor"; "Notes\tof Monday"; 0),
      window($hung; "org.example.Editor"; "Another"; 2), window(4; "org.quickshell"; "Settings"; 3)]' >"$SCRATCH/clients"
  stub hyprctl 'cat "$SCRATCH/clients"'
  stub nova-menu-select 'shift; printf "%s\n" "$@" >"$SCRATCH/offered"; cut -f 2- <<<"$1"'
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() {
  kill -KILL "$hung" "$other" 2>/dev/null || true
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "each open app once, the one in front first, and the one picked is ended" {
  nova-force-quit
  [ "$(cat "$SCRATCH/offered")" = $'󰅙\tNotes of Monday\tEditor  ·  workspace 2\n󰅙\tEssay\tfoot  ·  workspace 2' ]
  wait "$hung" || [ "$?" -eq 137 ]
  kill -0 "$other"
}

@test "two windows that say the same are still two" {
  jq 'map(.title = "Essay" | .class = "foot")[:2]' "$SCRATCH/clients" >"$SCRATCH/same"
  mv "$SCRATCH/same" "$SCRATCH/clients"
  stub nova-menu-select 'shift; printf "%s\n" "$@" >"$SCRATCH/offered"; cut -f 2- <<<"$2"'
  nova-force-quit
  [ "$(sed -n 2p "$SCRATCH/offered")" = $'󰅙\tEssay\tfoot  ·  workspace 2, process '"$other" ]
  wait "$other" || [ "$?" -eq 137 ]
  kill -0 "$hung"
}

@test "nothing picked, nothing ended" {
  stub nova-menu-select 'exit 1'
  nova-force-quit
  kill -0 "$hung"
  kill -0 "$other"
}
