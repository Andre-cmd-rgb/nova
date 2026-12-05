#!/usr/bin/env bats

# Clipboard images on disk: one no history entry names is deleted, unless it
# was written in the last minute and its entry may still be on its way; one
# copied again is fresh again. An image is kept only when its first bytes
# are of the type it was offered as, and one kept before that was checked,
# whose bytes are another's, goes: shown, Qt would read it as what its bytes
# say, an SVG that names a pipe too. wl-paste is a stub that lists no types.

load ../test_helper

plugin="$REPO_ROOT/src/shell/plugins/clipboard"

setup() {
  setup_scratch
  export XDG_STATE_HOME=$SCRATCH/state
  images=$XDG_STATE_HOME/nova/clipboard-images
  mkdir -p "$images" "$SCRATCH/bin"
  printf '#!/bin/bash\nexit 0\n' >"$SCRATCH/bin/wl-paste"
  chmod +x "$SCRATCH/bin/wl-paste"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# A PNG of one pixel, then <1>.
png() {
  base64 -d <<<'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
  printf '%s' "${1:-}"
}

@test "an image the history no longer names goes, a new one and a named one stay" {
  local name
  for name in kept.png dropped.png clipboard.AbC123; do
    png "$name" >"$images/$name"
    touch -d '2 minutes ago' "$images/$name"
  done
  png new >"$images/new.png"
  # Named by another spelling of the same directory.
  "$plugin/prune-images.sh" "$XDG_STATE_HOME//nova/clipboard-images/kept.png"
  [ "$(ls "$images" | paste -sd ' ')" = 'kept.png new.png' ]
}

@test "an image's entry keeps when it was copied, in seconds, for the picker to say on the clock's hours" {
  local before after at
  before=$(date +%s)
  png | "$plugin/capture.sh" image/png >"$SCRATCH/entry"
  after=$(date +%s)
  at=$(jq '.capturedAt | numbers' "$SCRATCH/entry")
  [ -n "$at" ] && [ "$at" -ge "$before" ] && [ "$at" -le "$after" ]
}

@test "an image copied again is fresh again" {
  png copied >"$SCRATCH/copied"
  local hash
  hash=$(sha256sum "$SCRATCH/copied" | cut -d' ' -f1)
  cp "$SCRATCH/copied" "$images/$hash.png"
  touch -d '2 minutes ago' "$images/$hash.png"
  "$plugin/capture.sh" image/png <"$SCRATCH/copied" >/dev/null
  "$plugin/prune-images.sh"
  [ -e "$images/$hash.png" ]
}

@test "an image is kept only when its first bytes are of its type, and one kept before that goes" {
  local svg='<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"><image xlink:href="/run/pipe"/></svg>'
  run "$plugin/capture.sh" image/png <<<"$svg"
  [ "$output" = "" ]
  png >"$SCRATCH/real"
  run "$plugin/capture.sh" image/jpeg <"$SCRATCH/real"
  [ "$output" = "" ]
  run "$plugin/capture.sh" image/png <"$SCRATCH/real"
  [[ $output == *'"type":"image"'* ]]
  local kept
  kept=$(ls "$images")
  [[ $kept == *.png ]]
  # One kept by a Nova before, an SVG as a PNG, named by the history and
  # written long ago.
  local old
  old=$(printf old | sha256sum | cut -d' ' -f1).png
  printf '%s' "$svg" >"$images/$old"
  touch -d '2 minutes ago' "$images/$old"
  "$plugin/prune-images.sh" "$images/$old" "$images/$kept"
  [ "$(ls "$images")" = "$kept" ]
}

@test "a copy capture.sh is still writing stays, until it is a minute old" {
  png >"$images/clipboard.AbC123"
  png >"$images/clipboard.XyZ789"
  touch -d '2 minutes ago' "$images/clipboard.XyZ789"
  "$plugin/prune-images.sh"
  [ "$(ls "$images")" = clipboard.AbC123 ]
}
