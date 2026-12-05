#!/usr/bin/env bats

# packaging/hyprland/direct-scanout-own-card.patch: no direct scanout on a
# second graphics card's display, where aquamarine copies the buffer to the
# other card (pink flashes over a fullscreen video on a ThinkPad P1's
# monitor). Hyprland's source is not here, so this holds the patch to what
# Hyprland reads it by: the reason's bit and its names in hyprctl's two
# lists, the same test of a second card's display as scanout-format.patch,
# and its place in the PKGBUILD. The PKGBUILD's check() finds the name in the
# built Hyprland.

load ../test_helper

DIR=$REPO_ROOT/packaging/hyprland
PATCH=$DIR/direct-scanout-own-card.patch

# The entries of one of hyprctl's lists of reasons as the patched file has
# them (context and added lines of the hunk, the removed ones left out), a
# line each.
reasons() { # DS_REASONS_JSON | DS_REASONS_TEXT
  awk -v list="$1" '
    /^diff --git / { file = $3 }
    file == "a/src/ipc/s1/Commands.cpp" && index($0, list " = {") { inside = 1; next }
    inside && /^[ +]};/ { inside = 0 }
    inside && /^[ +]/ { print substr($0, 2) }
  ' "$PATCH" | grep -oE '"(\\"[^\\"]*\\"|[^"\\]*)"' | sed -E 's/^"//; s/"$//; s/^\\"(.*)\\"$/\1/'
}

@test "the reason's bit is where hyprctl names it, in both lists, inside the count" {
  local bit count
  bit=$(sed -nE 's/^\+ *DS_BLOCK_MGPU *= \(1 << ([0-9]+)\),$/\1/p' "$PATCH")
  count=$(sed -nE 's/^ *DS_CHECKS_COUNT = ([0-9]+),$/\1/p' "$PATCH")
  [ -n "$bit" ]
  [ -n "$count" ]
  ((bit < count))
  run reasons DS_REASONS_JSON
  [ "${#lines[@]}" -eq $((bit + 1)) ]
  [ "${lines[bit]}" = MGPU ]
  [ "${lines[bit - 1]}" = CM ]
  run reasons DS_REASONS_TEXT
  [ "${#lines[@]}" -eq $((bit + 1)) ]
  [ "${lines[bit]}" = "another card's display" ]
  [ "${lines[bit - 1]}" = "color management" ]
}

@test "a second card's display is the one scanout-format.patch tells apart, and only it is blocked" {
  grep -qF '+    const bool OWN     = BACKEND && BACKEND->type() == Aquamarine::AQ_BACKEND_DRM && BACKEND->getPrimary().expired();' \
    "$DIR/scanout-format.patch"
  grep -qxF '+    if (BACKEND && BACKEND->type() == Aquamarine::AQ_BACKEND_DRM && !BACKEND->getPrimary().expired()) {' "$PATCH"
  grep -qxF '+        reasons |= DS_BLOCK_MGPU;' "$PATCH"
  # Added to isDSBlocked, and nothing else of Hyprland's is changed.
  grep -q '^@@ .* uint16_t CMonitor::isDSBlocked(bool full) {$' "$PATCH"
  [ "$(grep -c '^diff --git ' "$PATCH")" -eq 3 ]
  [ "$(grep -c '^-[^-]' "$PATCH")" -eq 2 ]
}

@test "the PKGBUILD applies it last, has its checksum's place, and checks the built Hyprland for its name" {
  local pkgbuild=$DIR/PKGBUILD last
  last=$(sed -n '/^prepare()/,/^}/p' "$pkgbuild" | grep 'patch -Np1' | tail -1)
  [ "$last" = '  patch -Np1 -i "$srcdir/direct-scanout-own-card.patch"' ]
  grep -qx '        direct-scanout-own-card.patch)' "$pkgbuild"
  grep -qxF "  grep -qa \"another card's display\" \"\$_archive/build/Hyprland\"" "$pkgbuild"
  grep -q '^# No direct scanout to a second card.s display$' "$DIR/UPSTREAM.md"
}
