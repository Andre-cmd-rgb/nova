#!/usr/bin/env bats

# tests/qml/run reads what each test says from qs's own output, and gives
# each test a home, a runtime folder and an output of its own, which a
# process an earlier test left running cannot reach; a test with a bad stub
# fails, and leaves nothing for the next. It runs the tests beside it, so a
# copy of it runs here among tests of this file's own, with a stand-in qs
# (fixtures/qml-runner/qs) first on PATH, whose log file lacks its last
# line as it ends: qs writes that file on a thread of its own, and under
# load a test that had passed failed as "(exit 0)", its last lines and DONE
# missing. And it runs qs with its crash handler off, so that a test that
# crashes Quickshell leaves no crash reporter, or shell started again, behind,
# and tells it the uid root's files show as where no uid is root's
# (NOVA_TEST_ROOT_UID), as bin/join-enterprise's tests do: in the tests'
# sandbox, without it, no certificate a test gives the network panel is one
# only root and the user can change.
# A test that says NEEDS is skipped only when nothing went wrong before it.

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

@test "a test's qs is told the uid root's files show as where no uid is root's, the overflow uid (NOVA_TEST_ROOT_UID)" {
  printf '// env: NOVA_TEST_ROOT_UID=%s\n// says: ok   one\n// says: DONE\n' "$(</proc/sys/kernel/overflowuid)" >"$SCRATCH/qml/root-uid-test.qml"
  run runner root-uid
  [ "$status" -eq 0 ]
  [ "$output" = "ok   root-uid-test (1 checks)" ]
}

