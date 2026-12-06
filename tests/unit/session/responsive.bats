#!/usr/bin/env bats

# The desktop stays responsive while something heavy runs
# (docs/performance.md): what Nova ships for it, read as systemd reads it
# from an installed tree.

load ../test_helper

setup() {
  setup_scratch
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-systemd >/dev/null
}

teardown() { teardown_scratch; }

# Sets setting to <property> of the user unit <unit> as the user manager
# loads it: the installed drop-ins over a stand-in of systemd's own unit,
# read by `systemd --test`, which starts nothing. Not printed for a $( ),
# where its skip would end the $( ) alone, and the test would fail.
user_setting() { # unit property
  local units=$SCRATCH/units dump
  mkdir -p "$units" "$SCRATCH/run"
  chmod 700 "$SCRATCH/run"
  cp -r "$SCRATCH/root/usr/lib/systemd/user/." "$units/"
  printf '[Unit]\nDescription=stand-in\n' >"$units/default.target"
  [[ -e $units/$1 ]] || printf '[Unit]\nDescription=stand-in\n' >"$units/$1"
  if [[ ! -x /usr/lib/systemd/systemd ]] || ! dump=$(env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$SCRATCH/run" \
    SYSTEMD_UNIT_PATH="$units" timeout 30 /usr/lib/systemd/systemd --test --user --unit="$1" --no-pager 2>/dev/null); then
    needs "a systemd that makes a test run here"
  fi
  setting=$(awk -v unit="$1" -v key="$2:" '
    $2 == "Unit" && NF == 3 { here = ($3 == unit ":") }
    here && $1 == key { print $2; exit }' <<<"$dump")
}

@test "the desktop's slice weighs ten times an app's, so the compositor is let in first" {
  user_setting session.slice CPUWeight
  [ "$setting" = 1000 ]
  # An app's slice keeps systemd's default (unset: 100).
  user_setting app.slice CPUWeight
  [ "$setting" = 18446744073709551615 ]
}

@test "Nova's own background work runs behind the apps, not only niced among them" {
  # A nice level or the idle I/O class counts only within one CPU group, and
  # each unit of app.slice may be one: a service that is to step back for
  # the apps must run in background.slice (docs/performance.md).
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-session >/dev/null
  local unit found=0 wrong=()
  for unit in "$SCRATCH"/root/usr/lib/systemd/user/*.service; do
    grep -Eqx 'Nice=[1-9][0-9]*|IOSchedulingClass=(idle|3)' "$unit" || continue
    found=$((found + 1))
    grep -qx 'Slice=background.slice' "$unit" || wrong+=("${unit##*/}")
  done
  printf 'not in background.slice: %s\n' "${wrong[@]}"
  [ "${#wrong[@]}" = 0 ]
  # The autoupdate and the Flatpak driver check, at least.
  [ "$found" -ge 2 ]
}

@test "systemd-oomd may end an app, and nothing in background.slice or the desktop's slice" {
  # A build nova-sessiond moves behind the apps carries the apps' two
  # settings on its own scope (batch.rs, proved in batch-move.bats).
  # background.slice also holds uwsm's lifeline of the session, whose end is
  # the whole session's, and session.slice the compositor.
  local property slice
  for property in ManagedOOMMemoryPressure ManagedOOMSwap; do
    user_setting app.slice "$property"
    [ "$setting" = kill ]
    for slice in background.slice background-graphical.slice session.slice; do
      user_setting "$slice" "$property"
      echo "$slice $property=$setting"
      [ "$setting" = auto ]
    done
  done
}

@test "what the computer sends is paced by BBR, whose module is loaded before the setting" {
  local root=$SCRATCH/root
  grep -qx 'net.ipv4.tcp_congestion_control = bbr' "$root/usr/lib/sysctl.d/90-nova.conf"
  grep -qx 'tcp_bbr' "$root/usr/lib/modules-load.d/nova-tcp-bbr.conf"
  # Nova's kernel builds it (Arch's linux and linux-lts do too).
  grep -qx 'CONFIG_TCP_CONG_BBR=[ym]' "$REPO_ROOT/packaging/linux-nova/config.x86_64"
}
