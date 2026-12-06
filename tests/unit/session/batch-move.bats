#!/usr/bin/env bats

# nova-sessiond's batch-jobs duty moves a build out of a terminal's scope,
# behind the apps (docs/performance.md): proved with a real user manager of
# the test's own, which starts only where nothing of a real session answers
# (alone, test_helper.bash), as inside bin/seal, where nova-verify runs the
# tests. The duty's code is batch.rs's, run as its test
# a_real_user_manager_moves_a_job_and_what_it_starts_later, given the
# manager's bus and the job.

load ../test_helper

setup() {
  setup_scratch
}

teardown() {
  local pid name
  for name in shell make doomed child cc1; do
    [[ ! -s ${JOB:-/nonexistent}/$name ]] || JOB_PIDS+=" $(<"$JOB/$name")"
  done
  for pid in ${TERMINAL:-} ${JOB_PIDS:-} ${MANAGER:-}; do
    kill -KILL "$pid" 2>/dev/null || true
  done
  [[ -z ${MANAGER:-} ]] || wait "$MANAGER" 2>/dev/null || true
  # The manager's stand-ins for what a unit may not reach, made unwritable.
  chmod -R u+rwX "$XDG_RUNTIME_DIR" 2>/dev/null || true
  teardown_scratch
}

# systemctl and systemd-run, to the test's own user manager.
sc() { env -i XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin timeout 20 "$@"; }

# Builds nova-sessiond's test before anything of the job starts, so that
# the job waits for nothing (a cold build on a busy computer takes minutes).
build() {
  command -v cargo >/dev/null || needs "cargo, to build nova-sessiond's test"
  cargo test --quiet --no-run --manifest-path "$REPO_ROOT/Cargo.toml" -p nova-sessiond --bin nova-sessiond
}

