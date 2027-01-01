#!/usr/bin/env bats

# nova-hyprland-config-reload, which nova-hyprland-config.path runs as a file
# of Hyprland's settings changes, and as pacman ends. hyprctl is a stub that
# counts the reloads.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/nova" CALLS="$SCRATCH/calls"
  export NOVA_PACMAN_LOCK="$SCRATCH/db.lck" HYPRLAND_INSTANCE_SIGNATURE=one
  mkdir -p "$SCRATCH/bin"
  write_file "$NOVA_PATH/default/hypr/keys/apps.lua" 'one'
  write_file "$HOME/.config/nova/hypr/input.lua" 'one'
  printf '#!/bin/bash\necho "$*" >>"$CALLS"\n' >"$SCRATCH/bin/hyprctl"
  chmod +x "$SCRATCH/bin/hyprctl"
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  # As the session starts: Hyprland has just read them.
  nova-hyprland-config-reload
  [ ! -s "$CALLS" ]
}

teardown() { teardown_scratch; }

reloads() { # since the last call
  nova-hyprland-config-reload
  grep -c '^reload$' "$CALLS" || true
  : >"$CALLS"
}

@test "a file of Nova's or yours that changed, came or went is one reload, and anything else is none" {
  [ "$(reloads)" -eq 0 ]
  echo two >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 1 ]
  echo two >"$NOVA_PATH/default/hypr/keys/apps.lua"
  [ "$(reloads)" -eq 1 ]
  echo one >"$HOME/.config/nova/hypr/bindings.lua"
  [ "$(reloads)" -eq 1 ]
  rm "$HOME/.config/nova/hypr/bindings.lua"
  [ "$(reloads)" -eq 1 ]
  # Written again as it was, and an editor's own files.
  echo two >"$HOME/.config/nova/hypr/input.lua"
  : >"$HOME/.config/nova/hypr/.input.lua.swp"
  [ "$(reloads)" -eq 0 ]
  # A folder of settings kept elsewhere, linked here.
  mkdir "$SCRATCH/dots"
  echo one >"$SCRATCH/dots/looknfeel.lua"
  ln -s "$SCRATCH/dots/looknfeel.lua" "$HOME/.config/nova/hypr/looknfeel.lua"
  [ "$(reloads)" -eq 1 ]
  echo two >"$SCRATCH/dots/looknfeel.lua"
  [ "$(reloads)" -eq 1 ]
}

@test "in the middle of an update nothing is reloaded, and at its end everything once" {
  : >"$NOVA_PACMAN_LOCK"
  echo two >"$NOVA_PATH/default/hypr/keys/apps.lua"
  [ "$(reloads)" -eq 0 ]
  echo two >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 0 ]
  rm "$NOVA_PACMAN_LOCK"
  [ "$(reloads)" -eq 1 ]
  # A lock left by an update that died holds nothing back for long.
  touch -d '2 hours ago' "$NOVA_PACMAN_LOCK"
  echo three >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 1 ]
  # Nor one that the power went under a minute ago.
  printf '#!/bin/sh\ndate "+%%F %%T"\n' >"$SCRATCH/bin/uptime"
  chmod +x "$SCRATCH/bin/uptime"
  touch -d '1 minute ago' "$NOVA_PACMAN_LOCK"
  echo four >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 1 ]
}

@test "a file that changes while Hyprland reloads is taken too" {
  printf '#!/bin/bash\necho "$*" >>"$CALLS"\n[[ -e $HOME/twice ]] || { : >"$HOME/twice"; echo three >"$HOME/.config/nova/hypr/input.lua"; }\n' >"$SCRATCH/bin/hyprctl"
  echo two >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 2 ]
}

@test "what wrote a file itself has it taken at once, and the watch does not take it again" {
  echo two >"$HOME/.config/nova/hypr/input.lua"
  nova-hyprland-config-reload now
  [ "$(cat "$CALLS")" = reload ]
  : >"$CALLS"
  [ "$(reloads)" -eq 0 ]
}

@test "another session's Hyprland has read its own files: no reload as it starts" {
  echo two >"$HOME/.config/nova/hypr/input.lua"
  export HYPRLAND_INSTANCE_SIGNATURE=two
  [ "$(reloads)" -eq 0 ]
  echo three >"$HOME/.config/nova/hypr/input.lua"
  [ "$(reloads)" -eq 1 ]
}

@test "the watch is on both folders and on pacman's, in Nova's session alone, and Hyprland's own is off" {
  unit=$REPO_ROOT/data/hypr/systemd/nova-hyprland-config
  [ "$(sed -n 's/^PathChanged=//p' "$unit.path" | sort | paste -sd' ')" = "%h/.config/nova/hypr /usr/share/nova/default/hypr /var/lib/pacman" ]
  for file in "$unit.path" "$unit.service"; do
    [ "$(sed -n 's/^WantedBy=//p' "$file")" = nova-session.target ]
  done
  grep -qx 'ExecStart=/usr/lib/nova/bin/nova-hyprland-config-reload' "$unit.service"
  grep -q 'disable_autoreload = true' "$REPO_ROOT/data/hypr/behavior.lua"
}
