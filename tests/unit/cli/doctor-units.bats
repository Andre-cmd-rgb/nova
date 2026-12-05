#!/usr/bin/env bats

# What starts nova-doctor-services, as systemd reads the units `make install`
# lays out (the script itself is in doctor-services.bats): every unit of
# Nova's that can fail, in both managers, and the end of each of
# limine-snapper-sync's runs, never in a way that undoes a job under way.
# Then the doctor's own user units in a user manager of the test's own,
# where nothing of a real session answers.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

setup() {
  setup_scratch
  MANAGER=''
}

teardown() {
  if [[ -n $MANAGER ]]; then
    sc stop graphical-session.target >/dev/null 2>&1 || true
    kill -KILL "$MANAGER" 2>/dev/null || true
    wait "$MANAGER" 2>/dev/null || true
    # The manager's stand-ins for what a unit may not reach, made unwritable.
    chmod -R u+rwX "$XDG_RUNTIME_DIR" 2>/dev/null || true
  fi
  teardown_scratch
}

needs_systemd() {
  [[ ! -x /usr/lib/systemd/systemd ]] || return 0
  [[ -z ${NOVA_STRICT_TESTS:-} ]] || return 1
  skip "needs systemd"
}

# Writes to <file> "<unit> <setting> <value>" for each unit's OnFailure= and
# OnSuccess= and their job modes, as `systemd --test` loads the <manager>'s
# units of the tree, and those in $SCRATCH/standins, for a start of all of
# <unit>... It starts nothing, and no generator runs. Each unit is a block,
# "→ Unit <name>:", its settings indented by two tabs.
starts_on_failure() { # file manager unit...
  local file=$1 manager=$2 standins=$SCRATCH/standins target
  shift 2
  mkdir -p "$standins" "$SCRATCH/none"
  for target in basic default shutdown sysinit sockets timers paths multi-user graphical-session graphical-session-pre; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$standins/$target.target"
  done
  printf '[Unit]\nDescription=all of them\nWants=%s\n' "$*" >"$standins/the-test.target"
  if ! env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    SYSTEMD_UNIT_PATH="$ROOT/usr/lib/systemd/$manager:$standins" \
    SYSTEMD_GENERATOR_PATH="$SCRATCH/none" SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$SCRATCH/none" \
    timeout 30 /usr/lib/systemd/systemd --test --"$manager" --unit=the-test.target --no-pager \
    >"$SCRATCH/loaded" 2>"$SCRATCH/systemd.log" || ! grep -q $'^\t→ Unit the-test.target:' "$SCRATCH/loaded"; then
    # CI asks for the check (NOVA_STRICT_TESTS): there a skip would pass it
    # unseen.
    if [[ -n ${NOVA_STRICT_TESTS:-} ]]; then
      cat "$SCRATCH/systemd.log"
      return 1
    fi
    skip "systemd cannot make a test run here, or prints it differently"
  fi
  # A unit systemd could not take is printed short, without the settings
  # looked for (a socket's path in a runtime folder too deep is one).
  awk '
    $1 == "→" && $2 == "Unit" { unit = $3; sub(/:$/, "", unit); next }
    /^\t\tUnit Load State: / && $4 != "loaded" { print unit, "Load", $4 }
    /^\t\tOn(Failure|Success)(JobMode)?: / { setting = $1; sub(/:$/, "", setting); print unit, setting, $2 }' \
    "$SCRATCH/loaded" >"$file"
  if grep -E "^($(printf '%s|' "$@" | sed 's/[.]/[.]/g; s/|$//')) Load " "$file"; then
    grep -i 'bad\|invalid\|fail' "$SCRATCH/systemd.log" || true
    return 1
  fi
}

# The unit files of Nova's of each kind that can fail, in the tree's folder
# of <manager>'s units. A target never fails.
units_that_fail() { # manager
  find "$ROOT/usr/lib/systemd/$1" -maxdepth 1 -type f -name 'nova-*' \
    \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) -printf '%f\n' | sort
}

