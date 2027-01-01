#!/usr/bin/env bats

# nova-menu-keybindings (SUPER + K) lists nova-shortcuts' shortcuts and has
# Hyprland do what the one picked does. The Hyprland config is Nova's, run by
# Lua in a scratch home; the chooser is a stub that picks $SCRATCH/pick, and
# hyprctl one that writes down what it is asked.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state XDG_RUNTIME_DIR=$SCRATCH/run NOVA_PATH=$SCRATCH/nova CALLS=$SCRATCH/calls
  mkdir -p "$NOVA_PATH/default" "$HOME/.config/nova/hypr" "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  cp -r "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  # Dictation's keys come with its own package.
  cp "$REPO_ROOT/src/dictation/hypr.lua" "$NOVA_PATH/default/hypr/keys/dictation.lua"
  ln -s "$REPO_ROOT/src/cli/shortcuts.lua" "$NOVA_PATH/shortcuts.lua"
  : >"$CALLS"
  stub hyprctl '[[ $1 == binds ]] || echo "$*" >>"$CALLS"'
  stub nova-menu-select 'cat >"$SCRATCH/options"; [[ -s $SCRATCH/pick ]] || exit 1; grep -F "$(printf "\t%s\t" "$(<"$SCRATCH/pick")")" "$SCRATCH/options" | head -n 1 | cut -f2-'
  export SCRATCH PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

pick() { # description
  echo "$1" >"$SCRATCH/pick"
  : >"$CALLS"
  run nova-menu-keybindings
}

@test "every shortcut is listed by what it does, its keys under it" {
  run nova-menu-keybindings
  [ "$status" -eq 0 ]
  grep -qxF $'\tSearch keyboard shortcuts\tSuper + K' "$SCRATCH/options"
  [ "$(wc -l <"$SCRATCH/options")" -gt 60 ]
  [ -z "$(grep -vE $'^\t[^\t]+\t[^\t]+$' "$SCRATCH/options")" ]
  [ ! -s "$CALLS" ]
}

@test "a pick does what its key does" {
  pick "Search keyboard shortcuts"
  [ "$status" -eq 0 ]
  [ "$(<"$CALLS")" = 'dispatch hl.dsp.exec_cmd("nova-menu-keybindings")' ]
  pick "Next workspace"
  [ "$(<"$CALLS")" = 'dispatch hl.dsp.focus({ ["workspace"] = "e+1" })' ]
  # One that the shell answers.
  pick "Dictation (hold to speak, tap for hands-free)"
  [ "$(<"$CALLS")" = 'dispatch hl.dsp.global("nova:dictation")' ]
  # One of Nova's own functions, which Hyprland has by the same name.
  pick "Close all windows"
  [ "$(<"$CALLS")" = 'dispatch nova.actions.window_close_all' ]
  pick "Make window shorter a lot"
  [ "$(<"$CALLS")" = 'dispatch nova.actions.window_shorter_a_lot' ]
}

@test "your own keys are listed and run too" {
  printf '%s\n' "nova.bind('SUPER + SHIFT + R', [[SSH, to \"home\"]], 'foot -e ssh \"home\"')" >"$HOME/.config/nova/hypr/bindings.lua"
  pick 'SSH, to "home"'
  [ "$status" -eq 0 ]
  [ "$(<"$CALLS")" = 'dispatch hl.dsp.exec_cmd("foot -e ssh \034home\034")' ]
}

@test "nothing picked, or a key Hyprland has no name for, runs nothing" {
  run nova-menu-keybindings
  [ "$status" -eq 0 ]
  pick "Copy"
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}
