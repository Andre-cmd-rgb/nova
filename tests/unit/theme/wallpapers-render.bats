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
  for size in 16 24 32 48 64 128 256 512; do
    rsvg-convert -w "$size" -h "$size" "$REPO_ROOT/theme/wordmark/icon.svg" -o "$shots/icon-$size.png"
  done
  "$REPO_ROOT/tools/render-wordmark" >"$shots/nova.svg.tpl.txt"
  "$REPO_ROOT/tools/render-wordmark" --text >"$shots/nova.txt"
  rustfmt --edition 2021 --emit stdout "$REPO_ROOT/theme/wallpapers/draw.rs" >"$shots/draw.rs.txt"
  rustc --edition 2021 -O -o "$SCRATCH/draw" "$REPO_ROOT/theme/wallpapers/draw.rs"
  try() { # design theme
    local way q colors=$REPO_ROOT/theme/palettes/$2/colors.toml at=$SCRATCH/$1.$2
    for way in both noise grain none; do
      (
        case $way in noise | none) export DRAW_NO_GRAIN=1 ;; esac
        case $way in grain | none) export DRAW_NO_NOISE=1 ;; esac
        "$SCRATCH/draw" "$1" "$colors" 3840x2400 >"$at.$way.ppm"
      )
      for q in 75 80 84 88; do
        vips copy "$at.$way.ppm" "$at.$way.$q.jpg[Q=$q,optimize-coding,keep=none]"
        echo "$1 $2 $way $q $(stat -c %s "$at.$way.$q.jpg")"
        [[ $1 == horizon || $1 == ridges ]] || continue
        vips crop "$at.$way.$q.jpg" "$at.$way.$q.crop.v" 1500 100 400 260
        vips linear "$at.$way.$q.crop.v" "$at.$way.$q.png" 5 "$([[ $2 == *latte ]] && echo -1000 || echo -60)" --uchar
      done
      rm "$at.$way.ppm"
    done
  }
  export -f try
  export SCRATCH REPO_ROOT
  printf '%s\0' {folds,horizon,reeds,ridges}' '{catppuccin,catppuccin-latte} |
    xargs -0 -P "$(nproc)" -I{} bash -c 'try {}' >>"$shots/sizes.txt"
  for file in {horizon,ridges}.{catppuccin,catppuccin-latte}; do
    vips arrayjoin "$(printf "$SCRATCH/$file.%s.png " {both,noise,grain,none}.{75,80,84,88})" "$shots/bands.$file.png" --across 4
  done
}
