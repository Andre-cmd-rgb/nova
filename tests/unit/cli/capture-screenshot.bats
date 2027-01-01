#!/usr/bin/env bats

# What becomes of a part of the screen once it is picked: the very pixels,
# saved under a name of their own, on the clipboard and in the corner, or the
# text in them. grim, tesseract, wl-copy, the shell and the notification are
# stubs that log; libvips cuts the picture out.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin" "$HOME"
  for own in nova-user-dir nova-capture-grab; do ln -s "$REPO_ROOT/src/cli/bin/$own" "$SCRATCH/bin/"; done
  shots=$HOME/Pictures/Screenshots
  # A screen of 8 by 6 pixels, no two alike.
  python3 -c 'import sys; sys.stdout.buffer.write(b"P6\n8 6\n255\n" + bytes(range(8 * 6 * 3)))' >"$SCRATCH/screen.ppm"
  stub grim 'echo "grim $*" >>"$CALLS"; cp "$SCRATCH/screen.ppm" "${!#}"'
  stub wl-copy 'cat >"$SCRATCH/clipboard"'
  stub nova-hyprland-monitor-focused 'echo eDP-1'
  stub nova-shell 'echo "shell $*" >>"$CALLS"; [[ ! -e $SCRATCH/no-shell ]]'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  stub date 'if [[ $* == "+%Y-%m-%d %H.%M.%S" ]]; then echo "2026-12-05 10.00.00"; else exec /usr/bin/date "$@"; fi'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  chmod -R u+w "$SCRATCH"
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

shot() { "$REPO_ROOT/src/cli/bin/nova-capture-screenshot" "$@"; }
text() { "$REPO_ROOT/src/cli/bin/nova-capture-text" "$@"; }

# The pixels of a PNG, as numbers.
pixels() { vips copy "$1" "$SCRATCH/out.ppm" && tail -c "$2" "$SCRATCH/out.ppm" | od -An -v -tu1 | xargs; }

@test "a region is saved pixel for pixel, on the clipboard and in the corner" {
  run shot --take eDP-1 '2,1 3x2'
  [ "$status" -eq 0 ]
  # The shell lets the screen go on at this word.
  [ "${lines[0]}" = taken ]
  file="$shots/Screenshot 2026-12-05 10.00.00.png"
  [ "$(pixels "$file" 18)" = "$(seq 30 38 | xargs) $(seq 54 62 | xargs)" ]
  cmp "$file" "$SCRATCH/clipboard"
  grep -qx "grim -t ppm -o eDP-1 .*" "$CALLS"
  grep -qx "shell -q nova.capture show $XDG_RUNTIME_DIR/nova/capture\.[A-Za-z0-9]*/shown\.png $file" "$CALLS"
  # Nothing else is left: the picture uncut would be megabytes of memory.
  [ "$(find "$XDG_RUNTIME_DIR/nova" -type f -printf '%f\n')" = shown.png ]
}

@test "a whole screen, and a region over two" {
  shot --take eDP-1 ''
  [ "$(pixels "$shots/Screenshot 2026-12-05 10.00.00.png" 144)" = "$(seq 0 143 | xargs)" ]
  shot --take '' '-10,0 20x8'
  grep -q 'grim -t ppm -g -10,0 20x8 ' "$CALLS"
  # Two in a second keep both.
  [ -f "$shots/Screenshot 2026-12-05 10.00.00-2.png" ]
}

@test "asked with no words, the shell picks; without a shell, the screen in focus is taken" {
  shot
  [ "$(cat "$CALLS")" = 'shell nova.capture pick screenshot' ]
  touch "$SCRATCH/no-shell"
  shot
  grep -q '^grim -t ppm -o eDP-1 ' "$CALLS"
  [ -f "$shots/Screenshot 2026-12-05 10.00.00.png" ]
}

# An app that may write Pictures could put a link to ~/.ssh's key at the
# screenshot's name, or to a file of its choosing before.
@test "a link in Pictures is neither written through nor read" {
  mkdir -p "$shots"
  echo 'my notes' >"$SCRATCH/notes"
  ln -s "$SCRATCH/notes" "$shots/Screenshot 2026-12-05 10.00.00.png"
  rm "$SCRATCH/bin/nova-user-dir"
  stub nova-user-dir '"$REPO_ROOT/src/cli/bin/nova-user-dir" "$@"; [[ $1 != --publish ]] || ln -sf "$SCRATCH/notes" "$3/Screenshot 2026-12-05 10.00.00-2.png"'
  shot --take eDP-1 ''
  [ "$(cat "$SCRATCH/notes")" = 'my notes' ]
  fails grep -q notes "$SCRATCH/clipboard"
  grep -q "^shell -q nova.capture show $XDG_RUNTIME_DIR/nova/" "$CALLS"
}

@test "a screenshot that cannot be saved is kept, and where is said" {
  mkdir -p "$shots"
  chmod a-w "$shots"
  run shot --take eDP-1 ''
  [ "$status" -eq 1 ]
  kept=$(echo "$XDG_RUNTIME_DIR"/nova/capture.*)
  [ -s "$kept/Screenshot 2026-12-05 10.00.00.png" ]
  [ -s "$SCRATCH/clipboard" ]
  grep -q "^notify -u critical -- The screenshot could not be saved in $shots It is on the clipboard, and in $kept until you log out" "$CALLS"
  # The next one leaves it there, and takes the copies of older ones.
  touch -d '1 hour ago' "$kept"/*
  chmod u+w "$shots"
  shot --take eDP-1 ''
  [ "$(ls "$kept")" = 'Screenshot 2026-12-05 10.00.00.png' ]
}

@test "a screen that cannot be read is said" {
  stub grim 'exit 1'
  run shot --take eDP-1 ''
  [ "$status" -eq 1 ]
  grep -q '^notify -u critical -- The screenshot was not taken' "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR/nova")" ]
}

@test "the text of a region is copied, read in the languages installed" {
  stub tesseract 'if [[ $1 == --list-langs ]]; then printf "%s\n" "List of available languages (3):" eng ita osd; exit; fi
echo "tesseract ${*:2}" >>"$CALLS"; printf "Ciao\nthere\n"'
  run text --take eDP-1 '2,1 3x2'
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/clipboard")" = $'Ciao\nthere' ]
  grep -q '^tesseract stdout -l eng+ita ' "$CALLS"
  grep -qx 'notify -g 󰴑 -- Text copied Ciao' "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# It ended without a word, as though the key did nothing.
@test "no text in a region is said, and the clipboard is left alone" {
  stub tesseract 'printf " \n\f"'
  run text --take eDP-1 ''
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/clipboard" ]
  grep -q '^notify .* No text was found there' "$CALLS"
}
