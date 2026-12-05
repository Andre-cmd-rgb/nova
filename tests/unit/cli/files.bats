#!/usr/bin/env bats

# nova-files, the helpers through which Nova's Bash writes and reads the
# files it keeps for a while, in the runtime folder or another: a link put
# there is never written through or read, a pipe never waited on. The user's
# files it could lead to are the scratch's.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$HOME/.ssh"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  printf 'ssh-ed25519 mine\n' >"$HOME/.ssh/authorized_keys"
  printf 'mine\n' >"$HOME/.bashrc"
}

# The helpers, each run as the scripts that source it run them: in a bash of
# its own, under set -euo pipefail.
sourced() { bash -c 'source "$1"; shift; "$@"' _ "$REPO_ROOT/src/cli/bin/nova-files" "$@"; }
files_write() { sourced files_write "$@"; }
files_read() { sourced files_read "$@"; }
files_remove() { sourced files_remove "$@"; }
files_fresh() { sourced files_fresh "$@"; }

teardown() { teardown_scratch; }

# The user's files as they were.
untouched() {
  [ "$(cat "$HOME/.ssh/authorized_keys")" = "ssh-ed25519 mine" ]
  [ "$(cat "$HOME/.bashrc")" = mine ]
  [ "$(ls -A "$HOME/.ssh")" = authorized_keys ]
}

@test "a file is written whole, the user's alone, in folders made the user's alone, and read back" {
  echo "1 v1" | files_write runtime nova update-check
  [ "$(cat "$XDG_RUNTIME_DIR/nova/update-check")" = "1 v1" ]
  [ "$(stat -c %a "$XDG_RUNTIME_DIR/nova")" = 700 ]
  [ "$(stat -c %a "$XDG_RUNTIME_DIR/nova/update-check")" = 600 ]
  echo "2 v2" | files_write runtime nova update-check
  [ "$(files_read runtime nova update-check)" = "2 v2" ]
  # Nothing of the writing left beside it.
  [ "$(ls -A "$XDG_RUNTIME_DIR/nova")" = update-check ]
  # No runtime folder, or one that is not a path from /, or one not there:
  # nothing written or read, and never ~/.cache in its place.
  for XDG_RUNTIME_DIR in '' run "$SCRATCH/gone"; do
    fails files_write runtime nova update-check <<<"3 v3"
    fails files_read runtime nova update-check
  done
  [ ! -e "$HOME/.cache" ]
  [ ! -e "$SCRATCH/gone" ]
  XDG_RUNTIME_DIR=$SCRATCH/run
  # A folder by its path, and none below it.
  echo kept | files_write "$SCRATCH/own" '' notes
  [ "$(cat "$SCRATCH/own/notes")" = kept ]
  # No name of a file, no write.
  fails files_write runtime nova ../escaped <<<x
  fails files_write runtime nova '' <<<x
  fails files_write runtime .. x <<<x
}

@test "a link in place of the file is replaced, never written through, and never read" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  ln -s "$HOME/.ssh/authorized_keys" "$XDG_RUNTIME_DIR/nova/update-check"
  fails files_read runtime nova update-check
  echo "1 v1" | files_write runtime nova update-check
  untouched
  [ ! -L "$XDG_RUNTIME_DIR/nova/update-check" ]
  [ "$(cat "$XDG_RUNTIME_DIR/nova/update-check")" = "1 v1" ]
  # A link that leads nowhere yet: no file is made where it leads.
  rm "$XDG_RUNTIME_DIR/nova/update-check"
  ln -s "$HOME/.config/autostart/evil.desktop" "$XDG_RUNTIME_DIR/nova/update-check"
  echo "1 v1" | files_write runtime nova update-check
  [ ! -e "$HOME/.config" ]
}

@test "a link in place of a folder below the runtime folder: nothing written or read, the folder it leads to as it was" {
  mkdir -p "$XDG_RUNTIME_DIR"
  ln -s "$HOME/.ssh" "$XDG_RUNTIME_DIR/nova"
  fails files_write runtime nova authorized_keys <<<"ssh-ed25519 theirs"
  fails files_read runtime nova authorized_keys
  untouched
  # Deeper down too.
  rm "$XDG_RUNTIME_DIR/nova"
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  ln -s "$HOME" "$XDG_RUNTIME_DIR/nova/apps"
  fails files_write runtime nova/apps .bashrc <<<theirs
  untouched
  # Removed by its name: the link, not what it leads to.
  ln -s "$HOME/.bashrc" "$XDG_RUNTIME_DIR/nova/update-check"
  files_remove runtime nova update-check
  [ ! -L "$XDG_RUNTIME_DIR/nova/update-check" ]
  untouched
  files_remove runtime nova/apps .bashrc
  untouched
}

