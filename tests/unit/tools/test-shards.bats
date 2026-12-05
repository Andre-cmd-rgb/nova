#!/usr/bin/env bats

# tools/test-shards splits the unit tests and the QML tests into the parts
# CI runs side by side (ci.yml's check job, its matrix): every file in
# exactly one part, however many parts, a file added later too, the parts
# about as long as each other by tests/test-times. And `check` finds a file
# that ran in no part or in two, from the lists the parts keep, as CI's
# tests job reads them; `times` makes tests/test-times from what they kept.

load ../test_helper

setup() {
  setup_scratch
}

teardown() {
  teardown_scratch
}

# The unit tests make test splits (UNIT_TESTS), a line each.
unit_tests() {
  make -s --no-print-directory -C "$REPO_ROOT" --eval='print-%: ; @printf "%s\n" $($*)' print-UNIT_TESTS
}

qml_tests() {
  (cd "$REPO_ROOT" && printf '%s\n' tests/qml/*-test.qml)
}

# A copy of the tool in the scratch, with tests/test-times of its own:
# "<seconds> <file>" lines on stdin.
scratch_tool() {
  mkdir -p "$SCRATCH/tools" "$SCRATCH/tests"
  cp "$REPO_ROOT/tools/test-shards" "$SCRATCH/tools/"
  cat >"$SCRATCH/tests/test-times"
}

@test "every unit and QML test file is in exactly one part, in any number of parts" {
  local kind n k all parts bad=()
  for kind in unit qml; do
    all=$("${kind}_tests" | LC_ALL=C sort)
    [ "$(wc -l <<<"$all")" -ge 100 ]
    for n in 1 2 3 4 5 6 7 8; do
      parts=$(for k in $(seq "$n"); do "$REPO_ROOT/tools/test-shards" "$k/$n" $all; done | LC_ALL=C sort)
      [[ $parts == "$all" ]] || bad+=("$kind in $n parts, each file in one: $(diff <(echo "$all") <(echo "$parts") | grep '^[<>]' | tr '\n' ' ')")
    done
  done
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}"; false; }
}

@test "the longest file is dealt first, each to the part with the least time so far, and printed longest first" {
  printf '%s\n' '# a comment' '' '10 a' '9 b' '8 c' '7 d' '6 e' '5 f' | scratch_tool
  run "$SCRATCH/tools/test-shards" 1/2 f e d c b a
  [ "$status" -eq 0 ]
  [ "$output" = $'a\nd\ne' ]
  run "$SCRATCH/tools/test-shards" 2/2 a b c d e f
  [ "$status" -eq 0 ]
  [ "$output" = $'b\nc\nf' ]
  # Files that took as long go by name; parts with as much time, by number.
  printf '%s\n' '4 x' '4 w' | scratch_tool
  run "$SCRATCH/tools/test-shards" 1/2 x w
  [ "$output" = w ]
}

@test "a file not timed yet counts as the mean of those that are, and lands in one part" {
  printf '%s\n' '10 a' '2 b' | scratch_tool
  # new counts as 6: a in part 1, new in 2, b in 2.
  run "$SCRATCH/tools/test-shards" 1/2 a b new
  [ "$output" = a ]
  run "$SCRATCH/tools/test-shards" 2/2 a b new
  [ "$output" = $'new\nb' ]
  # With none timed, all count alike, and go by name.
  : | scratch_tool
  run "$SCRATCH/tools/test-shards" 1/2 c a b
  [ "$output" = $'a\nc' ]
}

@test "a file given twice, a part out of 1..n or no files are refused" {
  run "$REPO_ROOT/tools/test-shards" 1/2 a b a
  [ "$status" -eq 2 ]
  [ "$output" = "test-shards: a is given twice: it would run in two parts" ]
  run "$REPO_ROOT/tools/test-shards" 3/2 a
  [ "$status" -eq 2 ]
  [ "$output" = "test-shards: part 3 of 2: a part is one of 1..2" ]
  for bad in 0/2 1/0 1 a/b 1/2/3 -1/2; do
    run "$REPO_ROOT/tools/test-shards" "$bad" a
    [ "$status" -eq 2 ]
  done
  run "$REPO_ROOT/tools/test-shards" 1/2
  [ "$status" -eq 2 ]
}

# A line of another form would count for nothing, and leave its file to
# the mean unseen.
@test "tests/test-times is a time and a file a line" {
  local line bad=()
  [ "$(grep -cvE '^(#|$)' "$REPO_ROOT/tests/test-times")" -ge 100 ]
  while IFS= read -r line; do
    [[ $line =~ ^[0-9]+(\.[0-9]+)?\ [^\ ]+$ ]] || bad+=("not <seconds> <file>: $line")
  done < <(grep -vE '^(#|$)' "$REPO_ROOT/tests/test-times")
  ((${#bad[@]} == 0)) || { printf '%s\n' "${bad[@]}"; false; }
}

# The lists CI's parts keep, made as they make them, in <dir>.
lists() { # dir unit-parts qml-parts
  local k
  mkdir -p "$1"
  for k in $(seq "$2"); do
    (cd "$REPO_ROOT" && tools/test-shards "$k/$2" $(unit_tests)) >"$1/unit-${k}of$2.list"
  done
  for k in $(seq "$3"); do
    (cd "$REPO_ROOT" && tools/test-shards "$k/$3" tests/qml/*-test.qml) >"$1/qml-${k}of$3.list"
  done
}

@test "check passes when every file ran in one part, and fails on one in none, in two, or no test file" {
  local dir=$SCRATCH/out moved
  lists "$dir" 5 3
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 0 ]
  [ "$output" = "test-shards: every unit and QML test file ran in exactly one part" ]
  # A file missing from the split.
  moved=$(head -n 1 "$dir/unit-2of5.list")
  sed -i 1d "$dir/unit-2of5.list"
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [ "$output" = "test-shards: $moved ran in none of the parts of unit" ]
  # The same file in two parts.
  echo "$moved" >>"$dir/unit-1of5.list"
  echo "$moved" >>"$dir/unit-4of5.list"
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [ "$output" = "test-shards: $moved ran in 2 parts of unit: unit-1of5, unit-4of5" ]
  sed -i '$d' "$dir/unit-4of5.list"
  echo tests/qml/gone-test.qml >>"$dir/qml-3of3.list"
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [ "$output" = "test-shards: tests/qml/gone-test.qml ran in qml-3of3, and is no qml test file" ]
}

@test "check fails on a part that kept no list, parts of two splits, or no list of a kind" {
  local dir=$SCRATCH/out
  lists "$dir" 5 3
  rm "$dir/qml-2of3.list"
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [[ $output == "test-shards: qml's part 2 of 3 kept no list: it never ran"$'\n'* ]]
  [[ $output == *"ran in none of the parts of qml"* ]]
  rm "$dir"/qml-*.list
  lists "$dir" 0 2
  cp "$dir/qml-2of2.list" "$dir/qml-3of3.list"
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [[ $output == *"test-shards: qml's parts are split in 2 and in 3"* ]]
  rm "$dir"/qml-*.list
  run "$REPO_ROOT/tools/test-shards" check "$dir"
  [ "$status" -eq 1 ]
  [ "$output" = "test-shards: no list of qml's parts in $dir: none of them ran" ]
  # No part kept anything: CI's download made no folder.
  run "$REPO_ROOT/tools/test-shards" check "$SCRATCH/none"
  [ "$status" -eq 1 ]
  [ "$output" = "test-shards: no list of unit's parts in $SCRATCH/none: none of them ran
test-shards: no list of qml's parts in $SCRATCH/none: none of them ran" ]
}

@test "times reads GNU parallel's job log of bats and the times of the scripts and the QML runner, the longer of two" {
  local dir=$SCRATCH/out
  mkdir -p "$dir/tests-1" "$dir/tests-2"
  printf 'Seq\tHost\tStarttime\tJobRuntime\tSend\tReceive\tExitval\tSignal\tCommand\n' >"$dir/tests-1/unit-1of2.joblog"
  printf '1\t:\t1733400000.000\t12.345\t0\t10\t0\t0\tbats-exec-file -x 1 /__w/nova/nova/tests/unit/cli/doctor.bats /tmp/list\n' >>"$dir/tests-1/unit-1of2.joblog"
  printf '2\t:\t1733400001.000\t3.04\t0\t10\t1\t0\tbats-exec-file -x 2 /__w/nova/nova/tests/unit/a.bats /tmp/list\n' >>"$dir/tests-1/unit-1of2.joblog"
  printf '7.2 src/power/test/roundtrip.sh\n' >"$dir/tests-1/unit-1of2.times"
  printf '45.7 tests/qml/mobile-data-poll-test.qml\n2.0 tests/qml/a-test.qml\n' >"$dir/tests-2/qml-1of1.times"
  printf '2.5 tests/qml/a-test.qml\n' >"$dir/tests-2/qml-again.times"
  run "$REPO_ROOT/tools/test-shards" times "$dir/tests-1" "$dir/tests-2"
  [ "$status" -eq 0 ]
  [ "$(grep -v '^#' <<<"$output")" = "7.2 src/power/test/roundtrip.sh
2.5 tests/qml/a-test.qml
45.7 tests/qml/mobile-data-poll-test.qml
3.0 tests/unit/a.bats
12.3 tests/unit/cli/doctor.bats" ]
  run "$REPO_ROOT/tools/test-shards" times "$SCRATCH/none"
  [ "$status" -eq 2 ]
}

# bats takes a setup_suite.bash from the folder it is given, or from the
# folder of the first file it is given: a part, given files, would run one
# in tests/unit itself or not at all, where the whole suite ran it.
@test "no setup_suite.bash under tests: a part, given files, would not run it" {
  run find "$REPO_ROOT/tests" -name 'setup_suite.*'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