# Sockets, timers and paths too: nova-dictationd.socket, the apps' daily
# update, the GPU's retry, Chrome's theme. The doctor's own units have a
# drop-in of the same name in place of the prefix's, or a failure of its own
# would start it again.
@test "every unit of Nova's that can fail starts the doctor, in both managers, and the doctor's own do not" {
  needs_systemd
  local manager unit wrong=()
  local -a nova
  for manager in system user; do
    mapfile -t nova < <(units_that_fail "$manager")
    ((${#nova[@]} >= 5))
    starts_on_failure "$SCRATCH/found" "$manager" "${nova[@]}"
    for unit in "${nova[@]}"; do
      case $unit in
        nova-doctor-services.*)
          if grep -q "^$unit OnFailure " "$SCRATCH/found"; then wrong+=("$manager: $unit starts something when it fails"); fi ;;
        *)
          grep -qx "$unit OnFailure nova-doctor-services.service" "$SCRATCH/found" || wrong+=("$manager: $unit starts no doctor when it fails") ;;
      esac
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # Each kind there is.
  units_that_fail user | grep -q '\.socket$'
  units_that_fail system | grep -q '\.timer$'
  units_that_fail system | grep -q '\.path$'
}

# The stop of graphical-session.target at logout is a job under way. A unit
# that failed as it was stopped started the doctor in the default mode
# (replace), and that start, Requisite= on the target, cancelled the stop:
# the session stayed up, and uwsm refused the next login.
@test "no start on a failure, or at limine-snapper-sync's end, undoes a job under way" {
  needs_systemd
  local manager unit setting value wrong=()
  local -a nova
  # limine-snapper-sync's unit and a run its plugin starts, as stand-ins
  # beside the tree's drop-in for them.
  mkdir -p "$SCRATCH/standins"
  for unit in limine-snapper-sync.service limine-snapper-add-11-4242.service; do
    printf '[Service]\nType=oneshot\nExecStart=/bin/true\n' >"$SCRATCH/standins/$unit"
  done
  for manager in system user; do
    mapfile -t nova < <(units_that_fail "$manager")
    [[ $manager != system ]] || nova+=(limine-snapper-sync.service limine-snapper-add-11-4242.service)
    starts_on_failure "$SCRATCH/found-$manager" "$manager" "${nova[@]}"
    while read -r unit setting value; do
      [[ $setting == OnFailure || $setting == OnSuccess ]] || continue
      grep -qx "$unit ${setting}JobMode fail" "$SCRATCH/found-$manager" ||
        wrong+=("$manager: $unit: $setting=$value can undo a job under way")
    done <"$SCRATCH/found-$manager"
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  for unit in limine-snapper-sync.service limine-snapper-add-11-4242.service; do
    grep -qx "$unit OnFailure nova-doctor-services.service" "$SCRATCH/found-system"
    grep -qx "$unit OnSuccess nova-doctor-services.service" "$SCRATCH/found-system"
  done
}

# A user manager is started only where nothing of a real session answers:
# no system bus, logind or user manager, as inside bin/seal or CI's
# container. On 12-04 one started beside a real session loaded the installed
# units, and the session guard among them ended that session. (The session's
# bus is test_helper's, one that is not there.)
alone() {
  [[ ! -e /run/dbus/system_bus_socket && ! -e /var/run/dbus/system_bus_socket ]] || return 1
  [[ -z ${DBUS_SYSTEM_BUS_ADDRESS:-} && ${DBUS_SESSION_BUS_ADDRESS:-} == *nonexistent* ]] || return 1
  ! timeout 5 busctl --system --no-pager status >/dev/null 2>&1 || return 1
  ! timeout 5 loginctl --no-pager list-sessions >/dev/null 2>&1 || return 1
  ! XDG_RUNTIME_DIR=/run/user/$(id -u) timeout 5 systemctl --user --no-pager is-system-running >/dev/null 2>&1 || return 1
}

# systemctl, to the test's own user manager.
sc() { env -i XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin timeout 20 systemctl --user --no-pager "$@"; }

# Starts a user manager of the test's own, with the session's target up, on
# the doctor's user units and the drop-ins as the tree has them and nothing
# else (SYSTEMD_UNIT_PATH with no trailing colon, no generator): the
# doctor's script under a stand-in that counts its runs, the notifications
# and the journal stubbed, and the file it watches a scratch one.
manager() {
  alone || skip "a system bus, logind or a user manager answers here: this runs in bin/seal and in CI"
  needs_systemd
  local tree=$ROOT/usr/lib/systemd/user units=$SCRATCH/units dir target
  mkdir -p "$units/graphical-session.target.wants" "$SCRATCH/bin" "$SCRATCH/home" "$SCRATCH/state" "$SCRATCH/none"
  for dir in nova-.service.d nova-.socket.d nova-.timer.d nova-.path.d nova-doctor-services.service.d nova-doctor-services.path.d; do
    [[ ! -d $tree/$dir ]] || cp -r "$tree/$dir" "$units/"
  done
  sed -e "s|^Environment=PATH=.*|Environment=PATH=$SCRATCH/bin:/usr/bin HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/state NOVA_BOOT_ID=$SCRATCH/boot_id NOVA_DOCTOR_LOOK=$SCRATCH/look|" \
    -e "s|^ExecStart=.*|ExecStart=$SCRATCH/bin/doctor|" "$tree/nova-doctor-services.service" >"$units/nova-doctor-services.service"
  sed "s|^PathChanged=.*|PathChanged=$SCRATCH/look|" "$tree/nova-doctor-services.path" >"$units/nova-doctor-services.path"
  grep -qx "ExecStart=$SCRATCH/bin/doctor" "$units/nova-doctor-services.service"
  grep -qx "PathChanged=$SCRATCH/look" "$units/nova-doctor-services.path"
  ln -s ../nova-doctor-services.service ../nova-doctor-services.path "$units/graphical-session.target.wants/"
  for target in basic default shutdown exit graphical-session; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$units/$target.target"
  done
  printf '[Unit]\nDescription=the session\nWants=graphical-session.target\n' >"$units/the-session.target"
  echo 1111 >"$SCRATCH/boot_id"
  : >"$SCRATCH/look"
  : >"$SCRATCH/runs"
  printf '#!/bin/bash\necho run >>%q\nexec %q "$@"\n' "$SCRATCH/runs" "$REPO_ROOT/src/cli/bin/nova-doctor-services" >"$SCRATCH/bin/doctor"
  printf '#!/bin/bash\necho "$*" >>%q\n' "$SCRATCH/said" >"$SCRATCH/bin/nova-notification-send"
  printf '#!/bin/bash\nexit 0\n' >"$SCRATCH/bin/journalctl"
  chmod +x "$SCRATCH"/bin/*
  env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin SYSTEMD_UNIT_PATH="$units" \
    SYSTEMD_GENERATOR_PATH="$SCRATCH/none" SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$SCRATCH/none" \
    SYSTEMD_LOG_TARGET=console SYSTEMD_LOG_LEVEL=info \
    /usr/lib/systemd/systemd --user --unit=the-session.target >"$SCRATCH/manager.log" 2>&1 3>&- &
  MANAGER=$!
  for _ in $(seq 100); do
    sc is-active --quiet graphical-session.target 2>/dev/null && break
    sleep 0.1
  done
  sc is-active --quiet graphical-session.target || skip "no user manager comes up here: $(tail -n 2 "$SCRATCH/manager.log")"
  idle
}

# Waits for the doctor's run under way, if there is one, to end.
idle() {
  for _ in $(seq 300); do
    [[ $(sc show -p ActiveState --value nova-doctor-services.service) != activating ]] && return
    sleep 0.1
  done
  echo "the doctor never ended its run"
  return 1
}

runs() { wc -l <"$SCRATCH/runs"; }

@test "a unit of Nova's that fails as the session's target stops at logout does not keep the session up" {
  manager
  # Exits 1 when it is told to stop, once it has said it would.
  cat >"$SCRATCH/units/nova-test-stops-badly.service" <<UNIT
[Unit]
PartOf=graphical-session.target
After=graphical-session.target
[Service]
ExecStart=/bin/bash -c 'trap "exit 1" TERM; touch $SCRATCH/trapped; sleep 60 & wait'
UNIT
  sc daemon-reload
  sc start nova-test-stops-badly.service
  for _ in $(seq 50); do
    [[ ! -e $SCRATCH/trapped ]] || break
    sleep 0.1
  done
  run sc stop graphical-session.target
  for _ in $(seq 50); do
    [[ $(sc is-active graphical-session.target) != inactive ]] || break
    sleep 0.1
  done
  [ "$(sc is-active graphical-session.target)" = inactive ]
  [ "$(sc show -p Result --value nova-test-stops-badly.service)" = exit-code ]
}
