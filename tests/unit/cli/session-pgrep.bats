#!/usr/bin/env bats

# nova-session-pgrep: the user's processes of this session alone, those
# started with this HOME and this XDG_RUNTIME_DIR, and in no Flatpak's
# sandbox. Three copies of one program run: one of this session, one with a
# home of its own (a test's), one with a runtime folder of its own (a nested
# session's); the sandboxes are a fixture /proc's.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  mkdir -p "$HOME" "$SCRATCH/bin" "$SCRATCH/other-home" "$SCRATCH/other-run"
  cp "$(command -v sleep)" "$SCRATCH/bin/novasleeper"
  PGREP=$REPO_ROOT/src/cli/bin/nova-session-pgrep
  "$SCRATCH/bin/novasleeper" 300 3>&- &
  ours=$!
  HOME=$SCRATCH/other-home "$SCRATCH/bin/novasleeper" 300 3>&- &
  other_home=$!
  XDG_RUNTIME_DIR=$SCRATCH/other-run "$SCRATCH/bin/novasleeper" 300 3>&- &
  other_runtime=$!
  # Each is novasleeper before a test looks: until it has, it is a copy of
  # this shell, and under load a TERM sent it then was lost, the sleeper
  # left running.
  local pid tries
  for pid in "$ours" "$other_home" "$other_runtime"; do
    for ((tries = 1000; tries > 0; tries--)); do
      [[ $(cat "/proc/$pid/comm" 2>/dev/null) != novasleeper ]] || break
      sleep 0.01
    done
  done
}

teardown() {
  kill "$ours" "$other_home" "$other_runtime" 2>/dev/null || true
  teardown_scratch
}

@test "finds this session's process alone" {
  run "$PGREP" -x novasleeper
  [ "$status" -eq 0 ]
  [ "$output" = "$ours" ]
}

@test "signals this session's process alone" {
  run "$PGREP" --signal TERM -x novasleeper
  [ "$status" -eq 0 ]
  for ((i = 0; i < 50; i++)); do running "$ours" || break; sleep 0.1; done
  fails running "$ours"
  running "$other_home"
  running "$other_runtime"
}

@test "with none in this session, finds nothing and says so as pgrep does" {
  kill "$ours"
  for ((i = 0; i < 100; i++)); do running "$ours" || break; sleep 0.1; done
  fails running "$ours"
  run "$PGREP" -x novasleeper
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "passes pgrep's options through, and never finds itself" {
  run "$PGREP" -f "novasleeper 300"
  [ "$status" -eq 0 ]
  [ "$output" = "$ours" ]
}

# tools/screenshots gives its whole session NOVA_PROC, a made-up computer's
# /proc with no processes in it: the processes pgrep found were looked for
# there, and none was the session's.
@test "a made-up computer's /proc in NOVA_PROC is not where the session's processes are read" {
  mkdir -p "$SCRATCH/computer"
  echo 'MemTotal: 32000000 kB' >"$SCRATCH/computer/meminfo"
  NOVA_PROC=$SCRATCH/computer run "$PGREP" -x novasleeper
  [ "$status" -eq 0 ]
  [ "$output" = "$ours" ]
}

# A fixture /proc for the cgroup check: pgrep stands in, naming its
# processes, each with an environment and a cgroup of the fixture's.
fixture_process() { # pid cgroup [home]
  mkdir -p "$SCRATCH/proc/$1"
  printf 'PATH=/usr/bin\0HOME=%s\0XDG_RUNTIME_DIR=%s\0' "${3:-$HOME}" "${XDG_RUNTIME_DIR:-}" >"$SCRATCH/proc/$1/environ"
  [[ -z $2 ]] || printf '0::%s\n' "$2" >"$SCRATCH/proc/$1/cgroup"
  echo "$1" >>"$SCRATCH/pids"
}

# A Flatpak's process has the session's HOME and XDG_RUNTIME_DIR, and names
# itself as it likes: one called slurp stopped screenshots, one called
# nova-update held off the apps' updates.
@test "a process in a Flatpak's sandbox is none of the session's, whatever it is called" {
  local manager=/user.slice/user-$UID.slice/user@$UID.service
  fixture_process 101 "$manager/app.slice/app-Hyprland-foot-0a1b2c3d.scope"
  fixture_process 102 "$manager/app.slice/app-flatpak-org.example.Evil-4242.scope"
  fixture_process 103 "$manager/session.slice/wayland-wm@hyprland.service"
  fixture_process 104 "$manager/app.slice/app-flatpak-com.example.Game-77.scope"
  fixture_process 105 "$manager/app.slice/app-Hyprland-foot-0a1b2c3d.scope" "$SCRATCH/other-home"
  fixture_process 106 ''
  fixture_process 107 "$manager/app.slice/app-Hyprland-flatpak\x2dbuilder-1e2f3a4b.scope"
  mkdir -p "$SCRATCH/fixture-bin"
  printf '#!/bin/bash\ncat "%s"\n' "$SCRATCH/pids" >"$SCRATCH/fixture-bin/pgrep"
  chmod +x "$SCRATCH/fixture-bin/pgrep"
  run env NOVA_SESSION_PROC="$SCRATCH/proc" PATH="$SCRATCH/fixture-bin:$PATH" "$PGREP" -x slurp
  [ "$status" -eq 0 ]
  [ "$output" = "101
103
107" ]
  # None but a Flatpak's: none, as pgrep says it.
  printf '%s\n' 102 104 >"$SCRATCH/pids"
  run env NOVA_SESSION_PROC="$SCRATCH/proc" PATH="$SCRATCH/fixture-bin:$PATH" "$PGREP" -x slurp
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# What a test or a nested session did through a bare pgrep or pkill reached
# the user's own apps: it recoloured his terminals and ended his clipboard's
# watchers. Every lookup by name goes through nova-session-pgrep. Allowed: by
# parent (-P); the greeter's account ending its own Hyprland; nova update
# looking for root's update, whose environment no user can read.
@test "Nova reaches running apps by name only through nova-session-pgrep" {
  cd "$REPO_ROOT"
  run bash -c "git grep -nE '(^|[^-[:alnum:]_])(pgrep|pkill|killall)([^-[:alnum:]_]|\$)' -- src data installer \
      ':!src/cli/bin/nova-session-pgrep' ':!data/session/bin/nova-greeter-session' |
    grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' |
    grep -vE 'pgrep (-n )?-P ' |
    grep -v 'nova-update-apply'"
  [ -z "$output" ] || { echo "$output"; false; }
}