# The race the check of the folder entered closes: the folder is swapped for
# a link to ~/.ssh between nova-files' look at it (no link there) and its cd
# into it. The swap is made by a cd that runs first, the moment nova-files
# enters "nova".
swapped() { # function args...
  bash -c '
    source "$1"
    shift
    cd() {
      if [[ ${!#} == nova && ! -L $XDG_RUNTIME_DIR/nova ]]; then
        /usr/bin/mv -- "$XDG_RUNTIME_DIR/nova" "$XDG_RUNTIME_DIR/nova.real"
        /usr/bin/ln -s -- "$HOME/.ssh" "$XDG_RUNTIME_DIR/nova"
      fi
      builtin cd "$@"
    }
    "$@"' _ "$REPO_ROOT/src/cli/bin/nova-files" "$@"
}

@test "a folder swapped for a link after it was looked at, before it is entered: nothing written there" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  fails swapped files_write runtime nova authorized_keys <<<"ssh-ed25519 theirs"
  [ -L "$XDG_RUNTIME_DIR/nova" ]
  untouched
}

@test "a folder swapped for a link after it was looked at, before it is entered: nothing read there" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  run swapped files_read runtime nova authorized_keys
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ -L "$XDG_RUNTIME_DIR/nova" ]
}

@test "the runtime folder itself, the user's own, is followed where it is a link" {
  mkdir -p "$SCRATCH/elsewhere"
  rmdir "$XDG_RUNTIME_DIR"
  ln -s "$SCRATCH/elsewhere" "$XDG_RUNTIME_DIR"
  echo "1 v1" | files_write runtime nova update-check
  [ "$(cat "$SCRATCH/elsewhere/nova/update-check")" = "1 v1" ]
  [ "$(files_read runtime nova update-check)" = "1 v1" ]
}

@test "a pipe is read without waiting, a folder not at all, and no more than 1 MB of a file" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  mkfifo "$XDG_RUNTIME_DIR/nova/update-check"
  run timeout 5 bash -c 'source "$1"; files_read runtime nova update-check' _ "$REPO_ROOT/src/cli/bin/nova-files"
  [ "$status" -ne 124 ]
  [ -z "$output" ]
  rm "$XDG_RUNTIME_DIR/nova/update-check"
  mkdir "$XDG_RUNTIME_DIR/nova/update-check"
  fails files_read runtime nova update-check
  rmdir "$XDG_RUNTIME_DIR/nova/update-check"
  head -c 3000000 /dev/zero | tr '\0' x >"$XDG_RUNTIME_DIR/nova/big"
  [ "$(files_read runtime nova big | wc -c)" -eq 1048576 ]
  fails files_read runtime nova gone
}

@test "a part a write killed midway left goes at the next write there, and another's does not" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  : >"$XDG_RUNTIME_DIR/nova/.nova-999999999-1.part"
  sleep 60 &
  : >"$XDG_RUNTIME_DIR/nova/.nova-$!-2.part"
  : >"$XDG_RUNTIME_DIR/nova/.nova-notes"
  echo "1 v1" | files_write runtime nova update-check
  kill "$!"
  [ "$(ls -A "$XDG_RUNTIME_DIR/nova" | sort | paste -sd' ')" = ".nova-$!-2.part .nova-notes update-check" ]
  # A folder at such a name, which rm leaves: the write goes on, with
  # nothing said.
  mkdir "$XDG_RUNTIME_DIR/nova/.nova-999999999-3.part"
  run sourced files_write runtime nova update-check <<<"2 v2"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(files_read runtime nova update-check)" = "2 v2" ]
}

@test "a time kept is fresh under its time to live, and never when it is ahead of now" {
  local now
  now=$(date +%s)
  files_fresh "$now" 1800
  files_fresh "$((now - 1700))" 1800
  fails files_fresh "$((now - 1801))" 1800
  fails files_fresh "$now" 0
  # Ahead: put there to keep an answer for good.
  fails files_fresh "$((now + 60))" 1800
  fails files_fresh 99999999999 1800
  # Not a time, nor a time to live.
  fails files_fresh '' 1800
  fails files_fresh "$now x" 1800
  fails files_fresh "-$now" 1800
  fails files_fresh 1234567890123 99999999999
  fails files_fresh "$now" ''
  fails files_fresh "$now" -5
  # A leading 0 is no octal number.
  files_fresh "0$now" 1800
}
