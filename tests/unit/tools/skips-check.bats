#!/usr/bin/env bats

# tools/skips-check, which CI runs on bats' report of its strict run of the
# unit tests (written by tools/bats-report, with each test's file): a test
# skips there only where tests/unit/allowed-skips.txt says why, in its own
# file. workflows.bats checks each skip as it is written; this reads what
# skipped, as bats reported it.

load ../test_helper

# Outside GitHub Actions, whose annotations the first test asks for.
check() { env -u GITHUB_ACTIONS "$REPO_ROOT/tools/skips-check" "$@"; }

setup() {
  setup_scratch
  printf '%s\n' '# The list.' '' \
    'tests/unit/a.bats|-|skip "needs $1"|needs'"'"' own' \
    'tests/unit/a.bats|1|unshare -r true 2>/dev/null || skip "no user namespaces here"|none in CI' \
    'tests/unit/c.bats|1|unshare -r true 2>/dev/null || skip "no user namespaces here"|none in CI' \
    "tests/unit/b.bats|2|[[ -n \$wifi ]] || skip 'no wireless interface'|no card" >"$SCRATCH/allowed"
}

teardown() { teardown_scratch; }

# The words of another file's allowed skip are not allowed: a test can say
# them (s=skip; $s "…", or eval) where no line of the list is.
@test "a report whose skips are all allowed passes, and one with any other fails, naming each" {
  cat >"$SCRATCH/report.tap" <<'TAP'
1..9
suite tests/unit/a.bats
ok 1 runs
ok 2 no namespace # skip no user namespaces here
suite tests/unit/b.bats
ok 3 no card # skip no wireless interface
ok 4 needed # skip needs socat
ok 5 bare # skip
ok 6 from a variable # skip words a $( ) made
ok 7 more words # skip no wireless interface here
ok 8 another file's words # skip no user namespaces here
suite tests/unit/c.bats
not ok 9 failed
# (in test file tests/unit/c.bats, line 3)
TAP
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 5 ]
  [ "${lines[0]}" = "skips-check: skipped where tests/unit/allowed-skips.txt does not allow it (needs fails under NOVA_STRICT_TESTS instead): tests/unit/b.bats: ok 4 needed # skip needs socat" ]
  [[ ${lines[1]} == *": tests/unit/b.bats: ok 5 bare # skip" ]]
  [[ ${lines[2]} == *": tests/unit/b.bats: ok 6 from a variable # skip words a \$( ) made" ]]
  [[ ${lines[3]} == *": tests/unit/b.bats: ok 7 more words # skip no wireless interface here" ]]
  [[ ${lines[4]} == *": tests/unit/b.bats: ok 8 another file's words # skip no user namespaces here" ]]
  run env GITHUB_ACTIONS=true "$REPO_ROOT/tools/skips-check" --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = "::error title=A test skipped in CI::tests/unit/b.bats: ok 4 needed # skip needs socat" ]
  sed -i '/^ok [4-8] /d; s/^1\.\.9$/1..4/' "$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# As bats writes it with tools/bats-report, each file named from where
# bats ran: a skip of its file's allowed words; the same words through a
# variable, one test more than allowed; another file's allowed words
# through an eval; words from a variable, and none. Text cannot read the
# second and the third (recheck169's evade.bats). bats' own TAP report
# names no file, and is refused.
@test "it reads the report bats writes with tools/bats-report, however a skip is said" {
  mkdir -p "$SCRATCH/tests/unit" "$SCRATCH/out" "$SCRATCH/plain"
  # TEST for @test, which bats would read as one of this file's own.
  sed 's/^TEST /@test /' >"$SCRATCH/tests/unit/a.bats" <<'BATS'
#!/usr/bin/env bats
TEST "allowed" { skip "no user namespaces here"; }
TEST "the same words, through a variable" { s=skip; $s "no user namespaces here"; }
TEST "another file's words" { eval 'skip "no wireless interface"'; }
TEST "from a variable" { local why="a tool"; skip "needs $why"; }
TEST "bare" { skip; }
TEST "ran" { true; }
BATS
  cd "$SCRATCH"
  run env -u NOVA_STRICT_TESTS BATS_REPORT_FILENAME=report.tap \
    bats --report-formatter "$REPO_ROOT/tools/bats-report" --output out tests/unit/a.bats </dev/null
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p out/report.tap)" = "suite tests/unit/a.bats" ]
  run check --allowed "$SCRATCH/allowed" out/report.tap
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 4 ]
  [[ ${lines[0]} == *": tests/unit/a.bats: ok 3 another file's words # skip no wireless interface" ]]
  [[ ${lines[1]} == *": tests/unit/a.bats: ok 4 from a variable # skip needs a tool" ]]
  [[ ${lines[2]} == *": tests/unit/a.bats: ok 5 bare # skip"* ]]
  [ "${lines[3]}" = 'skips-check: 2 tests of tests/unit/a.bats skipped with "no user namespaces here", where tests/unit/allowed-skips.txt allows 1' ]
  run env -u NOVA_STRICT_TESTS bats --report-formatter tap --output plain tests/unit/a.bats </dev/null
  run check --allowed "$SCRATCH/allowed" plain/report.tap
  [ "$status" -eq 2 ]
  [[ $output == *"names no file before its first result"* ]]
}

