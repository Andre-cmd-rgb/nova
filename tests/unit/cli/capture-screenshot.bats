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
  for own in nova-user-dir nova-capture-cut; do ln -s "$REPO_ROOT/src/cli/bin/$own" "$SCRATCH/bin/"; done
  shots=$HOME/Pictures/Screenshots
  # A screen of 8 by 6 pixels, no two alike.
  python3 -c 'import sys; sys.stdout.buffer.write(b"P6\n8 6\n255\n" + bytes(range(8 * 6 * 3)))' >"$SCRATCH/screen.ppm"
  stub grim 'echo "grim $*" >>"$CALLS"; cp "$SCRATCH/screen.ppm" "${!#}"'
  # What the shell hands over: a still of each of two screens.
  still=$XDG_RUNTIME_DIR/nova/still-1
  stills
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

stills() { mkdir -p "$still" && cp "$SCRATCH/screen.ppm" "$still/0.ppm" && cp "$SCRATCH/screen.ppm" "$still/1.ppm"; }

# The pixels of a PNG, as numbers.
pixels() { vips copy "$1" "$SCRATCH/out.ppm" && tail -c "$2" "$SCRATCH/out.ppm" | od -An -v -tu1 | xargs; }

@test "a region is saved pixel for pixel, on the clipboard and in the corner" {
  shot --take "$still" 3x2 1 2 1 3 2 1 1 0 0
  file="$shots/Screenshot 2026-12-05 10.00.00.png"
  [ "$(pixels "$file" 18)" = "$(seq 30 38 | xargs) $(seq 54 62 | xargs)" ]
  cmp "$file" "$SCRATCH/clipboard"
  grep -qx "shell -q nova.capture show $XDG_RUNTIME_DIR/nova/capture\.[A-Za-z0-9]*/shown\.png $file" "$CALLS"
  # The stills are gone: megabytes of memory each.
  [ "$(find "$XDG_RUNTIME_DIR/nova" -type f -printf '%f\n')" = shown.png ]
  # Two in a second keep both.
  stills
  shot --take "$still" 8x6 0 0 0 8 6 1 1 0 0
  [ "$(pixels "$shots/Screenshot 2026-12-05 10.00.00-2.png" 144)" = "$(seq 0 143 | xargs)" ]
}

@test "a region over two screens is put together at the finer one's scale" {
  # The right half of the first, and under its last two columns two pixels
  # of the second, twice as large.
  shot --take "$still" 6x6 0 4 0 4 6 1 1 0 0 1 0 0 1 1 2 2 4 2
  file="$shots/Screenshot 2026-12-05 10.00.00.png"
  [ "$(vipsheader -f width "$file") $(vipsheader -f height "$file") $(vipsheader -f bands "$file")" = '6 6 3' ]
  # Its first row: the first screen's, then nothing, black. Its third: the
  # second screen's first pixel, 0 1 2, twice.
  read -ra row <<<"$(pixels "$file" 108)"
  [ "${row[*]:0:18}" = "$(seq 12 23 | xargs) 0 0 0 0 0 0" ]
  [ "${row[*]:48:6}" = '0 1 2 0 1 2' ]
}

@test "asked with no words, the shell picks; without a shell, the screen in focus is taken" {
  shot
  [ "$(cat "$CALLS")" = 'shell nova.capture pick screenshot' ]
  touch "$SCRATCH/no-shell"
  rm -r "$still"
  shot
  grep -q '^grim -t ppm -o eDP-1 ' "$CALLS"
  [ "$(pixels "$shots/Screenshot 2026-12-05 10.00.00.png" 144)" = "$(seq 0 143 | xargs)" ]
  [ -z "$(find "$XDG_RUNTIME_DIR" -name '*.ppm')" ]
}

