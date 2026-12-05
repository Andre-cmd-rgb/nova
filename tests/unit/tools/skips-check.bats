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
    'tests/unit/a.bats|skip "needs $1"|needs'"'"' own' \
    'tests/unit/a.bats|unshare -r true 2>/dev/null || skip "no user namespaces here"|none in CI' \
    "tests/unit/b.bats|[[ -n \$wifi ]] || skip 'no wireless interface'|no card" >"$SCRATCH/allowed"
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
  sed -i '/^ok [4-7] /d' "$SCRATCH/report.tap"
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
  run check "$SCRATCH/report.tap" extra
  [ "$status" -eq 2 ]
}

# The list it reads by default is the one workflows.bats checks, and each
# of its skips with words of their own is allowed by it.
@test "every skip tests/unit/allowed-skips.txt lists is allowed, but needs' own" {
  local entry line words n=0
  {
    echo 1..99
    while IFS= read -r entry; do
      line=${entry#*|}
      line=${line%|*}
      [[ $line =~ skip\ \"([^\"]+)\" ]]
      words=${BASH_REMATCH[1]}
      n=$((n + 1))
      echo "ok $n a test # skip $words"
    done < <(grep -vE '^(#|$)' "$REPO_ROOT/tests/unit/allowed-skips.txt")
  } >"$SCRATCH/report.tap"
  run check "$SCRATCH/report.tap"
  [ "$status" -eq 1 ]
  [ "$output" = "skips-check: skipped where tests/unit/allowed-skips.txt does not allow it (needs fails under NOVA_STRICT_TESTS instead): ok 1 a test # skip needs \$1" ]
}
