#!/usr/bin/env bats

# nova-app-library (src/shell/app-library): the desktop entries the menu
# leaves out, the ones that ask to run on the discrete GPU, and the file of
# each icon the shell names, from one run (services/hidden-entries.sh and a
# find of every icon until 12-07: tests/qml/app-library-parity-test.qml runs
# the old and the new on one tree). The folders it reads are anyone's to
# fill, so some of these are a stranger's files.

load ../test_helper

setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-app-library)
  else
    # Without cargo, a nova-app-library left in target/ would be of other code.
    export NOVA_APP_LIBRARY_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_APP_LIBRARY_UNBUILT:-} ]] || needs "cargo, to build nova-app-library"
  setup_scratch
  export HOME=$SCRATCH/home XDG_DATA_DIRS=$SCRATCH/system:$SCRATCH/flatpak
  mkdir -p "$HOME/.local/share/applications" "$SCRATCH/system/applications" \
    "$SCRATCH/flatpak/applications" "$SCRATCH/app"
  SCAN=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-app-library
  # A pacman database of the test's own, which knows no packages until a
  # test names some in $SCRATCH/owners ("<file> <package>"), $SCRATCH/deps
  # (the ones installed as dependencies) and $SCRATCH/nova-deps (what Nova
  # needs); scan() makes it from them, with nova in it unless
  # $SCRATCH/no-nova is there.
  : >"$SCRATCH/owners"
  : >"$SCRATCH/deps"
  : >"$SCRATCH/nova-deps"
  export NOVA_PACMAN_DB=$SCRATCH/pacman-local
  unset NOVA_PACMAN_CONF
}

teardown() { teardown_scratch; }

# The database, as pacman would have it with the packages the files name,
# then the scan, the icon names in $SCRATCH/names (a line each) on stdin.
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
  touch "$SCRATCH/names"
  run "$SCAN" "$@" < <(tr '\n' '\0' <"$SCRATCH/names"; printf '\0')
}

# The IDs of one list (hidden or discrete), sorted, on a line.
list() { # name output
  jq -r ".$1[]" <<<"$2" | sort | tr '\n' ' '
}

# The file found for an icon name, or nothing.
icon() { # name output
  jq -r --arg name "$1" '.icons[$name] // empty' <<<"$2"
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
  [ "$output" = '{"hidden":["org.game.Game"],"discrete":["org.game.Game"],"icons":{}}' ]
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
  [ "$(jq '[.hidden[] | select(. == "helper-hidden-too")] | length' <<<"$output")" -eq 1 ]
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
  [ "$(list hidden "$output")" = "" ]
}

@test "hidden: pacman's database is where pacman.conf says, an Include's DBPath among it" {
  entry "$SCRATCH/system" lstopo
  printf '%s\n' "$SCRATCH/system/applications/lstopo.desktop hwloc" >"$SCRATCH/owners"
  echo hwloc >"$SCRATCH/deps"
  echo nautilus >"$SCRATCH/nova-deps"
  mkdir -p "$SCRATCH/conf.d" "$SCRATCH/db"
  printf '[options]\nInclude = %s/conf.d/*.conf\n' "$SCRATCH" >"$SCRATCH/pacman.conf"
  printf '[options]\n  DBPath   = %s/db/  # where it is\nDBPath = /var/lib/pacman/\n' "$SCRATCH" >"$SCRATCH/conf.d/10-db.conf"
  NOVA_PACMAN_DB=$SCRATCH/db/local scan Hyprland
  unset NOVA_PACMAN_DB
  NOVA_PACMAN_CONF=$SCRATCH/pacman.conf run "$SCAN" Hyprland </dev/null
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "lstopo " ]
}

@test "icons: the first SVG, else the biggest PNG, of an app's, a device's, a category's or a legacy folder" {
  local share=$SCRATCH/system/icons
  for s in 16x16 128x128 48x48@2x 22x22; do mkdir -p "$share/hicolor/$s/apps"; : >"$share/hicolor/$s/apps/sized.png"; done
  for s in 32 64 48; do mkdir -p "$share/breeze/apps/$s"; : >"$share/breeze/apps/$s/breezy.png"; done
  mkdir -p "$HOME/.local/share/icons/hicolor/256x256/apps" "$share/hicolor/scalable/apps" "$share/hicolor/scalable/devices" \
    "$share/hicolor/scalable/actions" "$share/AdwaitaLegacy/legacy" "$HOME/.icons/default/categories"
  : >"$HOME/.local/share/icons/hicolor/256x256/apps/both.png"
  : >"$share/hicolor/scalable/apps/both.svg"
  : >"$share/hicolor/scalable/devices/printer.svg"
  : >"$share/AdwaitaLegacy/legacy/utilities-terminal.png"
  : >"$HOME/.icons/default/categories/applications-system.svg"
  : >"$share/hicolor/scalable/actions/nova-zoom.svg"
  : >"$share/hicolor/scalable/apps/unasked.svg"
  printf '%s\n' sized breezy both printer utilities-terminal applications-system nova-zoom nova-none >"$SCRATCH/names"
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(icon sized "$output")" = "$share/hicolor/128x128/apps/sized.png" ]
  [ "$(icon breezy "$output")" = "$share/breeze/apps/64/breezy.png" ]
  [ "$(icon both "$output")" = "$share/hicolor/scalable/apps/both.svg" ]
  [ "$(icon printer "$output")" = "$share/hicolor/scalable/devices/printer.svg" ]
  [ "$(icon utilities-terminal "$output")" = "$share/AdwaitaLegacy/legacy/utilities-terminal.png" ]
  [ "$(icon applications-system "$output")" = "$HOME/.icons/default/categories/applications-system.svg" ]
  # An action's icon is no app's ("zoom" was Hardware Locality's), and only
  # the names asked for are answered.
  [ "$(jq -c '.icons | keys' <<<"$output")" = '["applications-system","both","breezy","printer","sized","utilities-terminal"]' ]
}

