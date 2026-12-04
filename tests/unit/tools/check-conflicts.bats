#!/usr/bin/env bats

# make check-conflicts (in make lint): a merge's or a rebase's conflict
# markers in a file of the repository, committed or not yet, fail the lint;
# a line of = alone, a Markdown heading's, does not. Run by the Makefile in
# a scratch repository of the test's own. The markers are written by printf
# here, so that no line of this file starts with one.

load ../test_helper

setup() {
  setup_scratch
  repo=$SCRATCH/repo
  mkdir -p "$repo"
  git -C "$repo" init -q
}

teardown() { teardown_scratch; }

conflicts() {
  make -s --no-print-directory -f "$REPO_ROOT/Makefile" -C "$1" check-conflicts
}

@test "a conflict marker, committed or not, fails the lint, and is listed" {
  printf 'one\n%s HEAD\nours\n=======\ntheirs\n%s topic\n' '<<<<<<<' '>>>>>>>' >"$repo/notes.md"
  git -C "$repo" add notes.md
  printf 'a\n%s 1a2b3c4 (fix: words)\n' '>>>>>>>' >"$repo/new.txt"
  run conflicts "$repo"
  [ "$status" -ne 0 ]
  [[ $output == *"notes.md:2:<<<<<<< HEAD"* ]]
  [[ $output == *"notes.md:6:>>>>>>> topic"* ]]
  [[ $output == *"new.txt:2:>>>>>>> 1a2b3c4"* ]]
  [[ $output == *"conflict markers, listed above"* ]]
}

@test "a heading's line of =, and a marker's text away from a line's start, pass" {
  printf 'Title\n=======\n\nSay %s HEAD in a sentence.\n' '<<<<<<<' >"$repo/README.md"
  git -C "$repo" add README.md
  run conflicts "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# git merges no binary file by line, so it never writes markers into one; a
# picture's bytes may still hold a marker's after a newline, which is no
# conflict. A text file beside it still fails.
@test "a binary file whose bytes hold a marker's after a newline passes; a text file's marker beside it does not" {
  printf '\x89PNG\r\n\x1a\n\x00\x00%s ours\n%s theirs\n\x00' '<<<<<<<' '>>>>>>>' >"$repo/picture.png"
  git -C "$repo" add picture.png
  run conflicts "$repo"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf 'text\n%s topic\n' '>>>>>>>' >"$repo/notes.txt"
  run conflicts "$repo"
  [ "$status" -ne 0 ]
  [[ $output == *"notes.txt:2:>>>>>>> topic"* ]]
  [[ $output != *picture.png* ]]
}

@test "git grep failing, out of a repository, fails the lint" {
  mkdir -p "$SCRATCH/plain"
  GIT_CEILING_DIRECTORIES=$SCRATCH run conflicts "$SCRATCH/plain"
  [ "$status" -ne 0 ]
  [[ $output != *"conflict markers"* ]]
}
