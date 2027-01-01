#!/usr/bin/env bats

# tests/qml/run reads what each test says, and gives each a home, a runtime
# folder and an output of its own. It runs the tests beside it, so a copy of it
# runs here among tests of this file's own, with a stand-in qs
# (fixtures/qml-runner/qs) first on PATH.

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

# A stand-in sway that makes its two sockets, and a swaymsg that says what it
# was asked and refuses a scale of 9. A file "unplugged" beside the sockets is a
# screen gone for another.
fake_sway() {
  cat >"$SCRATCH/bin/sway" <<'EOS'
#!/bin/bash
echo started >>"${0%/*}/../sways"
exec python3 -c 'import os, signal, socket, time
signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
here = os.environ["XDG_RUNTIME_DIR"]
held = [socket.socket(socket.AF_UNIX) for _ in range(2)]
held[0].bind(here + "/wayland-1")
held[1].bind(here + "/sway-ipc.1.sock")
time.sleep(600)'
EOS
  cat >"$SCRATCH/bin/swaymsg" <<EOS
#!/bin/bash
if [[ \$* == *get_outputs ]]; then
  if [[ -e \${2%/*}/unplugged ]]; then echo '[{"name": "HEADLESS-2"}]'; else echo '[{"name": "HEADLESS-1"}]'; fi
  exit
fi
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

@test "a test that unplugged sway's screen leaves the next a sway with the first one, and no other test does" {
  fake_sway
  printf '// platform: wayland\n// leaves: ../sway/unplugged\n// says: ok   one\n// says: DONE\n' >"$SCRATCH/qml/a-test.qml"
  printf '// platform: wayland\n// scale: 1.6\n// says: ok   two\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  printf '// platform: wayland\n// says: ok   three\n// says: DONE\n' >"$SCRATCH/qml/c-test.qml"
  run runner a b c
  [ "$status" -eq 0 ]
  [ "$output" = "ok   a-test (1 checks)
ok   b-test (1 checks)
ok   c-test (1 checks)" ]
  [ "$(wc -l <"$SCRATCH/sways")" -eq 2 ]
}

@test "a guarded test runs with the shell's own library, and no other does" {
  mkdir -p "$SCRATCH/root/usr/lib/nova"
  ln -s /usr/lib/libm.so.6 "$SCRATCH/root/usr/lib/nova/libnova_shell_alloc.so"
  printf '// guarded\n// env: LD_PRELOAD=%s\n// says: ok   one\n// says: DONE\n' "$SCRATCH/root/usr/lib/nova/libnova_shell_alloc.so" >"$SCRATCH/qml/a-test.qml"
  printf '// env: LD_PRELOAD=\n// says: ok   two\n// says: DONE\n' >"$SCRATCH/qml/b-test.qml"
  run runner a b
  [ "$status" -eq 0 ]
  [ "$output" = "ok   a-test (1 checks)
ok   b-test (1 checks)" ]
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
