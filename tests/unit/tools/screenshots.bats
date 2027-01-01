#!/usr/bin/env bats

# tools/screenshots: the newest run's pictures go where the pages look for
# them, and nowhere else.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/tree/tools" "$SCRATCH/tree/docs/images" "$SCRATCH/bin"
  cp "$REPO_ROOT/tools/screenshots" "$SCRATCH/tree/tools/"
  echo old | tee "$SCRATCH/tree/docs/images/menu.jpg" >"$SCRATCH/tree/docs/images/other.jpg"
  cat >"$SCRATCH/bin/gh" <<'SH'
#!/bin/bash
case $1 in
api) echo "${NEWEST-42}" ;;
run)
  echo "$3" >>"$SCRATCH/asked"
  while [[ $1 != --dir ]]; do shift; done
  echo new | tee "$2/menu.jpg" >"$2/unused.jpg"
  ;;
esac
SH
  chmod +x "$SCRATCH/bin/gh"
  export SCRATCH PATH="$SCRATCH/bin:$PATH"
}
teardown() { teardown_scratch; }

@test "the newest run's pictures replace the ones the pages show, and add none" {
  run "$SCRATCH/tree/tools/screenshots"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/asked")" = 42 ]
  [ "$(cat "$SCRATCH/tree/docs/images/menu.jpg")" = new ]
  [ "$(cat "$SCRATCH/tree/docs/images/other.jpg")" = old ]
  [ ! -e "$SCRATCH/tree/docs/images/unused.jpg" ]
}

@test "a run can be named, and with none to take from it says how to start one" {
  run "$SCRATCH/tree/tools/screenshots" 7
  [ "$(cat "$SCRATCH/asked")" = 7 ]
  NEWEST='' run "$SCRATCH/tree/tools/screenshots"
  [ "$status" -eq 1 ]
  [[ $output == *"gh workflow run vm.yml"* ]]
}
