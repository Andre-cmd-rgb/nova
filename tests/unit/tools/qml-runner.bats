#!/usr/bin/env bats

# tests/qml/run reads what each test says from qs's own output, and gives
# each test a runtime folder of its own. It runs the tests beside it, so a
# copy of it runs here among tests of this file's own, with a stand-in qs
# (fixtures/qml-runner/qs) first on PATH, whose log file lacks its last
# line as it ends: qs writes that file on a thread of its own, and under
# load a test that had passed failed as "(exit 0)", its last lines and DONE
# missing. And it runs qs with its crash handler off, so that a test that
# crashes Quickshell leaves no crash reporter, or shell started again, behind.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/qml" "$SCRATCH/bin" "$SCRATCH/root/usr/share/nova/shell/plugins"
  cp "$REPO_ROOT/tests/qml/run" "$SCRATCH/qml/run"
  cp "$BATS_TEST_DIRNAME/fixtures/qml-runner/qs" "$SCRATCH/bin/qs"
  echo '[]' >"$SCRATCH/root/usr/share/nova/shell/plugins/index.json"
}

teardown() {
  teardown_scratch
}

runner() {
  PATH="$SCRATCH/bin:$PATH" TMPDIR="$SCRATCH" "$SCRATCH/qml/run" --root "$SCRATCH/root" "$@"
}

@test "a test's last lines count, though qs's log file has not caught up as it ends" {
  printf '// says: ok   one\n// says: ok   two\n// says: DONE\n' >"$SCRATCH/qml/late-test.qml"
  run runner late
  [ "$status" -eq 0 ]
  [ "$output" = "ok   late-test (2 checks)" ]
}

@test "a FAIL among a test's lines fails it, and is shown" {
  printf '// says: ok   one\n// says: FAIL two\n// says: DONE\n' >"$SCRATCH/qml/fails-test.qml"
  run runner fails
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL fails-test (exit 0)
  ok   one
  FAIL two" ]
}

@test "a file one test leaves in its runtime folder is not there for the next" {
  printf '// leaves: status.json\n// says: ok   left\n// says: DONE\n' >"$SCRATCH/qml/a-test.qml"
  printf '// finds: status.json\n// says: ok   looked\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  run runner a b
  [ "$status" -eq 0 ]
  [ "$output" = "ok   a-test (1 checks)
ok   b-test (1 checks)" ]
}

@test "a test's qs runs with its crash handler off" {
  printf '// env: QS_DISABLE_CRASH_HANDLER=1\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/handler-test.qml"
  run runner handler
  [ "$status" -eq 0 ]
  [ "$output" = "ok   handler-test (1 checks)" ]
}

# What fails a test besides a FAIL: each would pass if the runner did not
# look for it.

@test "a test that ends without DONE fails, though qs ends well" {
  printf '// says: ok   one\n' >"$SCRATCH/qml/early-test.qml"
  run runner early
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL early-test (exit 0)
  ok   one" ]
}

@test "a test whose qs ends badly after DONE fails" {
  printf '// says: ok   one\n// says: DONE\n// exits: 1\n' >"$SCRATCH/qml/crash-test.qml"
  run runner crash
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL crash-test (exit 1)
  ok   one" ]
}

@test "a warning of qs's fails a test, and is shown; one the test names on a warns: line does not" {
  printf '// says: ok   one\n// prints:   WARN scene: a binding loop\n// says: DONE\n' >"$SCRATCH/qml/warns-test.qml"
  printf '// warns: a binding loop\n// says: ok   one\n// prints:   WARN scene: a binding loop\n// says: DONE\n' >"$SCRATCH/qml/named-test.qml"
  run runner warns named
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL warns-test (exit 0)
  ok   one
    WARN scene: a binding loop
ok   named-test (1 checks)" ]
}

# A test that needs a patch of Nova's Quickshell, which CI builds
# (packaging/quickshell), is skipped on a computer whose qs lacks it, as
# this one's may; under NOVA_STRICT_TESTS, as CI runs the tests, it fails.
@test "a test that needs a patch this qs lacks is skipped, saying so, and fails under NOVA_STRICT_TESTS" {
  printf '// quickshell: some-patch\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/patched-test.qml"
  NOVA_STRICT_TESTS='' run runner patched
  [ "$status" -eq 0 ]
  [ "$output" = "skip patched-test (needs Nova's Quickshell, with some-patch: packaging/quickshell)" ]
  NOVA_STRICT_TESTS=1 run runner patched
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL patched-test (needs Nova's Quickshell, with some-patch: packaging/quickshell)" ]
}
