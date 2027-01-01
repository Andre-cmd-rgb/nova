#!/usr/bin/env bats

# The welcome's command, and that the docs and the website say what is so.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls" NOVA_SESSIONS="$SCRATCH/share"
  unset XDG_STATE_HOME XDG_CONFIG_HOME
  mkdir -p "$HOME" "$SCRATCH/bin"
  printf '#!/bin/bash\necho "$*" >>"$CALLS"\necho "${SHELL_ANSWER:-ok}"\n' >"$SCRATCH/bin/nova-shell"
  chmod +x "$SCRATCH/bin/nova-shell"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

welcome() { "$REPO_ROOT/src/cli/bin/nova-welcome" "$@"; }

@test "the first login opens the welcome, and no login after it" {
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = 'shell summon nova.welcome {}' ]
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 1 ]
  # Asked for, it opens all the same.
  run welcome
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 2 ]
}

@test "a welcome that could not be shown is shown at the next login" {
  SHELL_ANSWER=unknown run welcome first
  [ "$status" -eq 1 ]
  [[ $output == *"is the shell running?"* ]]
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 2 ]
}

@test "the computer's other desktops are named as people know them, Nova and its Hyprland left out" {
  run welcome others
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  mkdir -p "$NOVA_SESSIONS"/{wayland-sessions,xsessions}
  for entry in "wayland-sessions/nova|Nova" "wayland-sessions/hyprland|Hyprland" "wayland-sessions/hyprland-uwsm|Hyprland (uwsm-managed)" \
    "wayland-sessions/plasma|Plasma (Wayland)" "xsessions/plasmax11|Plasma (X11)" "wayland-sessions/cosmic|COSMIC"; do
    printf '[Desktop Entry]\nName=%s\nName[it]=Altro\nExec=true\n' "${entry#*|}" >"$NOVA_SESSIONS/${entry%|*}.desktop"
  done
  run welcome others
  [ "$output" = $'COSMIC\nKDE Plasma' ]
  # Somebody's own Hyprland, which has settings.
  mkdir -p "$HOME/.config/hypr"
  run welcome others
  [ "$output" = $'COSMIC\nHyprland\nKDE Plasma' ]
}