# A process a test left running (a command it started detached) writes into
# that test's home and output late, while the next test runs: into the next
# test's own, when both were at one path. The first test says more than the
# second, so that what is written at the end of its output stays past the
# second's lines.
@test "what a process an earlier test left running writes late, to its home or its output, the next test does not get" {
  {
    printf '// lingers:   WARN scene: written late, by the test before\n'
    printf '// says: ok   a check with a long line, said so that this output is longer than the next one\n%.0s' 1 2 3 4 5 6
    printf '// says: DONE\n'
  } >"$SCRATCH/qml/before-test.qml"
  printf '// lets go\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/after-test.qml"
  run runner before after
  [ "$status" -eq 0 ]
  [ "$output" = "ok   before-test (6 checks)
ok   after-test (1 checks)" ]
}

# A stub line the runner refuses fails its test before anything is made:
# not the stubs on the lines before it, which would be on PATH for the tests
# after, nor its runtime folder.
@test "a test with a bad stub fails, and leaves no stub or folder of its own to the next" {
  mkdir -p "$SCRATCH/qml/stubs"
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/qml/stubs/record"
  printf '// stub: bin/nova-x record\n// stub: ../out-of-it record\n// says: DONE\n' >"$SCRATCH/qml/bad-test.qml"
  printf '// finds: ../bin/nova-x\n// finds: ../run.*\n// finds: ../home.*\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/next-test.qml"
  run runner bad next
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL bad-test (bad stub: ../out-of-it record)
ok   next-test (1 checks)" ]
}

# A stub a test puts in its home (home/<path>, as the mobile data tests'
# modem helper) is in the home it runs with, and goes with it.
@test "a stub in a test's home is in the home it runs with, and not in the next test's" {
  mkdir -p "$SCRATCH/qml/stubs"
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/qml/stubs/record"
  printf '// stub: home/tools/bin/helper record\n// has: tools/bin/helper\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/home-test.qml"
  printf '// finds: ../home.*/tools\n// finds: ../home\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/later-test.qml"
  run runner home later
  [ "$status" -eq 0 ]
  [ "$output" = "ok   home-test (1 checks)
ok   later-test (1 checks)" ]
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

# A test that finds the machine lacks what it needs says NEEDS and ends,
# before DONE (svg-files-test.qml, on a Qt SVG that draws an <image> from a
# file). It is skipped only when nothing else went wrong first: a NEEDS
# would otherwise hide a FAIL, a warning or a crash.

@test "a test that says NEEDS, and ends well, is skipped, saying what it needs; under NOVA_STRICT_TESTS it fails" {
  printf '// says: ok   one\n// says: NEEDS a thing this machine lacks\n' >"$SCRATCH/qml/needs-test.qml"
  NOVA_STRICT_TESTS='' run runner needs
  [ "$status" -eq 0 ]
  [ "$output" = "skip needs-test (needs a thing this machine lacks)" ]
  NOVA_STRICT_TESTS=1 run runner needs
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL needs-test (needs a thing this machine lacks)" ]
}

@test "a test that says NEEDS after a FAIL fails, and shows it" {
  printf '// says: FAIL one\n// says: NEEDS a thing this machine lacks\n' >"$SCRATCH/qml/needs-test.qml"
  run runner needs
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL needs-test (exit 0)
  FAIL one" ]
}

@test "a test that says NEEDS beside a warning of qs's fails, and shows it" {
  printf '// says: ok   one\n// prints:   WARN scene: a binding loop\n// says: NEEDS a thing this machine lacks\n' >"$SCRATCH/qml/needs-test.qml"
  run runner needs
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL needs-test (exit 0)
  ok   one
    WARN scene: a binding loop" ]
}

@test "a test that says NEEDS and ends badly fails" {
  printf '// says: ok   one\n// says: NEEDS a thing this machine lacks\n// exits: 1\n' >"$SCRATCH/qml/needs-test.qml"
  run runner needs
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL needs-test (exit 1)
  ok   one" ]
}

# Quickshell listens in each test's runtime folder, and Qt takes a socket's
# path of 106 bytes at most: under a deeper scratch folder it cannot, and
# every test failed on Quickshell's "Failed to start IPC server", which does
# not say that the path is too long, nor what to do.
@test "a scratch folder too deep for Quickshell's socket is refused, saying so, and no test runs" {
  printf '// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/one-test.qml"
  local deep
  deep=$SCRATCH/$(printf 'd%.0s' {1..100})
  mkdir "$deep"
  PATH="$SCRATCH/bin:$PATH" TMPDIR="$deep" run "$SCRATCH/qml/run" --root "$SCRATCH/root" one
  [ "$status" -eq 2 ]
  [[ $output == "qml tests: the scratch folder's path is too long ($deep/"* ]]
  [[ $output == *"set TMPDIR to a shorter folder" ]]
  [[ $output != *one-test* ]]
  [ -z "$(ls -A "$deep")" ]
}

# A TMPDIR whose longest socket path, a test's under Quickshell's longest
# id, is <bytes> long: what mktemp makes in it and what the runner makes
# under that, past TMPDIR, are 60 bytes.
tmpdir_for() { # bytes
  local dir=$SCRATCH/ under=/tmp.XXXXXXXXXX/run.1/quickshell/by-id/xxxxxxxxxxxx/ipc.sock
  ((${#dir} < $1 - ${#under})) || { echo "the scratch, $SCRATCH, is too deep for a TMPDIR of $(($1 - ${#under})) bytes" >&2; return 1; }
  while ((${#dir} < $1 - ${#under})); do dir+=d; done
  mkdir "$dir"
  printf '%s\n' "$dir"
}

# At the edge: Quickshell listened at 106 bytes and not at 107.
@test "a scratch folder whose longest socket path is 106 bytes runs its tests; one of 107 is refused" {
  printf '// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/one-test.qml"
  local fits over
  fits=$(tmpdir_for 106)
  PATH="$SCRATCH/bin:$PATH" TMPDIR="$fits" run "$SCRATCH/qml/run" --root "$SCRATCH/root" one
  [ "$status" -eq 0 ]
  [ "$output" = "ok   one-test (1 checks)" ]
  rmdir "$fits"
  over=$(tmpdir_for 107)
  PATH="$SCRATCH/bin:$PATH" TMPDIR="$over" run "$SCRATCH/qml/run" --root "$SCRATCH/root" one
  [ "$status" -eq 2 ]
  [[ $output == "qml tests: the scratch folder's path is too long ($over/tmp."* ]]
  [[ $output == *"/run.1/quickshell/by-id/xxxxxxxxxxxx/ipc.sock, would pass the 106 bytes"* ]]
  rmdir "$over"
}

# CI keeps each test's time (NOVA_QML_TIMES) for tests/test-times, which
# tools/test-shards splits the tests into its parts by.
@test "with NOVA_QML_TIMES each test that ran adds how long it took, by its file; without, none is written" {
  printf '// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/a-test.qml"
  printf '// says: ok   two\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  NOVA_QML_TIMES=$SCRATCH/times run runner b a
  [ "$status" -eq 0 ]
  [ "$(cut -d' ' -f2 "$SCRATCH/times")" = $'tests/qml/b-test.qml\ntests/qml/a-test.qml' ]
  [ "$(grep -cxE '[0-9]+\.[0-9] tests/qml/[ab]-test\.qml' "$SCRATCH/times")" -eq 2 ]
  rm "$SCRATCH/times"
  run runner a
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/times" ]
}

# A test on sway's screen may name a scale (// scale: 1.6, the P1's panel's),
# which sway's screen has for that test alone, and which the test is told
# (NOVA_TEST_SCALE): pill-size-p1-test.qml measures the pills there. Here a
# stand-in sway makes its two sockets, noting the runtime folder it was
# started in (sway.starts), and a stand-in swaymsg says what it was asked,
# refusing a scale of 9.
fake_sway() {
  cat >"$SCRATCH/bin/sway" <<'EOS'
#!/bin/bash
echo "$XDG_RUNTIME_DIR" >>"${0%/bin/sway}/sway.starts"
exec python3 -c 'import os, socket, time
here = os.environ["XDG_RUNTIME_DIR"]
held = [socket.socket(socket.AF_UNIX) for _ in range(2)]
held[0].bind(here + "/wayland-1")
held[1].bind(here + "/sway-ipc.1.sock")
time.sleep(600)'
EOS
  cat >"$SCRATCH/bin/swaymsg" <<EOS
#!/bin/bash
echo "\${*:3}" >>"$SCRATCH/swaymsg.log"
[[ \$* != *" scale 9" ]]
EOS
  chmod +x "$SCRATCH/bin/sway" "$SCRATCH/bin/swaymsg"
}

@test "a test with a scale runs on sway's screen at it, told so, and the next at 1" {
  fake_sway
  printf '// platform: wayland\n// scale: 1.6\n// env: NOVA_TEST_SCALE=1.6\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/a-test.qml"
  printf '// platform: wayland\n// env: NOVA_TEST_SCALE=1\n// says: ok   two\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  run runner a b
  [ "$status" -eq 0 ]
  [ "$output" = "ok   a-test (1 checks)
ok   b-test (1 checks)" ]
  [ "$(<"$SCRATCH/swaymsg.log")" = "output HEADLESS-1 scale 1.6
output HEADLESS-1 scale 1" ]
}

@test "a scale sway does not take, one that is no number, or one off sway's screen fails the test, saying so" {
  fake_sway
  printf '// platform: wayland\n// scale: 9\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/refused-test.qml"
  printf '// platform: wayland\n// scale: big\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/word-test.qml"
  printf '// scale: 1.6\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/offscreen-test.qml"
  run runner refused word offscreen
  [ "$status" -eq 1 ]
  [ "$output" = "FAIL refused-test (exit 1)
FAIL sway took no scale of 9
FAIL word-test (bad scale: big, a number, for a test on platform: wayland)
FAIL offscreen-test (bad scale: 1.6, a number, for a test on platform: wayland)" ]
  [ "$(<"$SCRATCH/swaymsg.log")" = "output HEADLESS-1 scale 9
output HEADLESS-1 scale 1" ]
}

# A test on sway that fails, as lock-fingerprint-test did in CI, may leave a
# session lock up, which outlives its client and holds every screen: the
# tests on sway after it failed, none with a fault of its own. Sway is
# started anew after such a test, in a runtime folder of its own, and only
# then: a test that passes leaves it be.
@test "a test on sway's screen that fails has the next on a new sway, in a folder of its own; one that passes does not" {
  fake_sway
  printf '// platform: wayland\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/a-test.qml"
  printf '// platform: wayland\n// says: FAIL two\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  printf '// says: ok   three\n// says: DONE\n' >"$SCRATCH/qml/c-test.qml"
  printf '// platform: wayland\n// says: ok   four\n// says: DONE\n' >"$SCRATCH/qml/d-test.qml"
  printf '// platform: wayland\n// says: ok   five\n// says: DONE\n' >"$SCRATCH/qml/e-test.qml"
  run runner a b c d e
  [ "$status" -eq 1 ]
  [ "$output" = "ok   a-test (1 checks)
FAIL b-test (exit 0)
  FAIL two
ok   c-test (1 checks)
ok   d-test (1 checks)
ok   e-test (1 checks)" ]
  [ "$(wc -l <"$SCRATCH/sway.starts")" -eq 2 ]
  [ "$(sed -n 1p "$SCRATCH/sway.starts")" != "$(sed -n 2p "$SCRATCH/sway.starts")" ]
}
