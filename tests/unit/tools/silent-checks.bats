#!/usr/bin/env bats

# Every check in a bats test can fail it. Bats runs a test under set -e and
# fails it on a command that fails, or on its last one; set -e skips a
# failure on the left of && and one under !, so in the middle of a test
# `[ "$status" -eq 1 ] && [[ $output == … ]]` passed whatever the status
# was, and `! grep -q …` whatever grep found (59 such checks until
# 2026-11-30, none of them hiding a failure then). The same holds in the
# body of an if, a case or a { } group, and in a loop's body, whose last
# statement counts on the last turn alone (6 more until 2026-12-03). A check
# is a line of its own, and `fails cmd` (test_helper.bash) is the ! that
# fails a test anywhere. silent-checks.awk reads each test as bash does. It
# leaves alone a condition (an if's, a loop's), a function the test
# defines, `run !`, an && followed by a jump, a skip or a variable set (`[
# -e "$f" ] && continue`), a failure an || takes to a skip, a failure or a
# jump (`|| skip`, `|| needs`, `|| fail`, `|| false`, `|| return`, `||
# exit`, `|| continue`, `|| break`; not `|| true`), and the last statement
# of a test or a ( ) subshell, whose status is the test's or the
# subshell's. Nor may a test do less where a tool is missing: an if that
# looks for one (`if command -v xmllint …; then xmllint …; fi`) passed
# without it, in CI as well, and so did a `return 0` (6 such tests until
# 2026-12-05); `command -v X >/dev/null || needs X` skips the test, or
# fails it under CI's NOVA_STRICT_TESTS.

load ../test_helper

@test "every check in a bats test can fail it: no && or ! in the middle of one, no probe, no early pass" {
  run bash -c "cd '$REPO_ROOT' && find tests -name '*.bats' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f '$BATS_TEST_DIRNAME/silent-checks.awk'"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the silent-check check sees an && and a ! in the middle of a test, and nothing that can fail" {
  setup_scratch
  # Counted: at a test's level, 9 (&&), 10 (!), 11 (&& at a line's end), 13
  # (an && no || comes after), 14 and 15 (an || that takes nothing); in a
  # loop's body 16 and 18, an if's 21 and 25, a case's 28 and 30, a group's
  # 33, a subshell's but its last 34; 39 (an @test line that ends in a
  # comment). Not: a helper's (4, 5); a condition, if, elif or while, and
  # one in a body (44, 45, 48), a group in one (49); && continue and && a
  # variable set (46); || continue (47); a subshell's last statement (51); a
  # function the test defines (52-54); run ! (55); what is in quotes over
  # two lines, [[ ]], (( )), $( ), <( ), a comment, a here-string or a
  # heredoc, a } and a ! in it too, one in a $( ) as well (56-78); an &&
  # whose failure an || takes to a skip, a failure or a return (62-65), or
  # that leads to a skip (66); a test's last statement (79, 84).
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
  [ a ] && [ b ] || true
  [ a ] && [ b ] || echo no
  for f in a b; do [ -n "$f" ] && [ -e "$f" ]; done
  while read -r f; do
    ! grep -q x "$f"
  done <"$list"
  if [ -n "$a" ]; then
    [ a ] && [ b ]
  elif [ -n "$b" ]; then
    true
  else
    ! [ c ]
  fi
  case $a in
    x) [ a ] && [ b ] ;;
    y)
      ! [ c ]
      ;;
  esac
  { [ a ] && [ b ]; true; }
  ( [ a ] && [ b ]; true )
  true
}

TEST "a brace line ending in a comment" { # a note
  [ a ] && [ b ]
  true
}

TEST "loud ones" {
  if [ -n "$a" ] && [ -n "$b" ]; then true; elif ! [ -n "$c" ] && [ d ]; then true; fi
  while ! [ -e f ] && [ -n "$c" ]; do break; done
  for f in a b; do [ -e "$f" ] && continue; [ -n "$f" ] && found=$f; done
  for f in a b; do [[ $f == a ]] && [ -n "$f" ] || continue; done
  for f in a b; do if [ a ] && [ b ]; then true; fi; done
  if { [ a ] && [ b ]; }; then true; fi
  case $a in x) true ;; esac
  ( cd "$d" && true )
  check() { [ -n "$1" ] && ! [ -z "$1" ]; }
  function other { ! false; }
  check2() { for x in a; do [ a ] && [ b ]; done; }
  run ! false
  run bash -c '[ -n "$a" ] && echo
