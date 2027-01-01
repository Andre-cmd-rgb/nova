#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\necho "$*" >"%s/summoned"\n' "$SCRATCH" >"$SCRATCH/bin/nova-shell"
  chmod +x "$SCRATCH/bin/nova-shell"
  PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

summoned() { cat "$SCRATCH/summoned"; }

@test "open: empty, or with the expression asked for, its words as one" {
  "$REPO_ROOT/src/cli/bin/nova-calculator"
  [ "$(summoned)" = 'shell summon nova.calculator {"expression":""}' ]
  "$REPO_ROOT/src/cli/bin/nova-calculator" 5 km in miles
  [ "$(summoned)" = 'shell summon nova.calculator {"expression":"5 km in miles"}' ]
}

@test "open: quotes and backslashes reach the window as typed" {
  "$REPO_ROOT/src/cli/bin/nova-calculator" '2*(3+4) "x" \ y'
  [ "$(summoned)" = 'shell summon nova.calculator {"expression":"2*(3+4) \"x\" \\ y"}' ]
}

@test "open: a leading minus is the expression, not an option" {
  "$REPO_ROOT/src/cli/bin/nova-calculator" -5 - 2
  [ "$(summoned)" = 'shell summon nova.calculator {"expression":"-5 - 2"}' ]
}

@test "help: --help says how it is used, and opens nothing" {
  run "$REPO_ROOT/src/cli/bin/nova-calculator" --help
  [ "$status" -eq 0 ]
  [[ $output == "Usage: nova calculator [expression]" ]]
  [ ! -e "$SCRATCH/summoned" ]
}

@test "open: no shell to open it in says so" {
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/nova-shell"
  run "$REPO_ROOT/src/cli/bin/nova-calculator"
  [ "$status" -eq 1 ]
  [[ $output == *"run nova restart shell"* ]]
}

# qalc fetching the rates: notes that it ran and for how long it may, and
# writes them as qalc does, with the day the bank gave them.
rates_stub() {
  cat >"$SCRATCH/bin/qalc" <<'EOF'
#!/bin/bash
echo "$*" >>"$SCRATCH/fetched"
[[ ! -e $SCRATCH/offline ]] || exit 1
printf "<Cube>\n<Cube time='2026-12-31'>\n<Cube currency='USD' rate='1.17'/>\n" >"$QALCULATE_USER_DIR/eurofxref-daily.xml"
EOF
  chmod +x "$SCRATCH/bin/qalc"
  export SCRATCH XDG_STATE_HOME="$SCRATCH/state"
}

@test "rates: fetched once in half a day, and their day said" {
  rates_stub
  run "$REPO_ROOT/src/cli/bin/nova-calculator" --rates
  [ "$status" -eq 0 ]
  [ "$output" = 2026-12-31 ]
  # The file's own date is the bank's: it says nothing of when it came.
  touch -d '3 days ago' "$SCRATCH/state/nova/exchange-rates/eurofxref-daily.xml"
  run "$REPO_ROOT/src/cli/bin/nova-calculator" --rates
  [ "$output" = 2026-12-31 ]
  [ "$(wc -l <"$SCRATCH/fetched")" -eq 1 ]
  [ ! -e "$SCRATCH/summoned" ]
}

@test "rates: offline, the day of those qalc brought, and no error" {
  rates_stub
  touch "$SCRATCH/offline"
  run "$REPO_ROOT/src/cli/bin/nova-calculator" --rates
  [ "$status" -eq 0 ]
  [[ $output =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}$ ]]
}
