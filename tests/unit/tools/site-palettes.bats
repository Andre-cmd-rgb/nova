#!/usr/bin/env bats

# tools/site-palettes: each of the site's photos gets the palette Nova's own
# `nova-theme palette` gives it, from a stand-in here, and a write that fails
# leaves the palette there whole. nova-theme runs sealed from the caller's
# session, reading photos through the tree's own nova-sandboxed.

load ../test_helper

setup() {
  setup_scratch
  ROOT=$SCRATCH/root
  WALLS=$SCRATCH/walls
  mkdir -p "$ROOT/usr/lib/nova/bin" "$WALLS"
  # palette <photo> [light|dark]; none for broken.jpg. Like the real one, it
  # makes its sample in $XDG_RUNTIME_DIR/nova, and it says in the palette
  # what it was run with.
  cat >"$ROOT/usr/lib/nova/bin/nova-theme" <<'STUB'
#!/bin/bash
[[ $1 == palette && ${2##*/} != broken.jpg ]] || exit 1
mkdir -p "$XDG_RUNTIME_DIR/nova" && touch "$XDG_RUNTIME_DIR/nova/sample.$$.making"
printf '# made by the stand-in\nmode = "%s"\nbackground = "#101010"\nforeground = "#f0f0f0"\n' "${3:-dark}"
printf 'sandboxed = "%s"\nhome = "%s"\nruntime = "%s"\nruntime-mode = "%s"\n' \
  "${NOVA_SANDBOXED-}" "${HOME-}" "${XDG_RUNTIME_DIR-}" "$(stat -c %a "$XDG_RUNTIME_DIR")"
printf 'config = "%s"\nbus = "%s"\ndisplay = "%s%s"\n' \
  "${XDG_CONFIG_HOME-}" "${DBUS_SESSION_BUS_ADDRESS-}" "${WAYLAND_DISPLAY-}" "${DISPLAY-}"
STUB
  chmod +x "$ROOT/usr/lib/nova/bin/nova-theme"
  touch "$WALLS/aurora.jpg" "$WALLS/coast.jpg"
}

teardown() { teardown_scratch; }

palettes() { "$REPO_ROOT/tools/site-palettes" --root "$ROOT" --dir "$WALLS" "$@"; }

@test "each photo gets its palette, and the opening one (--default) its light palette too" {
  run palettes --default coast
  [ "$status" -eq 0 ]
  [[ $output == *"wrote palettes for 2 wallpapers"* ]]
  grep -qx 'mode = "dark"' "$WALLS/aurora.colors.toml"
  grep -qx 'mode = "dark"' "$WALLS/coast.colors.toml"
  grep -qx 'mode = "light"' "$WALLS/coast.light.colors.toml"
  [ ! -e "$WALLS/aurora.light.colors.toml" ]
  # Its comment is the tool's, not the stand-in's.
  fails grep -q 'stand-in' "$WALLS/aurora.colors.toml"
  [ -z "$(find "$WALLS" -name '*.colors.toml.*')" ]
}

@test "a write that fails, or a photo with no palette, leaves the palette there as it was" {
  write_file "$WALLS/aurora.colors.toml" 'mode = "dark"
background = "#000000"
'
  before=$(cat "$WALLS/aurora.colors.toml")
  # A grep that fails as the palette's lines are copied: the file was cut to
  # its two comment lines when it was written in place.
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $1 != -v ]] || exit 1\nexec /usr/bin/grep "$@"\n' >"$SCRATCH/bin/grep"
  chmod +x "$SCRATCH/bin/grep"
  PATH=$SCRATCH/bin:$PATH run palettes
  [ "$status" -ne 0 ]
  [ "$(cat "$WALLS/aurora.colors.toml")" = "$before" ]
  [ -z "$(find "$WALLS" -name '*.colors.toml.*')" ]
  # No palette for a photo: the run fails, and its old palette stays.
  rm "$SCRATCH/bin/grep"
  write_file "$WALLS/broken.colors.toml" 'old'
  touch "$WALLS/broken.jpg"
  run palettes
  [ "$status" -ne 0 ]
  [ "$(cat "$WALLS/broken.colors.toml")" = old ]
}

# The value of <key> in a palette the stand-in wrote.
said() { sed -n "s/^$1 = \"\\(.*\\)\"$/\\1/p" "$2"; }

@test "nova-theme reads the photos through the tree's own nova-sandboxed, in a home and runtime folder of its own" {
  caller=$SCRATCH/caller
  mkdir -p "$caller/home" "$caller/run"
  HOME=$caller/home XDG_RUNTIME_DIR=$caller/run XDG_CONFIG_HOME=$caller/home/.config \
    NOVA_SANDBOXED=/caller/nova-sandboxed DBUS_SESSION_BUS_ADDRESS=unix:path=$caller/run/bus \
    WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 run palettes
  [ "$status" -eq 0 ]
  palette=$WALLS/aurora.colors.toml
  # The tree's helper, never the computer's own /usr/lib/nova/bin one, nor
  # the caller's.
  [ "$(said sandboxed "$palette")" = "$ROOT/usr/lib/nova/bin/nova-sandboxed" ]
  # A home and runtime folder of its own (the runtime folder the user's
  # alone, as nova-theme wants it), gone once the run is done.
  home=$(said home "$palette") runtime=$(said runtime "$palette")
  [ -n "$home" ] && [ "$home" != "$caller/home" ] && [ ! -e "$home" ]
  [ -n "$runtime" ] && [ "$runtime" != "$caller/run" ] && [ ! -e "$runtime" ]
  [ "$(said runtime-mode "$palette")" = 700 ]
  [[ $(said config "$palette") == "$home"/* ]]
  # Nothing of the caller's session: no bus, no display, nothing written in
  # its runtime folder.
  [ -z "$(said bus "$palette")" ] && [ -z "$(said display "$palette")" ]
  [ -z "$(ls -A "$caller/run")" ]
}

@test "without --root, nova-theme from PATH uses the installed nova-sandboxed, not the caller's" {
  mkdir -p "$SCRATCH/bin"
  cp "$ROOT/usr/lib/nova/bin/nova-theme" "$SCRATCH/bin/"
  NOVA_SANDBOXED=/caller/nova-sandboxed PATH=$SCRATCH/bin:$PATH run "$REPO_ROOT/tools/site-palettes" --dir "$WALLS"
  [ "$status" -eq 0 ]
  [ -z "$(said sandboxed "$WALLS/aurora.colors.toml")" ]
}
