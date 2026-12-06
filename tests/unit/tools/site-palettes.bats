#!/usr/bin/env bats

# tools/site-palettes: each wallpaper of the site's list gets the palette
# Nova's own `nova-theme palette` gives its picture, from a stand-in here, and
# a write that fails leaves the palette there whole. nova-theme runs sealed
# from the caller's session, reading the pictures through the tree's own
# nova-sandboxed.

load ../test_helper

setup() {
  setup_scratch
  ROOT=$SCRATCH/root
  WALLS=$SCRATCH/walls
  mkdir -p "$ROOT/usr/lib/nova/bin" "$ROOT/usr/share/nova/wallpapers" "$WALLS"
  # palette <picture> [light|dark]; none for broken.jpg. Like the real one, it
  # makes its sample in $XDG_RUNTIME_DIR/nova, and it says in the palette
  # what it was run with.
  cat >"$ROOT/usr/lib/nova/bin/nova-theme" <<'STUB'
#!/bin/bash
[[ $1 == palette && ${2##*/} != broken.jpg ]] || exit 1
mkdir -p "$XDG_RUNTIME_DIR/nova" && touch "$XDG_RUNTIME_DIR/nova/sample.$$.making"
printf '# made by the stand-in\nmode = "%s"\nasked = "%s"\npicture = "%s"\nbackground = "#101010"\nforeground = "#f0f0f0"\n' "${3:-dark}" "${3:-}" "$2"
printf 'sandboxed = "%s"\nhome = "%s"\nruntime = "%s"\nruntime-mode = "%s"\n' \
  "${NOVA_SANDBOXED-}" "${HOME-}" "${XDG_RUNTIME_DIR-}" "$(stat -c %a "$XDG_RUNTIME_DIR")"
printf 'config = "%s"\nbus = "%s"\ndisplay = "%s%s"\n' \
  "${XDG_CONFIG_HOME-}" "${DBUS_SESSION_BUS_ADDRESS-}" "${WAYLAND_DISPLAY-}" "${DISPLAY-}"
STUB
  chmod +x "$ROOT/usr/lib/nova/bin/nova-theme"
  touch "$ROOT/usr/share/nova/wallpapers/"{nord+wave,adaptive,broken}.jpg
  printf '%s\n' '# The site'"'"'s wallpapers.' 'adaptive|Adaptive|Its words' 'nord+wave|Nord|Its words' >"$WALLS/list"
}

teardown() { teardown_scratch; }

palettes() { "$REPO_ROOT/tools/site-palettes" --root "$ROOT" --dir "$WALLS" "$@"; }

# The value of <key> in a palette the stand-in wrote.
said() { sed -n "s/^$1 = \"\\(.*\\)\"$/\\1/p" "$2"; }

@test "each listed wallpaper gets the palette Nova picks for its picture, and the first its dark and light ones" {
  run palettes
  [ "$status" -eq 0 ]
  [[ $output == *"wrote palettes for 2 wallpapers"* ]]
  # Another wallpaper: no mode asked, as Nova picks it, of the tree's own
  # picture.
  [ -f "$WALLS/nord+wave.colors.toml" ]
  [ -z "$(said asked "$WALLS/nord+wave.colors.toml")" ]
  [ "$(said picture "$WALLS/nord+wave.colors.toml")" = "$ROOT/usr/share/nova/wallpapers/nord+wave.jpg" ]
  [ ! -e "$WALLS/nord+wave.dark.colors.toml" ]
  [ ! -e "$WALLS/nord+wave.light.colors.toml" ]
  # The opening one, the first of the list: each mode asked for, whichever
  # Nova would pick.
  [ "$(said asked "$WALLS/adaptive.dark.colors.toml")" = dark ]
  [ "$(said asked "$WALLS/adaptive.light.colors.toml")" = light ]
  [ ! -e "$WALLS/adaptive.colors.toml" ]
  # Its comment is the tool's, not the stand-in's.
  fails grep -q 'stand-in' "$WALLS/nord+wave.colors.toml"
  grep -qx "# The adaptive theme's dark colors over Nova's wallpaper adaptive.jpg, as \`nova theme palette\` gives them." "$WALLS/adaptive.dark.colors.toml"
  [ -z "$(find "$WALLS" -name '*.colors.toml.*')" ]
}

@test "a list saved without a newline at its end keeps its last wallpaper's palette" {
  printf '%s' "$(cat "$WALLS/list")" >"$WALLS/list.new"
  mv "$WALLS/list.new" "$WALLS/list"
  [ "$(tail -n 1 "$WALLS/list")" = 'nord+wave|Nord|Its words' ]
  run palettes
  [ "$status" -eq 0 ]
  [[ $output == *"wrote palettes for 2 wallpapers"* ]]
  [ -f "$WALLS/nord+wave.colors.toml" ]
}

@test "a wallpaper the tree does not have, or a list naming none, fails" {
  printf '%s\n' 'adaptive|Adaptive|Its words' 'coast|Coast|Its words' >"$WALLS/list"
  run palettes
  [ "$status" -ne 0 ]
  [[ $output == *"no wallpaper $ROOT/usr/share/nova/wallpapers/coast.jpg (make install-wallpapers DESTDIR=<dir>)"* ]]
  printf '# none\n' >"$WALLS/list"
  run palettes
  [ "$status" -ne 0 ]
  [[ $output == *"names no wallpaper"* ]]
  rm "$WALLS/list"
  run palettes
  [ "$status" -ne 0 ]
  [[ $output == *"has no list of the site's wallpapers"* ]]
}

@test "a palette of a wallpaper no longer listed goes, once the others are written, and only then" {
  # From an earlier list: nord+wave the opening one, and aurora in it.
  touch "$WALLS/nord+wave.dark.colors.toml" "$WALLS/nord+wave.light.colors.toml" "$WALLS/adaptive.colors.toml" "$WALLS/aurora.colors.toml"
  # A run that fails removes none of them.
  printf '%s\n' 'broken|Broken|Its words' >>"$WALLS/list"
  run palettes
  [ "$status" -ne 0 ]
  [ -e "$WALLS/nord+wave.dark.colors.toml" ]
  [ -e "$WALLS/nord+wave.light.colors.toml" ]
  [ -e "$WALLS/adaptive.colors.toml" ]
  [ -e "$WALLS/aurora.colors.toml" ]
  sed -i '/^broken|/d' "$WALLS/list"
  run palettes
  [ "$status" -eq 0 ]
  [ ! -e "$WALLS/nord+wave.dark.colors.toml" ]
  [ ! -e "$WALLS/nord+wave.light.colors.toml" ]
  [ ! -e "$WALLS/adaptive.colors.toml" ]
  [ ! -e "$WALLS/aurora.colors.toml" ]
  [ -f "$WALLS/nord+wave.colors.toml" ] && [ -f "$WALLS/adaptive.dark.colors.toml" ] && [ -f "$WALLS/adaptive.light.colors.toml" ]
}

@test "a write that fails, or a picture with no palette, leaves the palette there as it was" {
  write_file "$WALLS/nord+wave.colors.toml" 'mode = "dark"
background = "#000000"
'
  before=$(cat "$WALLS/nord+wave.colors.toml")
  # A grep that fails as the palette's lines are copied: the file was cut to
  # its two comment lines when it was written in place.
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $1 != -v ]] || exit 1\nexec /usr/bin/grep "$@"\n' >"$SCRATCH/bin/grep"
  chmod +x "$SCRATCH/bin/grep"
  PATH=$SCRATCH/bin:$PATH run palettes
  [ "$status" -ne 0 ]
  [ "$(cat "$WALLS/nord+wave.colors.toml")" = "$before" ]
  [ -z "$(find "$WALLS" -name '*.colors.toml.*')" ]
  # No palette for a picture: the run fails, and its old palette stays.
  rm "$SCRATCH/bin/grep"
  write_file "$WALLS/broken.colors.toml" 'old'
  printf '%s\n' 'broken|Broken|Its words' >>"$WALLS/list"
  run palettes
  [ "$status" -ne 0 ]
  [ "$(cat "$WALLS/broken.colors.toml")" = old ]
}

@test "nova-theme reads the pictures through the tree's own nova-sandboxed, in a home and runtime folder of its own" {
  caller=$SCRATCH/caller
  mkdir -p "$caller/home" "$caller/run"
  HOME=$caller/home XDG_RUNTIME_DIR=$caller/run XDG_CONFIG_HOME=$caller/home/.config \
    NOVA_SANDBOXED=/caller/nova-sandboxed DBUS_SESSION_BUS_ADDRESS=unix:path=$caller/run/bus \
    WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 run palettes
  [ "$status" -eq 0 ]
  palette=$WALLS/nord+wave.colors.toml
  # The tree's helper, never the computer's own /usr/lib/nova/bin one, nor
  # the caller's.
  [ "$(said sandboxed "$palette")" = "$ROOT/usr/lib/nova/bin/nova-sandboxed" ]
  # A home and runtime folder of its own (the runtime folder the user's
  # alone, as nova-theme wants it), gone once the run is done.
  home=$(said home "$palette") runtime=$(said runtime "$palette")
  [ -n "$home" ]
  [ "$home" != "$caller/home" ]
  [ ! -e "$home" ]
  [ -n "$runtime" ]
  [ "$runtime" != "$caller/run" ]
  [ ! -e "$runtime" ]
  [ "$(said runtime-mode "$palette")" = 700 ]
  [[ $(said config "$palette") == "$home"/* ]]
  # Nothing of the caller's session: no bus, no display, nothing written in
  # its runtime folder.
  [ -z "$(said bus "$palette")" ]
  [ -z "$(said display "$palette")" ]
  [ -z "$(ls -A "$caller/run")" ]
}

@test "without --root, nova-theme from PATH uses the installed nova-sandboxed, not the caller's, and the computer's own wallpapers" {
  mkdir -p "$SCRATCH/bin"
  cp "$ROOT/usr/lib/nova/bin/nova-theme" "$SCRATCH/bin/"
  NOVA_SANDBOXED=/caller/nova-sandboxed PATH=$SCRATCH/bin:$PATH run "$REPO_ROOT/tools/site-palettes" --dir "$WALLS" --from "$ROOT/usr/share/nova/wallpapers"
  [ "$status" -eq 0 ]
  [ -z "$(said sandboxed "$WALLS/nord+wave.colors.toml")" ]
  # Without --from, the pictures are /usr/share/nova/wallpapers' own.
  printf '%s\n' 'no-such-theme|None|Its words' >"$WALLS/list"
  PATH=$SCRATCH/bin:$PATH run "$REPO_ROOT/tools/site-palettes" --dir "$WALLS"
  [ "$status" -ne 0 ]
  [[ $output == *"no wallpaper /usr/share/nova/wallpapers/no-such-theme.jpg"* ]]
}
