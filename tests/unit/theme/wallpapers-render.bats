#!/usr/bin/env bats

# theme/wallpapers/render, with a stand-in for the theme engine that draws a
# small flat picture: three JPEGs for every palette, one for each design
# (<theme>.jpg the stepped row, <theme>+wave.jpg, <theme>+depth.jpg), the
# installer's default (catppuccin) among them, and a failure where one would
# be missing (a palette without its colors.toml, one the engine refuses)
# rather than a theme left with the wordmark unseen.

load ../test_helper

setup() {
  command -v vips >/dev/null || needs vips
  setup_scratch
  # nova-theme wallpaper --design <design> <colors.toml> <out.jpg> <WxH>: a
  # 4x4 grey, saved by vips as the engine does, each file's design written
  # down in designs.log; or the engine's refusal where the palette's file
  # says "refuse".
  ENGINE=$SCRATCH/nova-theme
  cat >"$ENGINE" <<'STUB'
#!/bin/bash
[[ $1 == wallpaper && $2 == --design ]] || exit 2
design=$3
shift 3
if grep -q refuse "$1"; then echo "nova-theme: $1: wallpaper: \"bleu\" is not a color" >&2; exit 1; fi
printf 'P6\n4 4\n255\n' >"$2.ppm"
head -c 48 /dev/zero | tr '\0' '\200' >>"$2.ppm"
vips copy "$2.ppm" "$2"
rm "$2.ppm"
echo "$(basename "$2") $design" >>"${0%/*}/designs.log"
STUB
  chmod +x "$ENGINE"
}

teardown() { teardown_scratch; }

@test "every palette gets its three wallpapers, each of its design, catppuccin's among them" {
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out"
  [ "$status" -eq 0 ]
  local palette theme count=0
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    theme=$(basename "$palette")
    [ -s "$SCRATCH/out/$theme.jpg" ]
    [ -s "$SCRATCH/out/$theme+wave.jpg" ]
    [ -s "$SCRATCH/out/$theme+depth.jpg" ]
    grep -qx "$theme.jpg stepped" "$SCRATCH/designs.log"
    grep -qx "$theme+wave.jpg wave" "$SCRATCH/designs.log"
    grep -qx "$theme+depth.jpg depth" "$SCRATCH/designs.log"
    count=$((count + 3))
  done
  [ "$(find "$SCRATCH/out" -name '*.jpg' | wc -l)" -eq "$count" ]
  [ -s "$SCRATCH/out/catppuccin.jpg" ]
  # JPEGs, by their first bytes.
  [ "$(head -c 3 "$SCRATCH/out/catppuccin.jpg" | od -An -tx1 | tr -d ' ')" = ffd8ff ]
}

@test "a palette folder without its colors.toml fails the render, naming it" {
  mkdir -p "$SCRATCH/themes/good" "$SCRATCH/themes/empty"
  echo 'background = "#000000"' >"$SCRATCH/themes/good/colors.toml"
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out" "$SCRATCH/themes/good" "$SCRATCH/themes/empty"
  [ "$status" -eq 1 ]
  [[ $output == *"$SCRATCH/themes/empty has no colors.toml"* ]]
}

@test "a palette the engine refuses fails the render" {
  mkdir -p "$SCRATCH/themes/typo"
  echo 'wallpaper = "refuse"' >"$SCRATCH/themes/typo/colors.toml"
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out" "$SCRATCH/themes/typo"
  [ "$status" -eq 1 ]
  [[ $output == *'"bleu" is not a color'* ]]
  [ ! -e "$SCRATCH/out/typo.jpg" ]
  [ ! -e "$SCRATCH/out/typo+wave.jpg" ]
}
