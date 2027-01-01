#!/usr/bin/env bats

# Nova's wallpapers: theme/wallpapers/draw.rs's own tests, what render makes
# of a theme, and the pictures installed.

load ../test_helper

INSTALLED=${NOVA_ROOT:-/tmp/nova-root}/usr/share/nova/wallpapers

setup() {
  setup_scratch
  # Draws a grey picture, or refuses a palette that says so, as the theme
  # engine does one with a word that is no colour.
  ENGINE=$SCRATCH/nova-theme
  cat >"$ENGINE" <<'STUB'
#!/bin/bash
[[ $1 == wallpaper && $2 == */colors.toml ]] || exit 2
if grep -q refuse "$2"; then echo "nova-theme: no color" >&2; exit 1; fi
{ printf 'P6\n16 10\n255\n'; head -c 480 /dev/zero | tr '\0' '\200'; } >"$3"
STUB
  chmod +x "$ENGINE"
}

teardown() { teardown_scratch; }

theme() { # name lines
  mkdir -p "$SCRATCH/themes/$1"
  [[ -z ${2:-} ]] || printf '%s\n' "$2" >"$SCRATCH/themes/$1/colors.toml"
}

@test "the designs' own tests" {
  rustc --edition 2021 -O --test -o "$SCRATCH/draw" "$REPO_ROOT/theme/wallpapers/draw.rs"
  "$SCRATCH/draw"
}

@test "a theme without its colours, or with a word that is no colour, fails the render" {
  theme empty
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out" "$SCRATCH/themes/empty"
  [ "$status" -ne 0 ]
  [[ $output == *"$SCRATCH/themes/empty has no colors.toml"* ]]
  theme typo 'wallpaper = "refuse"'
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out" "$SCRATCH/themes/typo"
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/out/typo.jpg" ]
}

@test "every theme has every picture, at 3840x2400, under 15 MB in all, and brings its thumbnail and its tile, under 5" {
  local palette design file small bytes=0 copies=0
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    palette=$(basename "$palette")
    for design in '' +folds +horizon +reeds; do
      file=$INSTALLED/$palette$design.jpg
      [ "$(vipsheader -f width "$file")x$(vipsheader -f height "$file")" = 3840x2400 ]
      bytes=$((bytes + $(stat -c %s "$file")))
      small=$INSTALLED/small/$palette$design
      [ "$(vipsheader -f width "$small.jpg")x$(vipsheader -f height "$small.jpg")" = 1536x864 ]
      [ "$(vipsheader -f width "$small.tile.jpg")x$(vipsheader -f height "$small.tile.jpg")" = 640x360 ]
      copies=$((copies + $(cat "$small.jpg" "$small.tile.jpg" | wc -c)))
    done
  done
  echo "$bytes bytes, and $copies"
  ((bytes < 15000000))
  ((copies < 5000000))
}

# For whoever looks at them: every design in every theme, in CI's pictures.
@test "sheets of the pictures" {
  local shots=${NOVA_SHOTS:-/tmp/nova-shots}/wallpapers design file
  mkdir -p "$shots"
  for design in stepped folds horizon reeds; do
    for file in "$REPO_ROOT"/theme/palettes/*/; do
      file=$(basename "$file")
      [[ $design == stepped ]] || file+=+$design
      vipsthumbnail "$INSTALLED/$file.jpg" --size 640x400 -o "$SCRATCH/$file.png"
      echo "$SCRATCH/$file.png"
    done >"$SCRATCH/$design.txt" &
  done
  wait
  for design in stepped folds horizon reeds; do
    vips arrayjoin "$(tr '\n' ' ' <"$SCRATCH/$design.txt")" "$shots/$design.jpg[Q=90]" --across 4
  done
  cp "$INSTALLED"/{catppuccin,catppuccin-latte,nord}{,+folds,+horizon,+reeds}.jpg "$shots/"
  for size in 16 24 32 48 64 128 256 512; do
    rsvg-convert -w "$size" -h "$size" "$REPO_ROOT/theme/wordmark/icon.svg" -o "$SCRATCH/icon-$size.png"
  done
  montage "$SCRATCH"/icon-*.png -tile 8x -geometry +8+8 -background '#808080' "$shots/icons.png"
}

@test "the wordmark is the one tools/render-wordmark draws" {
  diff "$REPO_ROOT/theme/wordmark/nova.svg.tpl" <("$REPO_ROOT/tools/render-wordmark")
  diff "$REPO_ROOT/theme/wordmark/nova.txt" <("$REPO_ROOT/tools/render-wordmark" --text)
}
