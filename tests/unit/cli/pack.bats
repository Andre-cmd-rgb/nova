#!/usr/bin/env bats

# nova pack and unpack: what goes along from one home to another, and
# what stays. pacman, flatpak and nova-theme are stubs; nova-theme's calls are
# logged to $CALLS.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" NOVA_PATH="$SCRATCH/share" NOVA_DMI_PATH="$SCRATCH/dmi" PICTURE="$SCRATCH/My beach.jpg"
  mkdir -p "$SCRATCH"/{bin,share,dmi,old,new}
  echo 'Laptop 14' >"$NOVA_DMI_PATH/product_name"
  echo beach >"$PICTURE"
  : >"$CALLS"
  stub nova-theme 'echo "$*" >>"$CALLS"
case $* in current) echo nord ;; "bg current") echo "$PICTURE" ;; "bg add"*) cat "${@: -1}" >>"$CALLS" ;; esac'
  # On the old computer kate and firefox have a window, and ripgrep has none.
  stub pacman 'case $1 in
  -Qqe) printf "%s\n" ripgrep kate firefox mine-git ;;
  -Qqo) printf "%s\n" kate firefox mine-git base ;;
  -Qgq) echo kate ;;
  -Qq) echo ripgrep ;;
  -Slq) printf "%s\n" firefox kate ripgrep ;;
esac'
  stub flatpak '[[ $HOME != */old ]] || echo org.example.Chess'
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"

  export HOME="$SCRATCH/old"
  put .config/nova/shell.json '{"bar":"mine"}'
  put .config/nova/hypr/bindings.lua '-- my keys'
  put .local/share/nova/calendar/home.ics 'a birthday'
  put .local/state/nova/input.json '{"caps":"escape"}'
  put .local/state/nova/monitors.json '{"eDP-1":{}}'
  put .local/state/nova/toggles/bar-off ''
  put .local/state/nova/toggles/hypr/window-no-gaps.lua ''
  put .local/state/nova/toggles/hypr/internal-monitor-disable.lua ''
  put .local/state/nova/clipboard-history.json 'a password'
  put .local/state/nova/home/list 'file .bashrc'
  ln -s '#8c8c8c' "$HOME/.local/state/nova/accent"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

put() { mkdir -p "$HOME/$(dirname "$1")"; printf '%s\n' "$2" >"$HOME/$1"; }

@test "the file is for its owner alone, and has nothing copied, switched off for now or kept for nova remove" {
  run nova-pack "$SCRATCH"
  [ "$status" -eq 0 ]
  file="$SCRATCH/Nova-$(date +%F).tar.gz"
  [[ $output == *"$file"* ]]
  [ "$(stat -c %a "$file")" = 600 ]
  run tar -tzf "$file"
  [[ $output == *bindings.lua* ]]
  [[ $output == *window-no-gaps* ]]
  [[ $output != *clipboard* ]]
  [[ $output != *internal-monitor* ]]
  [[ $output != *state/home* ]]
}

@test "on another computer everything is as it was, and what was there is kept" {
  nova-pack "$SCRATCH/mine.tar.gz"
  export HOME="$SCRATCH/new"
  put .config/nova/shell.json '{"bar":"new"}'
  : >"$CALLS"
  run nova-unpack "$SCRATCH/mine.tar.gz"
  [ "$status" -eq 0 ]
  diff "$SCRATCH/old/.config/nova/shell.json" "$HOME/.config/nova/shell.json"
  diff "$SCRATCH/old/.config/nova/hypr/bindings.lua" "$HOME/.config/nova/hypr/bindings.lua"
  diff "$SCRATCH/old/.local/share/nova/calendar/home.ics" "$HOME/.local/share/nova/calendar/home.ics"
  [ -e "$HOME/.local/state/nova/toggles/bar-off" ]
  [ -e "$HOME/.local/state/nova/monitors.json" ]
  [ "$(readlink "$HOME/.local/state/nova/accent")" = '#8c8c8c' ]
  grep -x 'set nord' "$CALLS"
  grep -x 'bg add --set -- .*/My beach.jpg' "$CALLS"
  grep -x beach "$CALLS"
  # Only what has a window, is not KDE's, and is not here.
  [[ $output == *"sudo pacman -S firefox"$'\n'* ]]
  [[ $output == *"flatpak install flathub org.example.Chess"* ]]
  [[ $output == *"not in CachyOS's repositories: mine-git"* ]]
  # The way back, which is a file that is replaced as it is read.
  run nova-unpack "$HOME/.local/state/nova/before-unpack.tar.gz"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.config/nova/shell.json")" = '{"bar":"new"}' ]
}

@test "the displays of another model stay as they are, and one of Nova's wallpapers goes by its name" {
  export PICTURE="$NOVA_PATH/wallpapers/nord.jpg"
  nova-pack "$SCRATCH/mine.tar.gz"
  echo 'Tower 9' >"$NOVA_DMI_PATH/product_name"
  export HOME="$SCRATCH/new"
  run nova-unpack "$SCRATCH/mine.tar.gz"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/state/nova/monitors.json" ]
  [ -e "$HOME/.local/state/nova/input.json" ]
  grep -x "bg set $PICTURE" "$CALLS"
}

@test "another file changes nothing" {
  export HOME="$SCRATCH/new"
  echo hello >"$SCRATCH/letter.tar.gz"
  for file in "$SCRATCH/letter.tar.gz" "$SCRATCH/none.tar.gz"; do
    run nova-unpack "$file"
    [ "$status" -eq 1 ]
    [[ $output == *"$file"* ]]
  done
  [ -z "$(ls -A "$HOME")" ]
}
