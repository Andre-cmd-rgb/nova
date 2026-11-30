#!/usr/bin/env bats

# Every check in a bats test can fail it. Bats runs a test under set -e and
# fails it on a command that fails, or on its last one; set -e skips a
# failure on the left of && and one under !, so in the middle of a test
# `[ "$status" -eq 1 ] && [[ $output == … ]]` passed whatever the status
# was, and `! grep -q …` whatever grep found (55 such checks until
# 2026-11-30, none of them hiding a failure then). A check is a line of its
# own, and `fails cmd` (test_helper.bash) is the ! that fails a test
# anywhere. silent-checks.awk reads each test as bash does, and leaves
# alone what is inside an if, a loop, a case, a group or a function, `run !`
# and a test's last statement, whose status is the test's.

load ../test_helper

@test "every check in a bats test can fail it: no && or ! in the middle of one" {
  run bash -c "cd '$REPO_ROOT' && find tests -name '*.bats' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f '$BATS_TEST_DIRNAME/silent-checks.awk'"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the silent-check check sees an && and a ! in the middle of a test, and nothing that can fail" {
  setup_scratch
  # Counted: 9 (&&), 10 (!), 11 (&& at a line's end), 13 (an && no || comes
  # after). Not: a helper's (4, 5); an if, a loop, a case, a group, a
  # subshell or a function the test defines (18-25); run ! (26); what is
  # in quotes over two lines, [[ ]], (( )), $( ), <( ), a comment, a
  # here-string or a heredoc, a } and a ! in it too, one in a $( ) as well
  # (27-45); a && whose failure an || takes (33); a test's last statement
  # (46, 51).
  sed 's/^TEST /@test /' >"$SCRATCH/A.bats" <<'BATS'
#!/usr/bin/env bats

helper() {
  [ -n "$x" ] && [ -n "$y" ]
  ! grep -q a b
}

TEST "silent ones" {
  [ "$status" -eq 1 ] && [[ $output == *x* ]]
  ! grep -q a "$f"
  touch a &&
    touch b
  [ a ] || [ b ] && [ c ]
  true
}

TEST "loud ones" {
  if [ -n "$a" ] && [ -n "$b" ]; then ! false; fi
  while ! [ -e f ] && [ -n "$c" ]; do break; done
  for f in a b; do [ -n "$f" ] && echo "$f"; done
  case $a in x) [ -n "$b" ] && echo ;; esac
  { [ -n "$a" ] && echo; }
  ( [ -n "$a" ] && echo )
  check() { [ -n "$1" ] && ! [ -z "$1" ]; }
  function other { ! false; }
  run ! false
  run bash -c '[ -n "$a" ] && echo
! true'
  [[ -n $a && -n $b ]]
  (( a && b ))
  x=$(true && false)
  diff <(echo a && echo b) <(echo a)
  command -v jq >/dev/null && command -v awk >/dev/null || skip "no jq"
  echo "a && b" 'c && d' # e && f
  grep -q x <<<"$a"
  cat >"$f" <<'EOF'
a && b
}
! c
EOF
  out=$(cat <<EOF
$a && b
EOF
)
  [ "$(printf '%s' "$a && b")" = x ]
  [ -n "$a" ] && [ -n "$b" ]
}

TEST "a last ! counts" {
  true
  ! false
}
BATS
  run awk -f "$BATS_TEST_DIRNAME/silent-checks.awk" "$SCRATCH/A.bats"
  local want
  want=$(printf '%s\n' "9: and" "10: not" "11: and" "13: and" | sed "s#^#$SCRATCH/A.bats:#")
  teardown_scratch
  [ "$output" = "$want" ]
}