# Each line says how many of its file's tests may skip so, and a file's
# lines with the same words allow as many as they do together: a test given
# a copy of one, or a new test a setup's skip takes, would never run in CI
# either. Another file's lines with the words allow none of them.
@test "words more of a file's tests took than its lines with them allow fail, naming both counts" {
  cat >"$SCRATCH/report.tap" <<'TAP'
1..5
suite tests/unit/a.bats
ok 1 a # skip no user namespaces here
ok 2 b # skip no user namespaces here
suite tests/unit/b.bats
ok 3 c # skip no wireless interface
ok 4 d # skip no wireless interface
suite tests/unit/c.bats
ok 5 e # skip no user namespaces here
TAP
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "$output" = 'skips-check: 2 tests of tests/unit/a.bats skipped with "no user namespaces here", where tests/unit/allowed-skips.txt allows 1' ]
  run env GITHUB_ACTIONS=true "$REPO_ROOT/tools/skips-check" --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = '::error title=More tests skipped in CI than allowed::2 tests of tests/unit/a.bats skipped with "no user namespaces here", where tests/unit/allowed-skips.txt allows 1' ]
  sed -i '/^ok 2 /d; s/^1\.\.5$/1..4/' "$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no report, one with no file for its tests, or no allowed words, is an error rather than a pass" {
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/none.tap"
  [ "$status" -eq 2 ]
  : >"$SCRATCH/empty.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/empty.tap"
  [ "$status" -eq 2 ]
  [[ $output == *"no bats report"* ]]
  # bats' own TAP, whose skips could be any file's.
  printf '1..2\nok 1 x\nsuite tests/unit/a.bats\nok 2 y # skip no user namespaces here\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  [ "$output" = "skips-check: $SCRATCH/report.tap names no file before its first result: bats writes one with tools/bats-report as its report formatter" ]
  printf '1..1\nsuite tests/unit/a.bats\nok 1 x\n' >"$SCRATCH/report.tap"
  printf '# none\n' >"$SCRATCH/nothing"
  run check --allowed "$SCRATCH/nothing" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  # A line with no count of tests is no line of the list.
  echo 'tests/unit/a.bats|unshare -r true 2>/dev/null || skip "no user namespaces here"|none in CI' >>"$SCRATCH/allowed"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  [[ $output == *"has a line that is not <file>|<tests>|<the skip's line>|<why>"* ]]
  run check "$SCRATCH/report.tap" extra
  [ "$status" -eq 2 ]
}

# A run cut short, its report with fewer results than its plan, would pass
# the tests it never got to; one with more is no report of one run.
@test "a report with fewer or more results than its 1..N line is an error" {
  printf '1..5\nok 1 a\nok 2 b\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  [ "$output" = "skips-check: $SCRATCH/report.tap has 2 results, where its 1..5 line says 5: the run did not get to its end" ]
  printf '1..3\nok 1 a\nnot ok 2 b\n# (in test file x.bats, line 3)\n#   ok 3 a line of its output\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  printf '1..1\nok 1 a\nok 2 b # skip no user namespaces here\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 2 ]
  printf '1..3\nsuite tests/unit/a.bats\nok 1 a\nnot ok 2 b\nok 3 c # skip no user namespaces here\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
}

# The list it reads by default is the one workflows.bats checks, and each
# of its skips with words of their own is allowed by it, in its file, as
# many times as its line says.
@test "every skip tests/unit/allowed-skips.txt lists is allowed, as often as it says, but needs' own" {
  local entry tests words i n=0
  {
    while IFS= read -r entry; do
      [[ $entry =~ ^([^|]+)\|([^|]+)\|.*skip\ \"([^\"]+)\" ]]
      echo "suite ${BASH_REMATCH[1]}"
      tests=${BASH_REMATCH[2]} words=${BASH_REMATCH[3]}
      [[ $tests != - ]] || tests=1
      for ((i = 0; i < tests; i++)); do
        n=$((n + 1))
        echo "ok $n a test # skip $words"
      done
    done < <(grep -vE '^(#|$)' "$REPO_ROOT/tests/unit/allowed-skips.txt")
  } >"$SCRATCH/results"
  { echo "1..$n"; cat "$SCRATCH/results"; } >"$SCRATCH/report.tap"
  run check "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "$output" = "skips-check: skipped where tests/unit/allowed-skips.txt does not allow it (needs fails under NOVA_STRICT_TESTS instead): tests/unit/test_helper.bash: ok 1 a test # skip needs \$1" ]
}
