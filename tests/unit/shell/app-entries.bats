#!/usr/bin/env bats

# services/hidden-entries.sh: the desktop entries the menu leaves out, and
# the ones that ask to run on the discrete GPU, from one read of them.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_DATA_DIRS=$SCRATCH/system:$SCRATCH/flatpak
  mkdir -p "$HOME/.local/share/applications" "$SCRATCH/system/applications" \
    "$SCRATCH/flatpak/applications" "$SCRATCH/app"
  SCAN=$REPO_ROOT/src/shell/services/hidden-entries.sh
  # A pacman database of the test's own, which knows no packages until a
  # test names some in $SCRATCH/owners ("<file> <package>"), $SCRATCH/deps
  # (the ones installed as dependencies) and $SCRATCH/nova-deps (what Nova
  # needs); scan() makes it from them, with nova in it unless
  # $SCRATCH/no-nova is there. Read through the tree's nova-pacman-local.
  : >"$SCRATCH/owners"
  : >"$SCRATCH/deps"
  : >"$SCRATCH/nova-deps"
  export NOVA_PACMAN_DB=$SCRATCH/pacman-local NOVA_PACMAN_LOCAL=$REPO_ROOT/src/cli/nova-pacman-local
}

teardown() { teardown_scratch; }

# The database, as pacman would have it with the packages the files name,
# then the scan.
scan() { # desktops
  local db=$NOVA_PACMAN_DB file package
  local -A owned=()
  rm -rf "$db"
  mkdir -p "$db"
  while read -r file package; do owned[$package]+="${file#/}"$'\n'; done <"$SCRATCH/owners"
  while read -r package; do owned[$package]+=""; done <"$SCRATCH/deps"
  for package in "${!owned[@]}"; do
    mkdir -p "$db/$package-1.0-1"
    { printf '%%NAME%%\n%s\n\n%%VERSION%%\n1.0-1\n\n' "$package"
      if grep -qx -- "$package" "$SCRATCH/deps"; then printf '%%REASON%%\n1\n\n'; fi
    } >"$db/$package-1.0-1/desc"
    printf '%%FILES%%\n%s\n' "${owned[$package]}" >"$db/$package-1.0-1/files"
  done
  if [[ ! -e $SCRATCH/no-nova ]]; then
    mkdir -p "$db/nova-1.0.0-1"
    { printf '%%NAME%%\nnova\n\n%%VERSION%%\n1.0.0-1\n\n%%DEPENDS%%\n'; cat "$SCRATCH/nova-deps"; echo; } >"$db/nova-1.0.0-1/desc"
  fi
  run bash "$SCAN" "$@"
}

# The IDs of one list (hidden or discrete), sorted, on a line.
list() { # name output
  sed -n "s/^$1 //p" <<<"$2" | sort | tr '\n' ' '
}

entry() { # dir id lines...
  local dir=$1 id=$2
  shift 2
  printf '[Desktop Entry]\nType=Application\nName=%s\n' "$id" >"$dir/applications/$id.desktop"
  printf '%s\n' "$@" >>"$dir/applications/$id.desktop"
}

@test "hidden: NoDisplay, Hidden, and OnlyShowIn or NotShowIn for this desktop" {
  entry "$SCRATCH/system" shown
  entry "$SCRATCH/system" nodisplay NoDisplay=true
  entry "$SCRATCH/system" gone Hidden=true
  entry "$SCRATCH/system" elsewhere 'OnlyShowIn=GNOME;KDE;'
  entry "$SCRATCH/system" here 'OnlyShowIn=GNOME;Hyprland;'
  entry "$SCRATCH/system" not-here 'NotShowIn=Hyprland;'
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "elsewhere gone nodisplay not-here " ]
  [ "$(list discrete "$output")" = "" ]
}