# Starts a user manager of the test's own with its own session bus (the
# installed dbus.socket and the broker's or the daemon's service, as a
# session has them), on stand-in targets and nothing else of the
# computer's. MANAGER_UP is 1 once it answers on that bus.
manager() {
  alone || needs "no system bus, logind or user manager answering, as in bin/seal"
  [[ -x /usr/lib/systemd/systemd ]] || needs systemd
  # A manager reports the ManagedOOM settings of its units to the computer's
  # systemd-oomd over /run/systemd/oom, which the seal leaves in view: the
  # test's scope would be in a live service's books. An empty directory over
  # it, in the manager's own mount namespace, leaves the settings on the
  # units (what the test reads) and nowhere to send them. Where there is no
  # /run/systemd/oom (CI's container) there is nothing to hide.
  local hide=()
  if [[ -e /run/systemd/oom ]]; then
    hide=(bwrap --dev-bind / / --tmpfs /run/systemd/oom --die-with-parent)
    command -v bwrap >/dev/null || needs "bwrap, to hide systemd-oomd's socket from the manager"
    "${hide[@]}" true 2>/dev/null || needs "user namespaces for bwrap, to hide systemd-oomd's socket from the manager"
  fi
  local units=$SCRATCH/units target service
  mkdir -p "$units/default.target.wants" "$SCRATCH/home" "$SCRATCH/none"
  for target in basic default shutdown exit; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$units/$target.target"
  done
  # The slices as Nova ships them, and uwsm's lifeline of the session, which
  # runs in background.slice; loaded, never started.
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-systemd >/dev/null
  cp -r "$SCRATCH"/root/usr/lib/systemd/user/*.slice.d "$units/"
  [[ ! -e /usr/lib/systemd/user/wayland-session-bindpid@.service ]] ||
    cp /usr/lib/systemd/user/wayland-session-bindpid@.service "$units/"
  for service in dbus-broker.service dbus-daemon.service; do
    if [[ -e /usr/lib/systemd/user/$service ]]; then
      cp "/usr/lib/systemd/user/dbus.socket" "/usr/lib/systemd/user/$service" "$units/"
      ln -s "$service" "$units/dbus.service"
      ln -s ../dbus.socket "$units/default.target.wants/"
      break
    fi
  done
  BUS=unix:path=$XDG_RUNTIME_DIR/bus
  env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" DBUS_SESSION_BUS_ADDRESS="$BUS" \
    PATH=/usr/bin SYSTEMD_UNIT_PATH="$units" \
    SYSTEMD_GENERATOR_PATH="$SCRATCH/none" SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$SCRATCH/none" \
    SYSTEMD_LOG_TARGET=console SYSTEMD_LOG_LEVEL=info \
    "${hide[@]}" /usr/lib/systemd/systemd --user --unit=default.target >"$SCRATCH/manager.log" 2>&1 3>&- &
  MANAGER=$!
  # Where a user manager cannot run (CI's container: "the system has not
  # been booted with systemd"), MANAGER_UP stays empty, and the test skips
  # (tests/unit/allowed-skips.txt).
  MANAGER_UP=''
  for _ in $(seq 100); do
    if env -i DBUS_SESSION_BUS_ADDRESS="$BUS" PATH=/usr/bin timeout 2 \
      busctl --user status org.freedesktop.systemd1 >/dev/null 2>&1; then
      MANAGER_UP=1
      return
    fi
    sleep 0.1
  done
  tail -n 2 "$SCRATCH/manager.log" >&2
}

# A terminal in the graphical session, as uwsm starts one (a scope in
# app-graphical.slice), whose shell runs `make` and, once told (go2), a
# `cc1` of the same job; make starts a compiler of its own at once (doomed:
# the test ends it as the move is asked for), and a child once told (go).
# Each writes its PID into $JOB. No timeout around it: one would end the
# whole job with its process group; teardown ends it.
terminal() {
  JOB=$SCRATCH/job
  mkdir -p "$JOB/bin"
  local tell='echo $$ >"$JOB/$NAME.new" && mv "$JOB/$NAME.new" "$JOB/$NAME"'
  cat >"$JOB/bin/shell" <<EOF
#!/bin/bash
JOB=$JOB NAME=shell; $tell
"\$JOB/bin/make" &
until [[ -e \$JOB/go2 ]]; do sleep 0.05; done
"\$JOB/bin/cc1" &
wait
EOF
  cat >"$JOB/bin/make" <<EOF
#!/bin/bash
JOB=$JOB NAME=make; $tell
bash -c 'JOB=$JOB NAME=doomed; $tell; while :; do sleep 1; done' &
until [[ -e \$JOB/go ]]; do sleep 0.05; done
bash -c 'JOB=$JOB NAME=child; $tell; while :; do sleep 1; done' &
while :; do sleep 1; done
EOF
  cat >"$JOB/bin/cc1" <<EOF
#!/bin/bash
JOB=$JOB NAME=cc1; $tell
while :; do sleep 1; done
EOF
  chmod +x "$JOB"/bin/*
  env -i XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin systemd-run --user --scope --quiet \
    --slice=app-graphical.slice --unit=app-Hyprland-foot-test.scope -- "$JOB/bin/shell" \
    >"$SCRATCH/terminal.log" 2>&1 3>&- &
  TERMINAL=$!
}

# The manager's <property> of each <unit>: "<unit> <value>" a line.
shown() { # property unit...
  local property=$1 unit
  shift
  for unit; do
    echo "$unit $(sc systemctl --user show -p "$property" --value "$unit")"
  done
}

@test "a build moves out of its terminal's scope behind the apps, and what it starts later follows" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  build
  terminal
  run env NOVA_TEST_USER_BUS="$BUS" NOVA_TEST_JOB="$JOB" \
    cargo test --quiet --manifest-path "$REPO_ROOT/Cargo.toml" -p nova-sessiond --bin nova-sessiond -- \
    --ignored --exact batch::tests::a_real_user_manager_moves_a_job_and_what_it_starts_later
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"1 passed"* ]]
  # The manager made the scope as asked, in the session's background slice,
  # and lets it go once its processes end.
  local units unit
  units=$(sc systemctl --user list-units --plain --no-legend 'nova-batch-*.scope' | awk '{print $1}')
  [ "$(wc -l <<<"$units")" = 1 ]
  unit=$units
  [[ $unit == nova-batch-*.scope ]]
  [ "$(sc systemctl --user show -p Slice --value "$unit")" = background-graphical.slice ]
  [ "$(sc systemctl --user show -p Delegate --value "$unit")" = yes ]
  [ "$(sc systemctl --user show -p CollectMode --value "$unit")" = inactive-or-failed ]
  # systemd-oomd may end the moved build as it may an app, by the scope's
  # own memory pressure and the swap, and nothing else in background.slice:
  # neither the slices nor uwsm's lifeline of the session, whose end is the
  # whole session's.
  local property others=(background.slice background-graphical.slice wayland-session-bindpid@1.service)
  [[ -e $SCRATCH/units/wayland-session-bindpid@.service ]] || others=("${others[@]:0:2}")
  for property in ManagedOOMMemoryPressure ManagedOOMSwap; do
    [ "$(shown "$property" "$unit")" = "$unit kill" ]
    run shown "$property" "${others[@]}"
    echo "$output"
    [ "$output" = "$(printf '%s auto\n' "${others[@]}")" ]
  done
}
