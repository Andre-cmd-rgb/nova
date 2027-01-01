#!/usr/bin/env bats

# nova-clock-time, the time of day the commands show, on the hours of the
# bar's clock. clock_hours in nova-shell-config and Commons/ClockFormat.js
# answer the cases of tests/qml/lib/clock-hours.json alike.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/share
  mkdir -p "$HOME/.config/nova" "$NOVA_PATH/default" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  ln -s "$REPO_ROOT/src/cli/bin/nova-shell-config" "$SCRATCH/bin/nova-shell-config"
  ln -s "$REPO_ROOT/src/cli/bin/nova-clock-time" "$SCRATCH/bin/nova-clock-time"
  PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# shell.json with <layout> as its bar's ("null": no bar of its own).
layout() { # json
  jq -n --argjson layout "$1" '{version: 1} + if $layout == null then {} else {bar: {layout: $layout}} end' \
    >"$HOME/.config/nova/shell.json"
}

@test "the hours, as ClockFormat.js has them, for each case the shell's test reads too" {
  local cases=$REPO_ROOT/tests/qml/lib/clock-hours.json n i want got wrong=()
  n=$(jq length "$cases")
  [ "$n" -ge 15 ]
  for ((i = 0; i < n; i++)); do
    layout "$(jq -c ".[$i].layout" "$cases")"
    want=$(jq -r ".[$i] | if .twentyFour then 24 else 12 end" "$cases")
    got=$(nova-clock-time --hours)
    [ "$got" = "$want" ] || wrong+=("$(jq -r ".[$i].case" "$cases"): $got, not $want")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

@test "a time of day on those hours: 14:05, or 2:05 PM whatever the locale's mark" {
  local at
  at=$(TZ=UTC date -d '2026-01-02 14:05' +%s)
  layout '{"center": [{"id": "nova.clock", "format": "dddd HH:mm"}]}'
  [ "$(TZ=UTC nova-clock-time "$at")" = 14:05 ]
  layout '{"center": [{"id": "nova.clock", "format": "h:mm AP", "off": true}]}'
  [ "$(TZ=UTC LC_ALL=C.UTF-8 nova-clock-time "$at")" = "2:05 PM" ]
  # Now, by default.
  [[ $(nova-clock-time) =~ ^([1-9]|1[0-2]):[0-5][0-9]\ [AP]M$ ]]
  run nova-clock-time 2:05
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-clock-time"* ]]
}

@test "Super+Ctrl+Alt+T's notification takes its hours from it" {
  layout '{"center": [{"id": "nova.clock", "format": "h:mm AP"}]}'
  printf '#!/bin/bash\nprintf "%%s\\n" "${@: -1}" >"%s/sent"\n' "$SCRATCH" >"$SCRATCH/bin/nova-notification-send"
  chmod +x "$SCRATCH/bin/nova-notification-send"
  "$REPO_ROOT/src/cli/bin/nova-notification-time"
  [[ $(cat "$SCRATCH/sent") =~ ^[A-Za-z]+\ ([1-9]|1[0-2]):[0-5][0-9]\ [AP]M\ \ ·\ \ [1-9][0-9]?\ [A-Z][a-z]+\ 20[0-9][0-9]\ \ ·\ \ Week\ [1-9] ]]
  # The month first where the region has it so.
  printf '#!/bin/bash\necho %%m/%%d/%%Y\n' >"$SCRATCH/bin/locale"
  chmod +x "$SCRATCH/bin/locale"
  LC_ALL= LC_TIME=en_US.UTF-8 "$REPO_ROOT/src/cli/bin/nova-notification-time" 2>/dev/null
  [[ $(cat "$SCRATCH/sent") =~ ·\ \ [A-Z][a-z]+\ [1-9][0-9]?,\ 20[0-9][0-9]\ \ · ]]
}
