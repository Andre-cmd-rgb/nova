#!/usr/bin/env bats

# The launch helpers behind the app keys: a terminal app started in the
# default terminal under an app id of its own, or its window focused when it
# is open already; the default editor opened where it runs; the file manager;
# and the default terminal. What would start something is a stub that logs its
# arguments to $CALLS, one quoted word each.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/home/.config" CALLS="$SCRATCH/calls" CLIENTS="$SCRATCH/clients.json"
  unset HYPRLAND_INSTANCE_SIGNATURE
  mkdir -p "$HOME" "$SCRATCH/bin"
  stub hyprctl '[[ $1 != clients ]] || cat "$CLIENTS"'
  stub setsid
  stub nova-launch
  echo '[{"address": "0xa", "class": "org.nova.btop", "title": "btop"}]' >"$CLIENTS"
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
}

teardown() { teardown_scratch; }

# nova-launch-editor with only the stubs and Nova's commands on the PATH:
# this computer's own editors (VS Code, Text Editor) are not what a test
# installs.
editor_apart() { PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin" "$REPO_ROOT/src/cli/bin/nova-launch-editor" "$@"; }

stub() { # name [body]: logs "name 'arg'..." to $CALLS, then runs body
  printf '#!/bin/bash\n{ printf %%s %s; printf " %%q" "$@"; echo; } >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "tui: the app id is org.nova. and the command's own name, unless given" {
  nova-launch-tui /usr/bin/htop -d 5
  nova-launch-tui --app-id=x.y nvim -- "a b"
  [ "$(cat "$CALLS")" = 'setsid nova-launch -- xdg-terminal-exec --app-id=org.nova.htop -e /usr/bin/htop -d 5
setsid nova-launch -- xdg-terminal-exec --app-id=x.y -e nvim -- a\ b' ]
}

@test "tui: no command is the usage" {
  run nova-launch-tui --app-id=x.y
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-launch-tui [--app-id=<app-id>] <command> [args...]" ]
  [ ! -s "$CALLS" ]
}

@test "or focus: an open window is focused, and nothing started" {
  nova-launch-or-focus btop "nova-launch-tui btop"
  [ "$(cat "$CALLS")" = "hyprctl clients -j
hyprctl dispatch hl.dsp.focus\\(\\{\\ window\\ =\\ \\\"address:0xa\\\"\\ \\}\\)" ]
}

@test "or focus tui: a command of several words is started whole" {
  nova-launch-or-focus-tui htop -d 5
  nova-launch-or-focus-tui --app-id=org.nova.top htop "a b"
  [ "$(grep '^setsid' "$CALLS")" = 'setsid nova-launch-tui htop -d 5
setsid nova-launch-tui --app-id=org.nova.top htop a\ b' ]
}

@test "or focus tui: the window is found by the app id the launch gives it" {
  nova-launch-or-focus-tui btop
  fails grep -q '^setsid' "$CALLS"
  grep -qF 'address:0xa' "$CALLS"
}

@test "editor: a terminal editor in a new terminal, or this one, and others on their own" {
  write_file "$HOME/.local/state/nova/defaults/editor" $'nvim\n'
  stub nvim
  stub nova-launch-tui
  nova-launch-editor notes.txt
  nova-launch-editor --inline notes.txt
  write_file "$HOME/.local/state/nova/defaults/editor" $'code\n'
  stub code
  nova-launch-editor notes.txt
  [ "$(cat "$CALLS")" = 'nova-launch-tui nvim -- notes.txt
nvim -- notes.txt
setsid nova-launch -- code -- notes.txt' ]
}

# A fresh install has no code editor, and Text Editor: a word list, a copied
# text, opened in nano in a terminal there, as no editor was chosen.
@test "editor: none chosen, the first installed with a window, Text Editor, which comes with Nova, last" {
  stub gnome-text-editor
  editor_apart notes.txt
  stub zeditor
  editor_apart notes.txt
  [ "$(cat "$CALLS")" = 'setsid nova-launch -- gnome-text-editor -- notes.txt
setsid nova-launch -- zeditor -- notes.txt' ]
}

@test "editor: one chosen that is gone gives way the same, and nano where there is none" {
  write_file "$HOME/.local/state/nova/defaults/editor" $'not-an-editor\n'
  stub gnome-text-editor
  editor_apart notes.txt
  rm "$SCRATCH/bin/gnome-text-editor"
  stub nano
  editor_apart --inline notes.txt
  [ "$(cat "$CALLS")" = 'setsid nova-launch -- gnome-text-editor -- notes.txt
nano -- notes.txt' ]
}

# VS Code from Flathub has no command: it went unseen, and a folder's or a
# text's own "Open With" was the only way to it.
@test "editor: one from Flathub is offered, chosen and opened like any other, and opens text files too" {
  command -v gio >/dev/null || needs gio
  export XDG_DATA_HOME=$SCRATCH/data XDG_DATA_DIRS=$SCRATCH/share
  write_file "$SCRATCH/share/applications/com.visualstudio.code.desktop" \
    $'[Desktop Entry]\nType=Application\nName=Visual Studio Code\nExec=/usr/bin/true %F\nMimeType=text/plain;\n'
  stub nova-home
  stub nova-notification-send
  mkdir -p "$XDG_CONFIG_HOME"
  [[ $'\n'$(nova-default-editor --installed)$'\n' == *$'\ncode\n'* ]]
  nova-default-editor code
  [ "$(nova-default-editor)" = code ]
  grep -qx 'text/plain=com.visualstudio.code.desktop;*' "$XDG_CONFIG_HOME/mimeapps.list"
  grep -q "^nova-home adopt $XDG_CONFIG_HOME/mimeapps.list" "$CALLS"
  : >"$CALLS"
  editor_apart notes.txt
  [ "$(cat "$CALLS")" = 'setsid nova-launch -- com.visualstudio.code.desktop notes.txt' ]
}

@test "editor: one that is not installed is not set" {
  stub nova-notification-send
  stub kate
  PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin" nova-default-editor kate
  run nova-default-editor cursor
  [ "$status" -eq 1 ]
  [[ $output == *"Cursor is not installed" ]]
  [ "$(nova-default-editor)" = kate ]
}

# The app folders open in, as gio says it.
folders_open_in() { # entry, or none
  stub gio "echo 'Default application for “inode/directory”: $1'"
  [[ -n ${1:-} ]] || stub gio 'echo "No default applications for “inode/directory”"'
}

@test "file manager: Files in a new window, or the one you chose, in the home or the folder given" {
  folders_open_in org.gnome.Nautilus.desktop
  nova-launch-nautilus
  nova-launch-nautilus "$HOME/a b"
  folders_open_in org.kde.dolphin.desktop
  nova-launch-nautilus "$HOME/a b"
  folders_open_in ''
  nova-launch-nautilus
  [ "$(grep '^setsid' "$CALLS")" = "setsid nova-launch -- nautilus --new-window $HOME
setsid nova-launch -- nautilus --new-window $HOME/a\\ b
setsid nova-launch -- org.kde.dolphin.desktop $HOME/a\\ b
setsid nova-launch -- nautilus --new-window $HOME" ]
}

@test "file manager: in the home where no terminal is focused" {
  folders_open_in org.gnome.Nautilus.desktop
  nova-launch-nautilus-cwd
  grep -qxF "setsid nova-launch -- nautilus --new-window $HOME" "$CALLS"
}

@test "terminal: one chosen is kept in Nova's own list, through nova-home" {
  stub nova-home 'cat >"$SCRATCH/list"'
  stub nova-notification-send
  nova-default-terminal kitty
  grep -qxF "nova-home put $HOME/.config/nova-xdg-terminals.list" "$CALLS"
  [ "$(cat "$SCRATCH/list")" = kitty.desktop ]
  grep -q 'Kitty' "$CALLS"
  : >"$CALLS"
  run nova-default-terminal xterm
  [ "$status" -eq 2 ]
  [ ! -s "$CALLS" ]
}

@test "terminal: the default by its name, or its entry where Nova has no name for it" {
  stub xdg-terminal-exec 'echo org.kde.konsole.desktop:new-window'
  [ "$(nova-default-terminal)" = konsole ]
  stub xdg-terminal-exec 'echo org.example.Terminal.desktop'
  [ "$(nova-default-terminal)" = org.example.Terminal.desktop ]
}
