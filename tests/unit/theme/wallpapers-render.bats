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
[[ $1 == wallpaper && $2 == --design ]] || exit 2
if grep -q refuse "$4"; then echo "nova-theme: no color" >&2; exit 1; fi
{ printf 'P6\n16 10\n255\n'; head -c 480 /dev/zero | tr '\0' '\200'; } >"$5"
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

@test "every theme has every picture, at 3840x2400, and the package is under 15 MB" {
  local palette design file bytes=0
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    palette=$(basename "$palette")
    for design in '' +folds +horizon +rings +reeds +ridges; do
      file=$INSTALLED/$palette$design.jpg
      [ "$(vipsheader -f width "$file")x$(vipsheader -f height "$file")" = 3840x2400 ]
      bytes=$((bytes + $(stat -c %s "$file")))
    done
  done
  echo "$bytes bytes"
  ((bytes < 15000000))
}

# For whoever looks at them: every design in every theme, in CI's pictures.
@test "sheets of the pictures" {
  local shots=${NOVA_SHOTS:-/tmp/nova-shots}/wallpapers design file
  mkdir -p "$shots"
  ls -l "$INSTALLED" >"$shots/sizes.txt"
  for design in stepped folds horizon rings reeds ridges; do
    for file in "$REPO_ROOT"/theme/palettes/*/; do
      file=$(basename "$file")
      [[ $design == stepped ]] || file+=+$design
      vipsthumbnail "$INSTALLED/$file.jpg" --size 640x400 -o "$SCRATCH/$file.png"
      echo "$SCRATCH/$file.png"
    done >"$SCRATCH/$design.txt" &
  done
  wait
  for design in stepped folds horizon rings reeds ridges; do
    vips arrayjoin "$(tr '\n' ' ' <"$SCRATCH/$design.txt")" "$shots/$design.jpg[Q=90]" --across 4
  done
  cp "$INSTALLED"/{catppuccin,catppuccin-latte,nord}{,+folds,+horizon,+rings,+reeds,+ridges}.jpg "$shots/"
  # Edges and skies as they are, and the same with their steps made to show.
  for file in catppuccin{+folds,+rings,+reeds,+horizon,+ridges,} catppuccin-latte{+folds,+rings,+reeds,+horizon,+ridges,}; do
    magick "$INSTALLED/$file.jpg" -crop 480x320+1500+620 +repage "$SCRATCH/$file.crop.png"
    magick "$SCRATCH/$file.crop.png" -channel RGB -normalize "$SCRATCH/$file.steps.png"
  done
  montage "$SCRATCH"/*.crop.png "$SCRATCH"/*.steps.png -tile 6x -geometry +2+2 "$shots/details.png"
  for size in 16 24 32 48 64 128 256 512; do
    rsvg-convert -w "$size" -h "$size" "$REPO_ROOT/theme/wordmark/icon.svg" -o "$SCRATCH/icon-$size.png"
  done
  montage "$SCRATCH"/icon-*.png -tile 8x -geometry +8+8 -background '#808080' "$shots/icons.png"
  "$REPO_ROOT/tools/render-wordmark" >"$shots/nova.svg.tpl.txt"
  "$REPO_ROOT/tools/render-wordmark" --text >"$shots/nova.txt"
  rustfmt --edition 2021 --emit stdout "$REPO_ROOT/theme/wallpapers/draw.rs" >"$shots/draw.rs.txt"
}
