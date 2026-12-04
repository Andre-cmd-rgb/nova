#!/usr/bin/env bats

# theme/wallpapers/render, with a stand-in for the theme engine that draws a
# small flat picture: a JPEG for every palette, the installer's default
# (catppuccin) among them, and a failure where one would be missing (a
# palette without its colors.toml, one the engine refuses) rather than a
# theme left with the wordmark unseen.

load ../test_helper

setup() {
  if ! command -v vips >/dev/null; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # the wallpapers unseen.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "vips is missing" >&2; return 1; }
    skip "needs vips (CI has it)"
  fi
  setup_scratch
  # nova-theme wallpaper <colors.toml> <out.jpg> <WxH>: a 4x4 grey, saved
  # by vips as the engine does, or the engine's refusal where the palette's
  # file says "refuse".
  ENGINE=$SCRATCH/nova-theme
  cat >"$ENGINE" <<'STUB'
#!/bin/bash
[[ $1 == wallpaper ]] || exit 2
if grep -q refuse "$2"; then echo "nova-theme: $2: wallpaper: \"bleu\" is not a color" >&2; exit 1; fi
printf 'P6\n4 4\n255\n' >"$3.ppm"
head -c 48 /dev/zero | tr '\0' '\200' >>"$3.ppm"
vips copy "$3.ppm" "$3"
rm "$3.ppm"
STUB
  chmod +x "$ENGINE"
}

teardown() { teardown_scratch; }

@test "every palette gets its wallpaper, catppuccin's among them" {
  run "$REPO_ROOT/theme/wallpapers/render" "$ENGINE" "$SCRATCH/out"
  [ "$status" -eq 0 ]
  local palette count=0
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    [ -s "$SCRATCH/out/$(basename "$palette").jpg" ]
    count=$((count + 1))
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
}