@test "icons: a Flatpak's icon, a link out of the folders, is given as the link; a theme that is a link is not read" {
  mkdir -p "$SCRATCH/flatpak/icons/hicolor/scalable/apps" "$SCRATCH/app/icons/apps" "$HOME/.local/share/icons"
  : >"$SCRATCH/app/icons/apps/org.app.Flat.svg"
  : >"$SCRATCH/app/icons/apps/elsewhere.svg"
  ln -s "$SCRATCH/app/icons/apps/org.app.Flat.svg" "$SCRATCH/flatpak/icons/hicolor/scalable/apps/org.app.Flat.svg"
  ln -s "$SCRATCH/app/icons" "$HOME/.local/share/icons/Linked"
  printf '%s\n' org.app.Flat elsewhere >"$SCRATCH/names"
  scan Hyprland
  [ "$status" -eq 0 ]
  [ "$(icon org.app.Flat "$output")" = "$SCRATCH/flatpak/icons/hicolor/scalable/apps/org.app.Flat.svg" ]
  [ "$(icon elsewhere "$output")" = "" ]
}

@test "untrusted: no link is followed out of a folder, and a FIFO, a loop or a huge entry holds nothing up" {
  local apps=$HOME/.local/share/applications
  mkdir -p "$SCRATCH/outside"
  entry "$SCRATCH/system" plain
  printf '[Desktop Entry]\nNoDisplay=true\n' >"$SCRATCH/outside/out.desktop"
  ln -s "$SCRATCH/outside" "$apps/outside"
  ln -s / "$apps/root"
  ln -s . "$apps/loop"
  mkfifo "$apps/fifo.desktop" "$SCRATCH/fifo"
  ln -s "$SCRATCH/fifo" "$apps/to-fifo.desktop"
  ln -s /dev/zero "$apps/zero.desktop"
  # 2 GB that take no room, and a NoDisplay past the 1 MiB read of an entry.
  truncate -s 2G "$apps/huge.desktop"
  { printf '[Desktop Entry]\n'; head -c 2000000 /dev/zero | tr '\0' x; printf '\nNoDisplay=true\n'; } >"$apps/long.desktop"
  run timeout 10 "$SCAN" Hyprland </dev/null
  [ "$status" -eq 0 ]
  [ "$(list hidden "$output")" = "" ]
}

@test "untrusted: a name's newlines, quotes and escapes are only its text, in JSON" {
  local apps=$HOME/.local/share/applications odd=$'new\nline "quoted" \\ \e[31m\t'
  printf '[Desktop Entry]\nNoDisplay=true\n' >"$apps/$odd.desktop"
  mkdir -p "$SCRATCH/system/icons/hicolor/scalable/apps"
  : >"$SCRATCH/system/icons/hicolor/scalable/apps/$odd.svg"
  # A name the shell hands over may hold anything but a NUL; one with a /
  # is no icon name.
  printf '%s\0../escape\0\0' "$odd" >"$SCRATCH/odd-names"
  run "$SCAN" Hyprland <"$SCRATCH/odd-names"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [ "$(jq -r '.hidden[0]' <<<"$output")" = "$odd" ]
  [ "$(jq -r --arg name "$odd" '.icons[$name]' <<<"$output")" = "$SCRATCH/system/icons/hicolor/scalable/apps/$odd.svg" ]
  [ "$(jq '.icons | length' <<<"$output")" -eq 1 ]
}

@test "the names end at an empty one: the shell keeps stdin open" {
  printf '%s\n' a >"$SCRATCH/names"
  mkdir -p "$SCRATCH/system/icons/hicolor/scalable/apps"
  : >"$SCRATCH/system/icons/hicolor/scalable/apps/a.svg"
  mkfifo "$SCRATCH/stdin"
  # The writer holds the FIFO open for 30 s after the names.
  { printf 'a\0\0'; exec sleep 30; } >"$SCRATCH/stdin" 3>&- &
  local writer=$!
  run timeout 10 "$SCAN" Hyprland <"$SCRATCH/stdin"
  kill "$writer" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ "$(icon a "$output")" = "$SCRATCH/system/icons/hicolor/scalable/apps/a.svg" ]
}
