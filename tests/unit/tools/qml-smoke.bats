#!/usr/bin/env bats

# tools/qml-smoke reads what each window said from qs's own output, once qs
# has ended. Run here with a stand-in qs (fixtures/qml-smoke/qs) first on
# PATH, whose log file lacks its last line as it ends: qs writes that file
# on a thread of its own, and a warning a window said last was lost, the
# window passing with it. And each window has a home and a runtime folder
# of its own, as each QML test has (tests/qml/run).

load ../test_helper

setup() {
  setup_scratch
  root=$SCRATCH/root
  mkdir -p "$SCRATCH/bin" "$root/usr/share/nova/shell" "$root/usr/share/nova/default"
  cp "$BATS_TEST_DIRNAME/fixtures/qml-smoke/qs" "$SCRATCH/bin/qs"
  echo '{"bar": {"layout": {"right": []}}}' >"$root/usr/share/nova/default/shell.json"
}

teardown() { teardown_scratch; }

smoke() {
  PATH="$SCRATCH/bin:$PATH" TMPDIR="$SCRATCH" "$REPO_ROOT/tools/qml-smoke" --root "$root" "$@"
}

@test "a warning a window says last fails it, though qs's log file has not caught up as it ends" {
  echo calendar >"$SCRATCH/bin/warns"
  run smoke
  [ "$status" -eq 1 ]
  [ "$(grep -c '^FAIL ' <<<"$output")" -eq 1 ]
  [[ $output == *"FAIL calendar (exit 0, 3 of 3 pages)
    WARN scene: calendar.qml: a warning, said last"* ]]
  [[ $output == *"ok   settings ("* && $output == *"ok   store (3 pages)"* ]]
}

@test "windows that say nothing wrong pass, the offscreen platform's own lines aside" {
  run smoke
  [ "$status" -eq 0 ]
  [ "$(grep -c '^ok ' <<<"$output")" -eq "$(grep -c '^  "[a-z/A-Z]*:' "$REPO_ROOT/tools/qml-smoke")" ]
  [[ $output != *FAIL* ]]
}

# What a window writes to its home or its runtime folder (a page's state, a
# service's, Quickshell's own) the next window would start with, where one
# home and one runtime folder served them all: each window has its own, a
# copy of the home the scratch made, with nothing of another window's in it.
@test "each window has a home and a runtime folder of its own, its home the scratch's, with nothing another window left" {
  : >"$SCRATCH/bin/leaves"
  run smoke
  [ "$status" -eq 0 ]
  [ "$(grep -c '^ok ' <<<"$output")" -eq "$(grep -c '^  "[a-z/A-Z]*:' "$REPO_ROOT/tools/qml-smoke")" ]
  [[ $output != *FAIL* ]]
}