@test "the first directory to have an ID wins, and Flatpak's linked entries count" {
  entry "$SCRATCH/system" editor NoDisplay=true
  entry "$HOME/.local/share" editor
  printf '[Desktop Entry]\nName=Game\nNoDisplay=true\nPrefersNonDefaultGPU=true\n' >"$SCRATCH/app/org.game.Game.desktop"
  ln -s "$SCRATCH/app/org.game.Game.desktop" "$SCRATCH/flatpak/applications/org.game.Game.desktop"
  ln -s "$SCRATCH/app/missing.desktop" "$SCRATCH/flatpak/applications/broken.desktop"
  scan Hyprland
  [ "$output" = "hidden org.game.Game"$'\n'"discrete org.game.Game" ]
}

@test "discrete: PrefersNonDefaultGPU or KDE's key, true, in the entry's own section" {
  entry "$SCRATCH/system" steam PrefersNonDefaultGPU=true
  entry "$SCRATCH/system" kde-game X-KDE-RunOnDiscreteGpu=true
  entry "$SCRATCH/system" plain
  entry "$SCRATCH/system" says-no PrefersNonDefaultGPU=false
  entry "$SCRATCH/system" in-action '[Desktop Action big]' PrefersNonDefaultGPU=true
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(list discrete "$output")" = "kde-game steam " ]
  [ "$(list hidden "$output")" = "" ]
}

@test "hidden: a helper, which came only as a dependency of another app and not of Nova" {
  entry "$SCRATCH/system" lstopo
  entry "$SCRATCH/system" kdenlive
  entry "$SCRATCH/system" files
  entry "$SCRATCH/system" helper-hidden-too NoDisplay=true
  entry "$HOME/.local/share" mine
  printf '%s\n' "$SCRATCH/system/applications/lstopo.desktop hwloc" \
    "$SCRATCH/system/applications/kdenlive.desktop kdenlive" \
    "$SCRATCH/system/applications/files.desktop nautilus" \
    "$SCRATCH/system/applications/helper-hidden-too.desktop hwloc" >"$SCRATCH/owners"
  printf '%s\n' hwloc nautilus >"$SCRATCH/deps"
  printf '%s\n' 'nautilus>=49' gum >"$SCRATCH/nova-deps"
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "helper-hidden-too lstopo " ]
  [ "$(grep -c helper-hidden-too <<<"$output")" -eq 1 ]
}

@test "hidden: the helpers are read from pacman's database, and pacman is never run" {
  # pacman, asked anything, starts gpgconf, gpg and gpgsm seven times in all;
  # the scan runs at each change of the installed apps.
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho "pacman $*" >>"%s/pacman-ran"\nexit 1\n' "$SCRATCH" >"$SCRATCH/bin/pacman"
  chmod +x "$SCRATCH/bin/pacman"
  entry "$SCRATCH/system" lstopo
  printf '%s\n' "$SCRATCH/system/applications/lstopo.desktop hwloc" >"$SCRATCH/owners"
  echo hwloc >"$SCRATCH/deps"
  echo nautilus >"$SCRATCH/nova-deps"
  PATH=$SCRATCH/bin:$PATH scan Hyprland
  [ "$(list hidden "$output")" = "lstopo " ]
  [ ! -e "$SCRATCH/pacman-ran" ]
}

@test "hidden: an app installed by name is shown, beside helpers that are hidden" {
  entry "$SCRATCH/system" lstopo
  entry "$SCRATCH/system" gimp
  printf '%s\n' "$SCRATCH/system/applications/lstopo.desktop hwloc" \
    "$SCRATCH/system/applications/gimp.desktop gimp" >"$SCRATCH/owners"
  printf '%s\n' hwloc babl >"$SCRATCH/deps"
  echo nautilus >"$SCRATCH/nova-deps"
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "lstopo " ]
}

@test "hidden: no helper at all while pacman's database does not say what Nova needs" {
  entry "$SCRATCH/system" files
  entry "$SCRATCH/system" lstopo
  printf '%s\n' "$SCRATCH/system/applications/files.desktop nautilus" \
    "$SCRATCH/system/applications/lstopo.desktop hwloc" >"$SCRATCH/owners"
  printf '%s\n' nautilus hwloc >"$SCRATCH/deps"
  # As while pacman updates the nova package: no folder for it.
  touch "$SCRATCH/no-nova"
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}