! true'
  [[ -n $a && -n $b ]]
  (( a && b ))
  x=$(true && false)
  diff <(echo a && echo b) <(echo a)
  command -v jq >/dev/null && command -v awk >/dev/null || skip "no jq"
  [ a ] && [ b ] || fail "not both"
  [ a ] && [ b ] || false
  ! [ a ] || return 1
  [ -n "$a" ] && skip "a is set"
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
  want=$(printf '%s\n' "9: and" "10: not" "11: and" "13: and" "14: and" "15: and" "16: and" "18: not" \
    "21: and" "25: not" "28: and" "30: not" "33: and" "34: and" "39: and" | sed "s#^#$SCRATCH/A.bats:#")
  teardown_scratch
  [ "$output" = "$want" ]
}

# A test that does less where a tool is missing passes there as though it
# had run: an if that looks for the tool (a probe), or a return that ends
# the test early. Counted: in an if's, an elif's, a while's and an until's
# condition, after && there too (9, 11-14); a return 0, an exit 0, and a
# return with no status after && or alone (15-17, 19). Not: a probe under
# !, or one that leads to needs (23, 24); command without -v (25); in a
# function the test defines, or in quotes (26, 27); a return an || leads
# to, or one with another status (28, 29); an exit in a subshell (30); a
# helper's (4, 5).
@test "the silent-check check sees a probe for a tool and a return that ends a test as a pass" {
  setup_scratch
  sed 's/^TEST /@test /' >"$SCRATCH/C.bats" <<'BATS'
#!/usr/bin/env bats

helper() {
  if command -v x >/dev/null; then x; fi
  [[ -n $x ]] || return 0
}

TEST "quiet ones" {
  if command -v x >/dev/null; then x --check; fi
  if [ -n "$a" ]; then true
  elif command -V y >/dev/null; then y; fi
  while which z; do break; done
  if [[ -r f ]] && type -P z >/dev/null; then hash z; fi
  until hash w; do break; done
  command -v x >/dev/null || return 0
  [[ -z $x ]] && exit 0
  [[ -z $x ]] && return
  true
  return
}

TEST "loud ones" {
  if ! command -v x >/dev/null; then needs x; fi
  command -v x >/dev/null || needs x
  if command true; then true; fi
  check() { if command -v x; then return 0; fi; }
  run bash -c 'if command -v x; then exit 0; fi'
  [[ -n $x ]] || return
  [[ -n $x ]] || return 1
  ( exit 0 )
  true
}
BATS
  run awk -f "$BATS_TEST_DIRNAME/silent-checks.awk" "$SCRATCH/C.bats"
  local want
  want=$(printf '%s\n' "9: probe" "11: probe" "12: probe" "13: probe" "14: probe" "15: return" "16: return" \
    "17: return" "19: return" | sed "s#^#$SCRATCH/C.bats:#")
  teardown_scratch
  [ "$output" = "$want" ]
}

# The same reader lists each skip and needs (-v list=skips) for
# workflows.bats, which lets a test skip in CI only where it says why: one in
# a helper, setup or a case's branch as well as a test's own, and no word in
# quotes, a heredoc or a comment, a variable's name or a function's; with
# where each is, a test's own code (@test) or a function's, which
# workflows.bats counts the tests it skips by. needs, which fails under
# NOVA_STRICT_TESTS, is a skip to the silent-check check too (26). Lines
# continued in a $( ) or a [[ ]] (8, 10) still count.
@test "the skip list finds each skip and needs a file runs, at its line, and nothing else" {
  setup_scratch
  sed 's/^TEST /@test /' >"$SCRATCH/B.bats" <<'BATS'
#!/usr/bin/env bats

needs() {
  command -v a >/dev/null && command -v b >/dev/null || needs "a and b"
}

setup() {
  x=$(printf '%s' \
    a)
  [[ -n $x && \
    -n $x ]] || skip "no x"
  case $x in
    a) ;;
    *) needs "an a" ;;
  esac
}

TEST "neither in quotes, a heredoc, a comment, a name or a variable" {
  echo "skip this" 'needs that' # skip
  cat <<'EOF'
skip
needs
EOF
  local skip=1 needs
  NOVA_BOOT_CHECK=skip run true
  command -v a >/dev/null && command -v b >/dev/null || needs "a and b"
  [ "$skip" = 1 ] && [ -n "$x" ]
  if [ -z "$x" ]; then needs x; else skip "x is set"; fi
}

function helper {
  skip "in a helper"
}
# The file's own code, outside a function or a test.
skip "here"
BATS
  run awk -v list=skips -f "$BATS_TEST_DIRNAME/silent-checks.awk" "$SCRATCH/B.bats"
  local want
  want=$(printf '%s\n' "4: needs needs()" "11: skip setup()" "14: needs setup()" "26: needs @test" "28: needs @test" "28: skip @test" "32: skip helper()" "35: skip -" |
    sed "s#^#$SCRATCH/B.bats:#")
  [ "$output" = "$want" ]
  run awk -f "$BATS_TEST_DIRNAME/silent-checks.awk" "$SCRATCH/B.bats"
  teardown_scratch
  [ "$output" = "$SCRATCH/B.bats:27: and" ]
}
