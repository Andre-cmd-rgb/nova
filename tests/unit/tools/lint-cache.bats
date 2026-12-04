#!/usr/bin/env bats

# tools/lint-cache: Nova's Bash and Rust reach the user's cache, which any
# Flatpak given xdg-cache can write to, only in the files it lists, each with
# why. The tree passes; a new use, in Bash or Rust, fails; a comment does not;
# and the list itself is kept short: a file on it that is gone, or no longer
# uses the cache, fails the whole tree's check.

load ../test_helper

setup() {
  setup_scratch
  LINT=$REPO_ROOT/tools/lint-cache
}

teardown() { teardown_scratch; }

@test "the tree uses the cache only in the files the lint lists" {
  run "$LINT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a new use of the cache fails, in Bash and in Rust, and one in a comment does not" {
  local use
  for use in 'dir=${XDG_CACHE_HOME:-$HOME/.cache}/nova' 'dir=~/.cache/nova' 'dir="${HOME}/.cache"' 'mkdir -p "$HOME/.cache"'; do
    printf '#!/bin/bash\nset -euo pipefail\n%s\n' "$use" >"$SCRATCH/new-script"
    run "$LINT" "$SCRATCH/new-script"
    [ "$status" -eq 1 ]
    [[ $output == "$SCRATCH/new-script:3:$use (the cache: "* ]]
  done
  for use in 'let dir = home.join(".cache");' 'let dir = std::env::var_os("XDG_CACHE_HOME");' 'let dir = format!("{home}/.cache/nova");'; do
    printf 'fn main() {\n    %s\n}\n' "$use" >"$SCRATCH/new.rs"
    run "$LINT" "$SCRATCH/new.rs"
    [ "$status" -eq 1 ]
    [[ $output == "$SCRATCH/new.rs:2:    $use (the cache: "* ]]
  done
  printf '#!/bin/bash\n# kept in ~/.cache/nova, $XDG_CACHE_HOME\n  # indented too: ~/.cache\nstate=$HOME/.local/state\n' >"$SCRATCH/commented"
  printf '//! in ~/.cache\n/// XDG_CACHE_HOME\n    // ".cache"\nfn cached() {}\n' >"$SCRATCH/commented.rs"
  run "$LINT" "$SCRATCH/commented" "$SCRATCH/commented.rs"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # A file the lint lists may use it, wherever it is run from.
  run bash -c 'cd / && "$1" "$2"' _ "$LINT" "$REPO_ROOT/src/cli/bin/nova-files"
  [ "$status" -eq 0 ]
  run "$LINT" --verbose
  [ "$status" -eq 2 ]
}

@test "a file on the list that is gone or no longer uses the cache fails the whole tree's check" {
  local tree=$SCRATCH/tree
  mkdir -p "$tree/tools" "$tree/src/cli/bin" "$tree/src/apps/bin"
  cp "$REPO_ROOT/tools/lint-cache" "$REPO_ROOT/tools/lint-patterns" "$tree/tools/"
  # One listed that still uses it, one listed that no longer does, and one
  # new, not listed.
  printf '#!/bin/bash\nset -euo pipefail\nroot=${XDG_CACHE_HOME:-$HOME/.cache}\n' >"$tree/src/cli/bin/nova-files"
  printf '#!/bin/bash\nset -euo pipefail\ndir=$XDG_STATE_HOME/nova\n' >"$tree/src/cli/bin/nova-update"
  printf '#!/bin/bash\nset -euo pipefail\ndir=$HOME/.cache/new\n' >"$tree/src/apps/bin/nova-apps-new"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" init -q
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" add -A
  run env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$tree/tools/lint-cache"
  [ "$status" -eq 1 ]
  [[ $output == *'src/apps/bin/nova-apps-new:3:dir=$HOME/.cache/new (the cache: '* ]]
  [[ $output == *"src/cli/bin/nova-update: listed in tools/lint-cache, and no longer uses the cache: take it off the list"* ]]
  [[ $output == *"src/theme/src/paths.rs: listed in tools/lint-cache, and gone: take it off the list"* ]]
  [[ $output != *"src/cli/bin/nova-files"* ]]
}
