#!/usr/bin/env bats

# theme/wallpapers/version, nova-wallpapers' version: an update downloads the
# pictures again when what they are drawn from changed, and only then.

load ../test_helper

setup() { setup_scratch; }
teardown() { teardown_scratch; }

commit() { # repository file
  echo "$RANDOM$RANDOM" >>"$1/$2"
  git -C "$1" add -A
  GIT_COMMITTER_DATE=2026-12-04T10:00:00Z GIT_AUTHOR_DATE=2026-12-04T10:00:00Z \
    git -C "$1" -c user.name=test -c user.email=test@example.org commit -q -m "$2"
}

@test "two commits to the wallpapers in one second are two versions, and one to anything else is none" {
  local repo=$SCRATCH/repo first second third
  mkdir -p "$repo/src/theme/src" "$repo/theme/palettes/a" "$repo/theme/wallpapers"
  cp "$REPO_ROOT/theme/wallpapers/version" "$repo/theme/wallpapers/version"
  git init -q "$repo"
  commit "$repo" theme/palettes/a/colors.toml
  first=$("$repo/theme/wallpapers/version")
  commit "$repo" src/theme/src/wallpaper.rs
  second=$("$repo/theme/wallpapers/version")
  commit "$repo" src/theme/src/main.rs
  third=$("$repo/theme/wallpapers/version")
  [ "$first" = 20261204.1 ]
  [ "$second" = 20261204.2 ]
  [ "$third" = "$second" ]
  [ "$(vercmp "$second" "$first")" = 1 ]
}
