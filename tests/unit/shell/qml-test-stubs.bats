#!/usr/bin/env bats

# The stubs the QML tests run (tests/qml/stubs) last as long as their tests
# need them, and leave nothing behind.
#
# The stub of gdbus once said what the test wrote for 300 of its 0.1 s
# looks, half a minute, and then ended by itself: the mobile data service
# started it again and looked at the modem for what went unheard, one look
# too many for the checks that count none, once a test ran longer than
# that. Its looks are counted here through a sleep of the test's, a short
# one, so that its life is told in looks and not in seconds of waiting.

load ../test_helper

gdbus=$REPO_ROOT/tests/qml/stubs/gdbus

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin" "$SCRATCH/home"
  printf '#!/bin/sh\necho >>"%s/looks"\nexec /usr/bin/sleep 0.002\n' "$SCRATCH" >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/sleep"
  pid=''
}

teardown() {
  [[ -z $pid ]] || kill "$pid" 2>/dev/null || true
  teardown_scratch
}

looks() { if [[ -f $SCRATCH/looks ]]; then wc -l <"$SCRATCH/looks"; else echo 0; fi; }

# Whether <pid> runs: an orphan that ended is a zombie until it is reaped,
# and in CI's container nothing reaps one.
alive() { [[ -r /proc/$1/status ]] && ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status"; }

# Whether <pid> ends within five seconds.
ends() {
  local i
  for ((i = 0; i < 100; i++)); do
    alive "$1" || return 0
    sleep 0.05
  done
  return 1
}

# `gdbus monitor` started as the service starts it, in English, with the
# test's home and the stubs first on PATH, its output in <file>; $pid is its.
monitor() { # file
  (
    export HOME=$SCRATCH/home LC_ALL=C PATH="$SCRATCH/bin:/usr/bin"
    exec "$gdbus" monitor
  ) >"$1" 2>&1 &
  pid=$!
}

@test "the gdbus stub's monitor runs until it is killed, as the real one does, not for a time of its own" {
  monitor "$SCRATCH/said"
  # 700 of its looks: past the minute tests/qml/run gives a test.
  local i
  for ((i = 0; i < 1200; i++)); do
    if (($(looks) >= 700)) || ! alive "$pid"; then break; fi
    sleep 0.05
  done
  alive "$pid"
  (($(looks) >= 700))
  # What the test writes after it starts is said, the first lines gdbus's own.
  echo "/org/freedesktop/ModemManager1/Modem/0: a signal" >"$SCRATCH/home/gdbus-says"
  for ((i = 0; i < 100; i++)); do
    if grep -q 'a signal' "$SCRATCH/said"; then break; fi
    sleep 0.05
  done
  [ "$(cat "$SCRATCH/said")" = "$(printf '%s\n' 'Monitoring signals from all objects owned by org.freedesktop.ModemManager1' \
    'The name org.freedesktop.ModemManager1 is owned by :1.5' '/org/freedesktop/ModemManager1/Modem/0: a signal')" ]
  [ "$(cat "$SCRATCH/home/gdbus-calls")" = monitor ]
}

@test "the gdbus stub's monitor ends once the test's home goes, or the program that started it ends" {
  monitor /dev/null
  local i
  for ((i = 0; i < 100; i++)); do
    if (($(looks) >= 5)); then break; fi
    sleep 0.05
  done
  alive "$pid"
  rm -r "${SCRATCH:?}/home"
  ends "$pid"
  # Started by a program that ends once it has: the stub reads which
  # program that is as it starts, and one gone by then is none it knows.
  mkdir "$SCRATCH/home"
  rm "$SCRATCH/looks"
  pid=$(HOME=$SCRATCH/home LC_ALL=C PATH="$SCRATCH/bin:/usr/bin" sh -c '"$1" monitor >/dev/null 2>&1 & echo $!
    until [ -s "$2" ]; do /usr/bin/sleep 0.05; done' sh "$gdbus" "$SCRATCH/looks")
  [[ $pid =~ ^[0-9]+$ ]]
  ends "$pid"
}
