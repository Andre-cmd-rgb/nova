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
  # A pacman of the test's own, which knows no packages until a test names
  # some in $SCRATCH/owners ("<file> <package>"), $SCRATCH/deps (the ones
  # installed as dependencies) and $SCRATCH/nova-deps (what Nova needs).
  mkdir -p "$SCRATCH/bin"
  : >"$SCRATCH/owners"
  : >"$SCRATCH/deps"
  : >"$SCRATCH/nova-deps"
  cat >"$SCRATCH/bin/pacman" <<'PACMAN'
#!/bin/bash
case $1 in
  -Qqd) cat "$SCRATCH/deps" ;;
  -Qi) [[ $2 == nova ]] || exit 1
    printf 'Name            : nova\nDepends On      : %s\nOptional Deps   : None\n' "$(tr '\n' ' ' <"$SCRATCH/nova-deps")" ;;
  -Qo) shift 2
    for file in "$@"; do
      package=$(awk -v f="$file" '$1 == f { print $2 }' "$SCRATCH/owners")
      if [[ -n $package ]]; then echo "$file is owned by $package 1.0-1"
      else echo "error: No package owns $file" >&2; fi
    done ;;
  *) exit 1 ;;
esac
PACMAN
  chmod +x "$SCRATCH/bin/pacman"
  export SCRATCH PATH=$SCRATCH/bin:$PATH
}

teardown() { teardown_scratch; }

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
  run bash "$SCAN" Hyprland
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
  run bash "$SCAN" Hyprland
  [ "$output" = "hidden org.game.Game"$'\n'"discrete org.game.Game" ]
}

@test "discrete: PrefersNonDefaultGPU or KDE's key, true, in the entry's own section" {
  entry "$SCRATCH/system" steam PrefersNonDefaultGPU=true
  entry "$SCRATCH/system" kde-game X-KDE-RunOnDiscreteGpu=true
  entry "$SCRATCH/system" plain
  entry "$SCRATCH/system" says-no PrefersNonDefaultGPU=false
  entry "$SCRATCH/system" in-action '[Desktop Action big]' PrefersNonDefaultGPU=true
  run bash "$SCAN" Hyprland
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
  run bash "$SCAN" Hyprland
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "helper-hidden-too lstopo " ]
  [ "$(grep -c helper-hidden-too <<<"$output")" -eq 1 ]
}

@test "hidden: an app installed by name is shown, beside helpers that are hidden" {
  entry "$SCRATCH/system" lstopo
  entry "$SCRATCH/system" gimp
  printf '%s\n' "$SCRATCH/system/applications/lstopo.desktop hwloc" \
    "$SCRATCH/system/applications/gimp.desktop gimp" >"$SCRATCH/owners"
  printf '%s\n' hwloc babl >"$SCRATCH/deps"
  echo nautilus >"$SCRATCH/nova-deps"
  run bash "$SCAN" Hyprland
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "lstopo " ]
}

@test "hidden: no helper at all while pacman does not say what Nova needs" {
  entry "$SCRATCH/system" files
  entry "$SCRATCH/system" lstopo
  printf '%s\n' "$SCRATCH/system/applications/files.desktop nautilus" \
    "$SCRATCH/system/applications/lstopo.desktop hwloc" >"$SCRATCH/owners"
  printf '%s\n' nautilus hwloc >"$SCRATCH/deps"
  # As while pacman updates the nova package: no entry for it.
  sed -i 's/^  -Qi) \[\[ $2 == nova \]\] || exit 1$/  -Qi) exit 1/' "$SCRATCH/bin/pacman"
  grep -q '^  -Qi) exit 1' "$SCRATCH/bin/pacman"
  run bash "$SCAN" Hyprland
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}
