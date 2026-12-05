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

needs_systemd() { [[ -x /usr/lib/systemd/systemd ]] || needs systemd; }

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
    # Under NOVA_STRICT_TESTS (CI) needs fails, after systemd's own words.
    cat "$SCRATCH/systemd.log" >&2
    needs "a systemd whose --test loads the units and prints them as 262 does"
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
# would start it again. A template is loaded as an instance of it, as
# systemd starts one (nova-power-gpu-logout@<pid>.service): a template alone
# is no unit to start, and the prefix's drop-in is each instance's.
@test "every unit of Nova's that can fail starts the doctor, in both managers, and the doctor's own do not" {
  needs_systemd
  local manager unit loaded wrong=()
  local -a nova
  for manager in system user; do
    mapfile -t nova < <(units_that_fail "$manager")
    ((${#nova[@]} >= 5))
    starts_on_failure "$SCRATCH/found" "$manager" "${nova[@]/@./@1.}"
    for unit in "${nova[@]}"; do
      loaded=${unit/@./@1.}
      case $unit in
        nova-doctor-services.*)
          if grep -q "^$loaded OnFailure " "$SCRATCH/found"; then wrong+=("$manager: $unit starts something when it fails"); fi ;;
        *)
          grep -qx "$loaded OnFailure nova-doctor-services.service" "$SCRATCH/found" || wrong+=("$manager: $unit starts no doctor when it fails") ;;
      esac
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # Each kind there is.
  units_that_fail user | grep -q '\.socket$'
  units_that_fail system | grep -q '\.timer$'
  units_that_fail system | grep -q '\.path$'
}

# A unit that systemd starts again two seconds after each failure never
# meets the start limit (five starts in ten seconds), so its loop goes on,
# and each failure starts the doctor: every few seconds, for as long as it
# lasts. So each of Nova's waits longer each time, but at most half the
# five minutes up that make a unit well for the doctor (STEADY): a wait it
# saw begin counts as the run up to the crash after it, and a longer one
# would make a loop look well. nova-sessiond holds the lock before sleep, so
# its waits stay short: 5 s at most.
@test "each unit of Nova's that systemd starts again waits longer each try, at most half the doctor's five minutes" {
  local file restart sec steps max steady n=0 wrong=()
  seconds() { # a time as a unit file has it: seconds, or "<n>s" or "<n>min"
    if [[ -z $1 ]]; then echo 0
    elif [[ $1 =~ ^([0-9]+)(s?)$ ]]; then echo "${BASH_REMATCH[1]}"
    elif [[ $1 =~ ^([0-9]+)min$ ]]; then echo $((BASH_REMATCH[1] * 60))
    else echo -1; fi
  }
  steady=$(sed -n 's/^STEADY=\([0-9]*\)$/\1/p' "$REPO_ROOT/src/cli/bin/nova-doctor-services")
  ((steady >= 60))
  for file in "$ROOT"/usr/lib/systemd/{system,user}/nova-*.service; do
    restart=$(sed -n 's/^Restart=//p' "$file")
    [[ -n $restart && $restart != no ]] || continue
    n=$((n + 1))
    sec=$(seconds "$(sed -n 's/^RestartSec=//p' "$file")")
    steps=$(sed -n 's/^RestartSteps=//p' "$file")
    max=$(seconds "$(sed -n 's/^RestartMaxDelaySec=//p' "$file")")
    ((${steps:-0} > 0 && max > sec && max * 2 <= steady)) ||
      wrong+=("${file##*/}: RestartSec=$sec RestartSteps=${steps:-none} RestartMaxDelaySec=$max (seconds)")
    [[ ${file##*/} != nova-sessiond.service ]] || ((max <= 5)) ||
      wrong+=("nova-sessiond.service: a wait of up to $max s without the lock before sleep")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # powerd, sessiond, the speaker tuning, the memory reserve and the
  # keyring's move, at least.
  ((n >= 5))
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

# A unit refused for starting too often (five in ten seconds, systemd's
# default) fails the path unit that started it for good: on 12-03 an
# update's snapshots touched the doctor's file six times in two seconds, and
# its .path, failed, would have said no failure for the rest of the session.
# Whatever starts the doctor at a failure meets the same limit.
@test "what a path unit, a failure or limine-snapper-sync's end starts is started however often it is asked" {
  local manager units path unit checked=0 wrong=()
  local -a started
  for manager in system user; do
    units=$ROOT/usr/lib/systemd/$manager
    started=()
    for path in "$units"/*.path; do
      [[ -f $path ]] || continue
      unit=$(sed -n 's/^Unit=//p' "$path" | tail -n 1)
      started+=("${unit:-$(basename "${path%.path}").service}")
    done
    mapfile -t -O "${#started[@]}" started < <(cat "$units"/*.* "$units"/*.d/*.conf 2>/dev/null |
      sed -nE 's/^On(Failure|Success)=//p' | tr ' ' '\n' | grep . | sort -u)
    for unit in $(printf '%s\n' "${started[@]}" | sort -u); do
      checked=$((checked + 1))
      cat "$units/$unit" "$units/$unit.d"/*.conf 2>/dev/null | grep -qx 'StartLimitIntervalSec=0' ||
        wrong+=("$manager: $unit has a start limit")
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # The doctor in both managers, and Chrome's theme.
  ((checked >= 3))
}

@test "snapper's plugin has the session look after each change to one of the root's snapshots, and only then" {
  local plugin=$REPO_ROOT/data/boot/snapper/plugins/90-nova-doctor action args
  export NOVA_DOCTOR_LOOK=$SCRATCH/look
  for action in create-snapshot-post delete-snapshot-post modify-snapshot-post set-default-snapshot-post; do
    run "$plugin" "$action" / btrfs 11
    [ "$status" -eq 0 ]
    [ -e "$NOVA_DOCTOR_LOOK" ] || { echo "no look after $action"; false; }
    rm "$NOVA_DOCTOR_LOOK"
  done
  # Before a change, a look would come before its errors, and the change's
  # -post follows; /home's snapshots are not in the boot menu.
  for args in "create-snapshot-pre / btrfs 11" "delete-snapshot-pre / btrfs 9" "set-default-snapshot-pre / btrfs 11" \
    "create-snapshot-post /home btrfs 3" "delete-snapshot-post /home btrfs 2"; do
    # shellcheck disable=SC2086 # the plugin's arguments, a word each
    run "$plugin" $args
    [ "$status" -eq 0 ]
    [ ! -e "$NOVA_DOCTOR_LOOK" ] || { echo "a look at $args"; false; }
  done
  # A file it cannot touch fails nothing: a plugin that fails fails snapper's
  # command.
  NOVA_DOCTOR_LOOK=$SCRATCH/none/look run "$plugin" create-snapshot-post / btrfs 11
  [ "$status" -eq 0 ]
}

# A user manager is started only where nothing of a real session answers:
# no system bus, logind or user manager, as inside bin/seal, where
# nova-verify runs the tests. On 12-04 one started beside a real session
# loaded the installed units, and the session guard among them ended that
# session. (The session's bus is test_helper's, one that is not there.)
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
  alone || needs "no system bus, logind or user manager answering, as in bin/seal"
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
  # Where a user manager cannot run (CI's container: "the system has not
  # been booted with systemd"), the checks of the units above still stand:
  # MANAGER_UP stays empty, and the test that called this skips (there, as
  # tests/unit/allowed-skips.txt counts the tests an allowed skip is in).
  MANAGER_UP=''
  if sc is-active --quiet graphical-session.target; then
    MANAGER_UP=1
    idle
  else
    tail -n 2 "$SCRATCH/manager.log" >&2
  fi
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

@test "a burst of touches, an update's snapshots, is looked at, and the session goes on watching" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  local before
  # Each touch once the one before has been looked at, as an update's
  # snapshots and the ends of their syncs come: eight starts in eleven
  # seconds, the login's with them, is more than a unit with systemd's
  # default limit may have.
  for _ in 1 2 3 4 5 6 7; do
    touch "$SCRATCH/look"
    sleep 1.5
  done
  idle
  [ "$(sc show -p ActiveState --value nova-doctor-services.path)" = active ]
  [ "$(sc show -p Result --value nova-doctor-services.service)" = success ]
  # Fewer looks than touches: what came while one waited joined it.
  (($(runs) <= 6))
  before=$(runs)
  touch "$SCRATCH/look"
  sleep 1
  idle
  (($(runs) > before))
}

@test "a unit of Nova's that fails as the session's target stops at logout does not keep the session up" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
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

# A daemon of Nova's that crashes in a loop, as a unit of the test's manager:
# <name>.service runs <command>, and systemd starts it again <restartsec>
# seconds after each failure.
crashing() { # name restartsec command (no single quote in it)
  printf "[Service]\nType=exec\nExecStart=/bin/sh -c '%s'\nRestart=on-failure\nRestartSec=%s\n" "$3" "$2" >"$SCRATCH/units/$1.service"
}

# How many notifications have named it.
said_of() { touch "$SCRATCH/said"; grep -c -- "$1" "$SCRATCH/said" || true; }

# Up three seconds, then failed, and started again two seconds later: when
# the doctor looks, three seconds after each failure, it is running again.
@test "a daemon that crashes after a few seconds of running is said within about twenty seconds" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  local start=$SECONDS
  crashing nova-test-slow 2 'sleep 3; exit 1'
  sc daemon-reload
  sc start nova-test-slow.service
  for _ in $(seq 30); do
    (($(said_of nova-test-slow) == 0)) || break
    sleep 1
  done
  echo "said after $((SECONDS - start)) s, $(sc show -p NRestarts --value nova-test-slow.service) restarts"
  sc stop nova-test-slow.service
  (($(said_of nova-test-slow) == 1))
  ((SECONDS - start <= 25))
}

# Two at once, so that a look nearly always finds one of them running: that
# is no recovery, and each is said once.
@test "two daemons crashing at once are said once each" {
  manager
  [[ -n $MANAGER_UP ]] || skip "no user manager comes up here"
  crashing nova-test-fast 2 'exit 1'
  crashing nova-test-mid 5 'sleep 2; exit 1'
  sc daemon-reload
  sc start nova-test-fast.service nova-test-mid.service || true
  sleep 45
  echo "fast $(said_of nova-test-fast), mid $(said_of nova-test-mid), $(runs) looks"
  sc stop nova-test-fast.service nova-test-mid.service
  (($(said_of nova-test-fast) == 1))
  (($(said_of nova-test-mid) == 1))
}
