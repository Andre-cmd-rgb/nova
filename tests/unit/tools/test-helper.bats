#!/usr/bin/env bats

# The unit tests' own rules (tests/unit/test_helper.bash): they refuse to run
# as root, where the programs that run as root ignore their test seams and
# would act on the computer. Root here is a user namespace's (unshare -r),
# which can change nothing outside it; where there is none, the test says so.

load ../test_helper

@test "the unit tests refuse to run as root, saying why" {
  unshare -r true 2>/dev/null || skip "no user namespaces here"
  setup_scratch
  printf '#!/usr/bin/env bats\nload %s\n@test "x" { true; }\n' "$REPO_ROOT/tests/unit/test_helper" >"$SCRATCH/root.bats"
  run unshare -r bats "$SCRATCH/root.bats" </dev/null
  teardown_scratch
  [ "$status" -ne 0 ]
  [[ $output == *"do not run as root"* ]]
}

# needs: a test whose tool is missing is skipped, saying what it needs, but
# fails under NOVA_STRICT_TESTS, as CI runs the tests, where a skip would
# pass what never ran; from a function called in an if as well, where set -e
# would let a failed return go by.
@test "needs skips a test, saying what it needs, and fails it under NOVA_STRICT_TESTS" {
  setup_scratch
  cat >"$SCRATCH/needs.bats" <<BATS
#!/usr/bin/env bats
load $REPO_ROOT/tests/unit/test_helper
missing() { false || needs "a tool"; }
@test "x" { false || needs "a tool"; }
@test "y" { if missing; then true; fi; }
BATS
  run env -u NOVA_STRICT_TESTS bats "$SCRATCH/needs.bats" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "1..2
ok 1 x # skip needs a tool
ok 2 y # skip needs a tool" ]
  run env NOVA_STRICT_TESTS=1 bats "$SCRATCH/needs.bats" </dev/null
  teardown_scratch
  [ "$status" -eq 1 ]
  [[ $output == *"not ok 1 x"*"needs a tool, which CI has"*"not ok 2 y"*"needs a tool, which CI has"* ]]
}

# needs in a $( ) that local takes, in a part of a pipeline, or in a ( ):
# a skip, or an exit 1, ends that alone, and local's status is its own, a
# pipeline's its last part's, so the test went on as though it had run. It
# fails the test there, skipped or strict, before its next command.
@test "needs asked in a \$( ) that local takes, a pipeline or a ( ) fails the test before it goes on" {
  setup_scratch
  cat >"$SCRATCH/sub.bats" <<BATS
#!/usr/bin/env bats
load $REPO_ROOT/tests/unit/test_helper
missing() { needs "a tool"; echo went on; }
@test "local" { local x=\$(missing); touch "$SCRATCH/went-on-1"; }
@test "pipeline" { missing | cat; touch "$SCRATCH/went-on-2"; }
@test "subshell" { ( missing ) || true; touch "$SCRATCH/went-on-3"; }
BATS
  local strict
  for strict in '' 1; do
    run env NOVA_STRICT_TESTS=$strict bats "$SCRATCH/sub.bats" </dev/null
    [ "$status" -eq 1 ]
    [ "$(grep -c '^not ok' <<<"$output")" -eq 3 ]
    [ "$(grep -c 'needs a tool, asked in a \$( ), a ( ) or a pipeline' <<<"$output")" -eq 3 ]
    [ "$(grep -c 'a needs in a \$( ), a ( ) or a pipeline ended the test' <<<"$output")" -eq 3 ]
    [ -z "$(find "$SCRATCH" -maxdepth 1 -name 'went-on-*')" ]
  done
  teardown_scratch
}
