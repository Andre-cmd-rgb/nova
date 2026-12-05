#!/usr/bin/env bats

# tools/skips-check, which CI runs on bats' report of its strict run of the
# unit tests: a test skips there only where tests/unit/allowed-skips.txt
# says why. workflows.bats checks each skip as it is written; this reads
# what skipped, as bats reported it.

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

@test "a report whose skips are all allowed passes, and one with any other fails, naming each" {
  cat >"$SCRATCH/report.tap" <<'TAP'
1..8
ok 1 runs
ok 2 no namespace # skip no user namespaces here
ok 3 no card # skip no wireless interface
ok 4 needed # skip needs socat
ok 5 bare # skip
ok 6 from a variable # skip words a $( ) made
ok 7 more words # skip no user namespaces here to run it as root
not ok 8 failed
# (in test file tests/unit/c.bats, line 3)
TAP
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 4 ]
  [[ ${lines[0]} == "skips-check: skipped where"*": ok 4 needed # skip needs socat" ]]
  [[ ${lines[1]} == *": ok 5 bare # skip" ]]
  [[ ${lines[2]} == *": ok 6 from a variable # skip words a \$( ) made" ]]
  [[ ${lines[3]} == *": ok 7 more words # skip no user namespaces here to run it as root" ]]
  run env GITHUB_ACTIONS=true "$REPO_ROOT/tools/skips-check" --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = "::error title=A test skipped in CI::ok 4 needed # skip needs socat" ]
  sed -i '/^ok [4-7] /d; s/^1\.\.8$/1..4/' "$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# As bats writes it: a skip of the allowed words, one whose words came from
# a variable, and one with none.
@test "it reads the report bats writes" {
  cat >"$SCRATCH/a.bats" <<'BATS'
#!/usr/bin/env bats
@test "allowed" { skip "no user namespaces here"; }
@test "from a variable" { local why="a tool"; skip "needs $why"; }
@test "bare" { skip; }
@test "ran" { true; }
BATS
  mkdir "$SCRATCH/out"
  run env -u NOVA_STRICT_TESTS bats --report-formatter tap --output "$SCRATCH/out" "$SCRATCH/a.bats" </dev/null
  [ "$status" -eq 0 ]
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/out/report.tap"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ ${lines[0]} == *": ok 2 from a variable # skip needs a tool" ]]
  [[ ${lines[1]} == *": ok 3 bare # skip"* ]]
}

# Each line says how many tests may skip so, and the lines with the same
# words allow as many as they do together: a test given a copy of one, or
# a new test a setup's skip takes, would never run in CI either.
@test "words more tests took than the lines with them allow fail, naming both counts" {
  cat >"$SCRATCH/report.tap" <<'TAP'
1..5
ok 1 a # skip no user namespaces here
ok 2 b # skip no wireless interface
ok 3 c # skip no user namespaces here
ok 4 d # skip no wireless interface
ok 5 e # skip no user namespaces here
TAP
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "$output" = 'skips-check: 3 tests skipped with "no user namespaces here", where tests/unit/allowed-skips.txt allows 2' ]
  run env GITHUB_ACTIONS=true "$REPO_ROOT/tools/skips-check" --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = '::error title=More tests skipped in CI than allowed::3 tests skipped with "no user namespaces here", where tests/unit/allowed-skips.txt allows 2' ]
  sed -i '/^ok 5 /d; s/^1\.\.5$/1..4/' "$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no report, or no allowed words, is an error rather than a pass" {
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/none.tap"
  [ "$status" -eq 2 ]
  : >"$SCRATCH/empty.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/empty.tap"
  [ "$status" -eq 2 ]
  [[ $output == *"no bats report"* ]]
  printf '1..1\nok 1 x\n' >"$SCRATCH/report.tap"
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
  printf '1..3\nok 1 a\nnot ok 2 b\nok 3 c # skip no user namespaces here\n' >"$SCRATCH/report.tap"
  run check --allowed "$SCRATCH/allowed" "$SCRATCH/report.tap"
  [ "$status" -eq 0 ]
}

# The list it reads by default is the one workflows.bats checks, and each
# of its skips with words of their own is allowed by it, as many times as
# its line says.
@test "every skip tests/unit/allowed-skips.txt lists is allowed, as often as it says, but needs' own" {
  local entry tests words i n=0
  {
    while IFS= read -r entry; do
      [[ $entry =~ ^[^|]+\|([^|]+)\|.*skip\ \"([^\"]+)\" ]]
      tests=${BASH_REMATCH[1]} words=${BASH_REMATCH[2]}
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
  [ "$output" = "skips-check: skipped where tests/unit/allowed-skips.txt does not allow it (needs fails under NOVA_STRICT_TESTS instead): ok 1 a test # skip needs \$1" ]
}
