#!/usr/bin/env bats

# Commons/picture-copy.sh, the one copy of a picture another program names
# (Commons/Pictures.qml, notifications' files.sh): a regular file alone, by
# what was opened, 5 MiB at most within 1 s, a copy taking its place only
# whole, the user's alone to read; a pipe, a link to one, a device and a
# file too big get none, at once, and the jobs after them run.

load ../test_helper

script=$REPO_ROOT/src/shell/Commons/picture-copy.sh

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/sent" "$SCRATCH/icons" "$SCRATCH/out"
  printf 'PNG' >"$SCRATCH/sent/real.png"
  mkfifo "$SCRATCH/sent/pipe.png"
  ln -s "$SCRATCH/sent/pipe.png" "$SCRATCH/sent/link.png"
  head -c 5242881 /dev/zero >"$SCRATCH/sent/big.png"
  head -c 5242880 /dev/zero >"$SCRATCH/sent/most.png"
}

@test "a regular file is copied, and a pipe, a link to one, a device, a file too big or none is not" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  SECONDS=0
  run bash "$script" file "$s/real.png" "$o/1" file "$s/pipe.png" "$o/2" file "$s/link.png" "$o/3" \
    file /dev/zero "$o/4" file "$s/big.png" "$o/5" file "$s/most.png" "$o/6" file "$s/gone.png" "$o/7"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok no no no no ok no)" ]
  # The pipe was never opened: no writer came, and nothing waited for one.
  ((SECONDS < 3))
  [ "$(cat "$o/1")" = PNG ]
  [ "$(stat -c%s "$o/6")" -eq 5242880 ]
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 6)" ]
}

@test "a copy is of what was opened: one that turns out a pipe or a device gets none" {
  # What a file swapped between the look and the open meets: the read of
  # what was opened, given a pipe with a writer (which opens at once) and a
  # device, reads none of either.
  local pipe=$SCRATCH/sent/pipe.png
  exec 4<>"$pipe"
  printf 'PNG' >&4
  run timeout 10 bash -c 'source "$1"; bash -c "$PICTURE_READ" _ "$2" "$3" 10' _ "$script" "$pipe" "$SCRATCH/out/x"
  [ "$status" -eq 1 ]
  [ ! -s "$SCRATCH/out/x" ]
  run timeout 10 bash -c 'source "$1"; bash -c "$PICTURE_READ" _ /dev/zero "$2" 10' _ "$script" "$SCRATCH/out/y"
  [ "$status" -eq 1 ]
  [ ! -s "$SCRATCH/out/y" ]
  # The pipe still holds what was written: nothing read it.
  run timeout 5 head -c 3 <&4
  exec 4<&-
  [ "$output" = PNG ]
  # A regular file is read.
  run bash -c 'source "$1"; bash -c "$PICTURE_READ" _ "$2" "$3" 10' _ "$script" "$SCRATCH/sent/real.png" "$SCRATCH/out/z"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/out/z")" = PNG ]
}

@test "the copies are the user's alone to read, of a file all may read and of a key through a link" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  chmod 644 "$s/real.png"
  printf 'KEY' >"$s/key"
  chmod 600 "$s/key"
  ln -s "$s/key" "$s/key.png"
  rmdir "$o"
  run bash -c 'umask 022; bash "$@"' _ "$script" clear "$o" file "$s/real.png" "$o/1" file "$s/key.png" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  [ "$(stat -c %a "$o" "$o/1" "$o/2" | paste -sd ' ')" = "700 600 600" ]
  # Sourced, as files.sh does, under the caller's umask.
  run bash -c 'umask 022; source "$1"; copy "$2" "$3"' _ "$script" "$s/real.png" "$o/3"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$o/3")" = 600 ]
}

@test "an app's icon is found in its folders as Quickshell looks, by a plain name alone" {
  local i=$SCRATCH/icons o=$SCRATCH/out
  printf 'A' >"$i/app"
  printf 'B' >"$i/other.svg"
  mkfifo "$i/piped.png"
  printf 'C' >"$i/piped.svg"
  printf 'D' >"$SCRATCH/sent/escape.png"
  run bash "$script" icon "/nowhere:$i" app "$o/1" icon "$i" other "$o/2" icon "$i" piped "$o/3" \
    icon "$i" ../sent/escape "$o/4" icon "relative:$i" missing "$o/5"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok no no)" ]
  [ "$(cat "$o/1" "$o/2" "$o/3")" = ABC ]
}

@test "the first run empties the folder, and a copy no longer kept goes" {
  local o=$SCRATCH/out
  printf 'old' >"$o/9"
  printf 'old' >"$o/8.tmp"
  run bash "$script" clear "$o" file "$SCRATCH/sent/real.png" "$o/1" drop "$o/1"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "files.sh copies a notification's pictures with it" {
  run grep -c 'Commons/picture-copy.sh' "$REPO_ROOT/src/shell/plugins/notifications/files.sh"
  [ "$output" -ge 1 ]
  run bash -c 'source "$1"; declare -F copy' _ "$script"
  [ "$status" -eq 0 ]
}
