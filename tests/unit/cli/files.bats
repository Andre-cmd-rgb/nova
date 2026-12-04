#!/usr/bin/env bats

# nova-files, the helpers through which Nova's Bash writes and reads its files
# in the cache, which another program of the account's can write to (a
# Flatpak given xdg-cache): a link put there is never written through or
# read, a pipe never waited on. The user's files it could lead to are the
# scratch's.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_CACHE_HOME=$SCRATCH/cache
  mkdir -p "$HOME/.ssh"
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
  echo "1 v1" | files_write cache nova update-check
  [ "$(cat "$XDG_CACHE_HOME/nova/update-check")" = "1 v1" ]
  [ "$(stat -c %a "$XDG_CACHE_HOME/nova")" = 700 ]
  [ "$(stat -c %a "$XDG_CACHE_HOME/nova/update-check")" = 600 ]
  echo "2 v2" | files_write cache nova update-check
  [ "$(files_read cache nova update-check)" = "2 v2" ]
  # Nothing of the writing left beside it.
  [ "$(ls -A "$XDG_CACHE_HOME/nova")" = update-check ]
  # ~/.cache where XDG_CACHE_HOME is not set, or not a path from /.
  XDG_CACHE_HOME=cache
  echo "3 v3" | files_write cache nova update-check
  [ "$(cat "$HOME/.cache/nova/update-check")" = "3 v3" ]
  # A folder by its path, and none below it.
  echo kept | files_write "$SCRATCH/own" '' notes
  [ "$(cat "$SCRATCH/own/notes")" = kept ]
  # No name of a file, no write.
  fails files_write cache nova ../escaped <<<x
  fails files_write cache nova '' <<<x
  fails files_write cache .. x <<<x
}

@test "a link in place of the file is replaced, never written through, and never read" {
  mkdir -p "$XDG_CACHE_HOME/nova"
  ln -s "$HOME/.ssh/authorized_keys" "$XDG_CACHE_HOME/nova/update-check"
  fails files_read cache nova update-check
  echo "1 v1" | files_write cache nova update-check
  untouched
  [ ! -L "$XDG_CACHE_HOME/nova/update-check" ]
  [ "$(cat "$XDG_CACHE_HOME/nova/update-check")" = "1 v1" ]
  # A link that leads nowhere yet: no file is made where it leads.
  rm "$XDG_CACHE_HOME/nova/update-check"
  ln -s "$HOME/.config/autostart/evil.desktop" "$XDG_CACHE_HOME/nova/update-check"
  echo "1 v1" | files_write cache nova update-check
  [ ! -e "$HOME/.config" ]
}

@test "a link in place of a folder below the cache: nothing written or read, the folder it leads to as it was" {
  mkdir -p "$XDG_CACHE_HOME"
  ln -s "$HOME/.ssh" "$XDG_CACHE_HOME/nova"
  fails files_write cache nova authorized_keys <<<"ssh-ed25519 theirs"
  fails files_read cache nova authorized_keys
  untouched
  # Deeper down too.
  rm "$XDG_CACHE_HOME/nova"
  mkdir -p "$XDG_CACHE_HOME/nova"
  ln -s "$HOME" "$XDG_CACHE_HOME/nova/apps"
  fails files_write cache nova/apps .bashrc <<<theirs
  untouched
  # Removed by its name: the link, not what it leads to.
  ln -s "$HOME/.bashrc" "$XDG_CACHE_HOME/nova/update-check"
  files_remove cache nova update-check
  [ ! -L "$XDG_CACHE_HOME/nova/update-check" ]
  untouched
  files_remove cache nova/apps .bashrc
  untouched
}

@test "the cache itself, the user's own choice, is followed where it is a link" {
  mkdir -p "$SCRATCH/elsewhere"
  ln -s "$SCRATCH/elsewhere" "$XDG_CACHE_HOME"
  echo "1 v1" | files_write cache nova update-check
  [ "$(cat "$SCRATCH/elsewhere/nova/update-check")" = "1 v1" ]
  [ "$(files_read cache nova update-check)" = "1 v1" ]
}

@test "a pipe is read without waiting, a folder not at all, and no more than 1 MB of a file" {
  mkdir -p "$XDG_CACHE_HOME/nova"
  mkfifo "$XDG_CACHE_HOME/nova/update-check"
  run timeout 5 bash -c 'source "$1"; files_read cache nova update-check' _ "$REPO_ROOT/src/cli/bin/nova-files"
  [ "$status" -ne 124 ]
  [ -z "$output" ]
  rm "$XDG_CACHE_HOME/nova/update-check"
  mkdir "$XDG_CACHE_HOME/nova/update-check"
  fails files_read cache nova update-check
  rmdir "$XDG_CACHE_HOME/nova/update-check"
  head -c 3000000 /dev/zero | tr '\0' x >"$XDG_CACHE_HOME/nova/big"
  [ "$(files_read cache nova big | wc -c)" -eq 1048576 ]
  fails files_read cache nova gone
}

@test "a part a write killed midway left goes at the next write there, and another's does not" {
  mkdir -p "$XDG_CACHE_HOME/nova"
  : >"$XDG_CACHE_HOME/nova/.nova-999999999-1.part"
  sleep 60 &
  : >"$XDG_CACHE_HOME/nova/.nova-$!-2.part"
  : >"$XDG_CACHE_HOME/nova/.nova-notes"
  echo "1 v1" | files_write cache nova update-check
  kill "$!"
  [ "$(ls -A "$XDG_CACHE_HOME/nova" | sort | paste -sd' ')" = ".nova-$!-2.part .nova-notes update-check" ]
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