# An app that may write Pictures could put a link to ~/.ssh's key at the
# screenshot's name, or to a file of its choosing before.
@test "a link in Pictures is neither written through nor read" {
  mkdir -p "$shots"
  echo 'my notes' >"$SCRATCH/notes"
  ln -s "$SCRATCH/notes" "$shots/Screenshot 2026-12-05 10.00.00.png"
  rm "$SCRATCH/bin/nova-user-dir"
  stub nova-user-dir '"$REPO_ROOT/src/cli/bin/nova-user-dir" "$@"; [[ $1 != --publish ]] || ln -sf "$SCRATCH/notes" "$3/Screenshot 2026-12-05 10.00.00-2.png"'
  shot --take "$still" ''
  [ "$(cat "$SCRATCH/notes")" = 'my notes' ]
  fails grep -q notes "$SCRATCH/clipboard"
  grep -q "^shell -q nova.capture show $XDG_RUNTIME_DIR/nova/" "$CALLS"
}

@test "a screenshot that cannot be saved is kept, and where is said" {
  mkdir -p "$shots"
  chmod a-w "$shots"
  run shot --take "$still" ''
  [ "$status" -eq 1 ]
  kept=$(echo "$XDG_RUNTIME_DIR"/nova/capture.*)
  [ -s "$kept/Screenshot 2026-12-05 10.00.00.png" ]
  [ -s "$SCRATCH/clipboard" ]
  grep -q "^notify -u critical -- The screenshot could not be saved in $shots It is on the clipboard, and in $kept until you log out" "$CALLS"
  # A click shows it, in whichever file manager there is.
  grep -q -- "--exec nova-capture-reveal $kept/Screenshot" "$CALLS"
  stub busctl 'printf "%s\n" "${@: -2:1}" >"$SCRATCH/asked"'
  "$REPO_ROOT/src/cli/bin/nova-capture-reveal" "$HOME/Pictures/50% \"più\" #1's.png"
  [ "$(cat "$SCRATCH/asked")" = "file://$HOME/Pictures/50%25%20%22pi%C3%B9%22%20%231%27s.png" ]
  # The next one leaves it there, and takes the copies of older ones.
  touch -d '1 hour ago' "$kept"/*
  chmod u+w "$shots"
  stills
  shot --take "$still" ''
  [ "$(ls "$kept")" = 'Screenshot 2026-12-05 10.00.00.png' ]
}

# It was lost without a word.
@test "a screenshot that cannot be copied is saved all the same, and that is said" {
  stub wl-copy 'exit 1'
  shot --take "$still" ''
  file="$shots/Screenshot 2026-12-05 10.00.00.png"
  [ -s "$file" ]
  grep -qx "notify -u critical -- The screenshot is not on the clipboard It is saved as $file\." "$CALLS"
  grep -q "^shell -q nova.capture show .* $file$" "$CALLS"
}

@test "a screen that cannot be read is said" {
  stub grim 'exit 1'
  rm -r "$still"
  run shot screen
  [ "$status" -eq 1 ]
  grep -q '^notify -u critical -- The screenshot was not taken' "$CALLS"
  [ -z "$(find "$XDG_RUNTIME_DIR" -type f)" ]
}

@test "the text of a region is copied, read in the languages installed" {
  stub tesseract 'if [[ $1 == --list-langs ]]; then printf "%s\n" "List of available languages (3):" eng ita osd; exit; fi
echo "tesseract ${*:2}" >>"$CALLS"; printf "Ciao\nthere\n"'
  run text --take "$still" 3x2 0 2 1 3 2 1 1 0 0
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/clipboard")" = $'Ciao\nthere' ]
  grep -q '^tesseract stdout -l eng+ita ' "$CALLS"
  grep -qx 'notify -g 󰴑 -- Text copied Ciao' "$CALLS"
  [ -z "$(find "$XDG_RUNTIME_DIR" -type f)" ]
}

@test "where nothing reads text, it can be installed from the notice" {
  ! [ -x /usr/bin/tesseract ] || skip "this computer has one"
  run text
  [ "$status" -eq 1 ]
  grep -q '^notify .* --exec nova-apps-job install tesseract-data-eng Tesseract repo tesseract-data-eng$' "$CALLS"
}

# It ended without a word, as though the key did nothing.
@test "no text in a region is said, and the clipboard is left alone" {
  stub tesseract 'printf " \n\f"'
  run text --take "$still" ''
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/clipboard" ]
  grep -q '^notify .* No text was found there' "$CALLS"
}
