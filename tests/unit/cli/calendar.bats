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

@test "open: on today's week, or the view and the day asked for" {
  "$REPO_ROOT/src/cli/bin/nova-calendar"
  [ "$(summoned)" = 'shell summon nova.calendar {"page":"","date":""}' ]
  "$REPO_ROOT/src/cli/bin/nova-calendar" month 2026-10-29
  [ "$(summoned)" = 'shell summon nova.calendar {"page":"month","date":"2026-10-29"}' ]
}

@test "open: a day in words, as date reads it" {
  "$REPO_ROOT/src/cli/bin/nova-calendar" next friday
  [ "$(summoned)" = "shell summon nova.calendar {\"page\":\"\",\"date\":\"$(date -d 'next friday' +%F)\"}" ]
}

@test "open: what is not a day is refused, and nothing opens" {
  run "$REPO_ROOT/src/cli/bin/nova-calendar" frobnicate
  [ "$status" -eq 2 ]
  [[ $output == *"not a day"* ]]
  [ ! -e "$SCRATCH/summoned" ]
}

@test "card: the bar clock's month card, or the Calendar where the bar has no clock" {
  export HOME=$SCRATCH/home NOVA_PATH=$SCRATCH/share
  mkdir -p "$HOME/.config/nova" "$NOVA_PATH/default"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  ln -s "$REPO_ROOT/src/cli/bin/nova-shell-config" "$SCRATCH/bin/nova-shell-config"
  "$REPO_ROOT/src/cli/bin/nova-calendar" card
  [ "$(summoned)" = 'shell toggle nova.clock' ]
  # Taken off the bar, it has no card to open: the Calendar opens instead,
  # as `nova calendar` opens it, brought over where it is open elsewhere.
  jq '.bar.layout |= map_values(map(if (type == "object" and .id == "nova.clock") then .off = true else . end))' \
    "$NOVA_PATH/default/shell.json" >"$HOME/.config/nova/shell.json"
  "$REPO_ROOT/src/cli/bin/nova-calendar" card
  [ "$(summoned)" = 'shell summon nova.calendar {"page":"","date":""}' ]
  # A bare id on the bar is a clock there.
  jq '.bar.layout.center += ["nova.clock"]' "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  "$REPO_ROOT/src/cli/bin/nova-calendar" card
  [ "$(summoned)" = 'shell toggle nova.clock' ]
  run "$REPO_ROOT/src/cli/bin/nova-calendar" card today
  [ "$status" -eq 2 ]
}

@test "open: no shell to open it in says so" {
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/nova-shell"
  run "$REPO_ROOT/src/cli/bin/nova-calendar"
  [ "$status" -eq 1 ]
  [[ $output == *"run nova restart shell"* ]]
}

@test "open: next week and next month are days, after the view or without one" {
  "$REPO_ROOT/src/cli/bin/nova-calendar" next week
  [ "$(summoned)" = "shell summon nova.calendar {\"page\":\"\",\"date\":\"$(date -d 'next week' +%F)\"}" ]
  "$REPO_ROOT/src/cli/bin/nova-calendar" month next month
  [ "$(summoned)" = "shell summon nova.calendar {\"page\":\"month\",\"date\":\"$(date -d 'next month' +%F)\"}" ]
}

@test "the menu has it among the apps, with its picture" {
  local entry=$REPO_ROOT/src/shell/plugins/calendar/nova-calendar.desktop
  grep -qx 'Exec=nova calendar' "$entry"
  grep -q '^Keywords=.*appointment;' "$entry"
  make -n -C "$REPO_ROOT" install DESTDIR=/nowhere >"$SCRATCH/install" 2>/dev/null
  grep -q 'share/applications/nova-calendar.desktop' "$SCRATCH/install"
  grep -q "apps/$(sed -n 's/^Icon=//p' "$entry").svg" "$SCRATCH/install"
}
