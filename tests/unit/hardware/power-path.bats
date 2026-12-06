#!/usr/bin/env bats

# nova-power.path and nova-power.service, the P1's policy run for a plug
# event (fact 7), in a user manager of the test's own: the units as they are
# installed, with the event's file a scratch one and the policy a stand-in
# that counts its runs. What the units ask of systemd, its start limit and
# when the event is taken, is systemd's to keep, so systemd is what runs
# them here. The rest of their wiring is hw.bats'.

load ../test_helper

setup() {
  setup_scratch
  MANAGER=''
}

teardown() {
  if [[ -n $MANAGER ]]; then
    sc stop nova-power.path nova-power.service >/dev/null 2>&1 || true
    kill -KILL "$MANAGER" 2>/dev/null || true
    wait "$MANAGER" 2>/dev/null || true
  fi
  teardown_scratch
}

# A user manager is started only where nothing of a real session answers,
# as inside bin/seal (doctor-units.bats has the same check, and why).
alone() {
  [[ ! -e /run/dbus/system_bus_socket && ! -e /var/run/dbus/system_bus_socket ]] || return 1
  [[ -z ${DBUS_SYSTEM_BUS_ADDRESS:-} && ${DBUS_SESSION_BUS_ADDRESS:-} == *nonexistent* ]] || return 1
  ! timeout 5 busctl --system --no-pager status >/dev/null 2>&1 || return 1
  ! timeout 5 loginctl --no-pager list-sessions >/dev/null 2>&1 || return 1
  ! XDG_RUNTIME_DIR=/run/user/$(id -u) timeout 5 systemctl --user --no-pager is-system-running >/dev/null 2>&1 || return 1
}

# systemctl, to the test's own user manager.
sc() { env -i XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin timeout 20 systemctl --user --no-pager "$@"; }

# The two units as installed, the event's file and the policy the test's;
# the policy does what $SCRATCH/mode says: "dies" before it takes the event,
# "ok" takes it, as auto does, and ends well.
manager() {
  alone || needs "no system bus, logind or user manager answering, as in bin/seal"
  [[ -x /usr/lib/systemd/systemd ]] || needs systemd
  local installed=$SCRATCH/install/usr/lib/systemd/system units=$SCRATCH/units event=$SCRATCH/event target unit
  mkdir -p "$SCRATCH/target/release" "$units" "$SCRATCH/bin" "$SCRATCH/none"
  printf '#!/bin/sh\n' >"$SCRATCH/target/release/nova-powerd"
  printf '#!/bin/sh\n' >"$SCRATCH/target/release/nova-undervolt"
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/install" CARGO_TARGET_DIR="$SCRATCH/target" install-power >/dev/null
  # The machine's conditions are hw.bats'; the sleep targets are not a user
  # manager's.
  for unit in nova-power.service nova-power.path; do
    sed -e '/^Condition/d' -e '/^After=suspend/d' -e '/^\[Install\]/,$d' \
      -e "s|/run/nova-power.event|$event|g" \
      -e "s|^ExecStart=.*|ExecStart=$SCRATCH/bin/policy|" "$installed/$unit" >"$units/$unit"
  done
  grep -qx "PathExists=$event" "$units/nova-power.path"
  grep -qx "ExecStart=$SCRATCH/bin/policy" "$units/nova-power.service"
  fails grep -q /run/ "$units/nova-power.service" "$units/nova-power.path"
  cat >"$SCRATCH/bin/policy" <<EOF
#!/bin/bash
echo run >>'$SCRATCH/runs'
[[ \$(/usr/bin/cat '$SCRATCH/mode') == dies ]] && exit 1
/usr/bin/rm -f '$event'
EOF
  chmod +x "$SCRATCH/bin/policy"
  for target in basic default shutdown exit sysinit paths; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$units/$target.target"
  done
  printf '[Unit]\nDescription=the test\n' >"$units/the-test.target"
  : >"$SCRATCH/runs"
  env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin SYSTEMD_UNIT_PATH="$units" \
    SYSTEMD_GENERATOR_PATH="$SCRATCH/none" SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$SCRATCH/none" \
    SYSTEMD_LOG_TARGET=console SYSTEMD_LOG_LEVEL=info \
    /usr/lib/systemd/systemd --user --unit=the-test.target >"$SCRATCH/manager.log" 2>&1 3>&- &
  MANAGER=$!
  for _ in $(seq 100); do
    sc is-active --quiet the-test.target 2>/dev/null && break
    sleep 0.1
  done
  # Where a user manager cannot run (CI's container), the test skips, as
  # tests/unit/allowed-skips.txt allows.
  MANAGER_UP=''
  if sc is-active --quiet the-test.target; then
    MANAGER_UP=1
  else
    tail -n 2 "$SCRATCH/manager.log" >&2
  fi
}

runs() { wc -l <"$SCRATCH/runs"; }

# A plug event: the file put down, and the run it brings over, or none
# within two seconds (a start refused).
plug() {
  touch "$SCRATCH/event"
  for _ in $(seq 40); do
    if [[ ! -e $SCRATCH/event ]] &&
      [[ $(sc show -p ActiveState --value nova-power.service) != activating ]]; then
      return 0
    fi
    sleep 0.05
  done
  return 1
}

@test "a run that dies before it takes the event is not started again and again, and the path unit goes on watching" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  echo dies >"$SCRATCH/mode"
  sc start nova-power.path
  touch "$SCRATCH/event"
  # Some 200 starts in two seconds, then the path unit failed for the boot,
  # when the run alone took the event.
  sleep 3
  [ "$(runs)" -eq 1 ]
  [ ! -e "$SCRATCH/event" ]
  [ "$(sc show -p ActiveState --value nova-power.path)" = active ]
  echo ok >"$SCRATCH/mode"
  plug
  [ "$(runs)" -eq 2 ]
}

@test "a charger that renegotiates without end has the policy run thirty times a minute at most, and the next plug brings it all back" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  echo ok >"$SCRATCH/mode"
  sc start nova-power.path
  for _ in $(seq 40); do
    plug || break
  done
  [ "$(runs)" -eq 30 ]
  [ "$(sc show -p Result --value nova-power.service)" = start-limit-hit ]
  # The minute out (as reset-failed clears the count), the udev rule's
  # start, the path unit's with the policy's, runs the policy and has the
  # path unit watching again.
  sc reset-failed nova-power.service
  sc start nova-power.service nova-power.path
  [ "$(runs)" -eq 31 ]
  [ "$(sc show -p ActiveState --value nova-power.path)" = active ]
  plug
  [ "$(runs)" -eq 32 ]
}
