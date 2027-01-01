#!/usr/bin/env bats

# nova-display-text-size: the one text size, in the shell's settings and, in
# Nova's own settings database, GTK's.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls DCONF_PROFILE=/usr/share/nova/dconf/profile
  unset DISPLAY
  mkdir -p "$SCRATCH/bin" "$HOME/.config/nova"
  # A set or a reset counts only in the database of Nova's look.
  stub gsettings '[[ $1 == get || $DCONF_PROFILE == /usr/share/nova/dconf/look ]] || exit 1
echo "gsettings $*" >>"$CALLS"; [[ $1 != get ]] || echo "'"'Source Sans 3 11'"'"'
  stub nova-theme-apply 'echo "nova-theme-apply $*" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

size() { nova-display-text-size "$@"; }
toml() { cat "$HOME/.config/nova/shell.toml"; }

@test "a size is the shell's base size, and GTK's factor on a whole point, which the terminals take" {
  [ "$(size)" = "12 px" ]
  size 16
  [ "$(toml)" = $'[font]\nbase-size = 16' ]
  [ "$(size)" = "16 px" ]
  [ "$(tail -n 2 "$CALLS")" = 'gsettings set org.gnome.desktop.interface text-scaling-factor 1.3636
nova-theme-apply terminals qt' ]
}

@test "the usual size, or reset, takes it all out again" {
  for usual in 12 reset; do
    printf '[font]\nbase-size = 14\nfamily = "Inter"\n' >"$HOME/.config/nova/shell.toml"
    size "$usual"
    [ "$(toml)" = $'[font]\nfamily = "Inter"' ]
    [ "$(tail -n 2 "$CALLS" | head -n 1)" = 'gsettings reset org.gnome.desktop.interface text-scaling-factor' ]
  done
}

@test "other desktops' apps keep their size" {
  DCONF_PROFILE='' size 16
  [ "$(size)" = "16 px" ]
  [ ! -e "$CALLS" ]
}

@test "the base size goes where [font] has it, or at the end of [font], and nothing else moves" {
  printf '# mine\n[bar]\nheight = 30\n\n[font]\nfamily = "Inter"\nbase-size = 12 # was\n\n[osd]\nwide = true\n' >"$HOME/.config/nova/shell.toml"
  size 14
  [ "$(toml)" = $'# mine\n[bar]\nheight = 30\n\n[font]\nfamily = "Inter"\nbase-size = 14\n\n[osd]\nwide = true' ]
  printf '[font]\nfamily = "Inter"\n\n[osd]\nwide = true' >"$HOME/.config/nova/shell.toml"
  size 15
  [ "$(toml)" = $'[font]\nfamily = "Inter"\nbase-size = 15\n\n[osd]\nwide = true' ]
  printf '[bar]\nheight = 30\n' >"$HOME/.config/nova/shell.toml"
  size 10
  [ "$(toml)" = $'[bar]\nheight = 30\n\n[font]\nbase-size = 10' ]
}

@test "a shell.toml kept elsewhere stays a link to it" {
  ln -s "$SCRATCH/dotfiles.toml" "$HOME/.config/nova/shell.toml"
  size 14
  [ -L "$HOME/.config/nova/shell.toml" ]
  [ "$(<"$SCRATCH/dotfiles.toml")" = $'[font]\nbase-size = 14' ]
}

@test "a size out of range, or anything else, is refused" {
  for wrong in 8 21 big 1.5; do
    run size "$wrong"
    [ "$status" -eq 2 ] || { echo "took $wrong"; return 1; }
  done
  [ ! -e "$HOME/.config/nova/shell.toml" ]
}
