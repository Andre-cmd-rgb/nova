#!/usr/bin/env bats

# Every user unit Nova installs, as systemd itself works out their order:
# `systemd --test --user` builds the start-up transaction from a folder of
# units and prints it, starting nothing. The targets and services of other
# packages around them are stand-ins.

load ../test_helper

setup_file() { install_tree "$BATS_FILE_TMPDIR/root"; }

setup() {
  setup_scratch
  [[ -x /usr/lib/systemd/systemd ]] || needs systemd
  units=$SCRATCH/units
  mkdir -p "$SCRATCH/run"
  chmod 700 "$SCRATCH/run"
  cp -a "$BATS_FILE_TMPDIR/root/usr/lib/systemd/user" "$units"
  local target name
  for target in graphical-session graphical-session-pre basic default shutdown; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$units/$target.target"
  done
  printf '[Unit]\nRefuseManualStart=yes\nWants=graphical-session-pre.target\n' >"$units/graphical-session.target"
  printf '[Socket]\nListenStream=%%t/bus\n' >"$units/dbus.socket"
  # The stock units Nova's are ordered against, as their packages have them.
  stock dbus
  stock pipewire pipewire-pulse wireplumber wayland-session-waitenv
  stock xdg-desktop-portal 'PartOf=graphical-session.target' 'After=graphical-session.target'
  stock xdg-desktop-portal-hyprland 'PartOf=graphical-session.target' 'After=graphical-session.target'
  printf 'Type=dbus\nBusName=org.freedesktop.impl.portal.desktop.hyprland\n' >>"$units/xdg-desktop-portal-hyprland.service"
  # What uwsm starts: the session's own target and, with it, Nova's.
  printf '[Unit]\nDescription=a login\nWants=graphical-session.target nova-session.target xdg-desktop-portal.service\n' \
    >"$units/a-login.target"
}

teardown() { teardown_scratch; }

stock() { # unit [lines of [Unit]], or units alone
  local unit
  if [[ ${2:-} != *=* ]]; then
    for unit; do stock "$unit" Description=stock; done
    return
  fi
  unit=$1
  shift
  { printf '[Unit]\n'; printf '%s\n' "$@"; printf '[Service]\nExecStart=/bin/true\n'; } >"$units/$unit.service"
}

# The transaction of a login, and what systemd said of it.
transaction() {
  env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$SCRATCH/run" SYSTEMD_UNIT_PATH="$units" \
    timeout 30 /usr/lib/systemd/systemd --test --user --unit=a-login.target --no-pager \
    >"$SCRATCH/transaction" 2>"$SCRATCH/said" || true
  starts a-login.target || {
    cat "$SCRATCH/said" >&2
    needs "a systemd that makes a test run here, and prints it as this reads it"
  }
}

# Whether the transaction has a job that starts <unit>.
starts() { grep -qF "Action: $1 -> start" "$SCRATCH/transaction"; }

@test "a login starts every unit of Nova's that hangs from its session, in an order with no cycle" {
  transaction
  fails grep -iE 'ordering cycle|deleted to break' "$SCRATCH/said"
  local link count=0
  for link in "$units"/nova-session.target.wants/*; do
    starts "${link##*/}" || { echo "not started: ${link##*/}"; cat "$SCRATCH/said"; false; }
    count=$((count + 1))
  done
  [ "$count" -ge 5 ]
}

@test "systemd reads every one of Nova's units without a complaint" {
  transaction
  fails grep -E '/nova-[^:]*:[0-9]+: |Two services allocated' "$SCRATCH/said"
}

# The screen's portal has to be Nova's own before the portal looks for it, or
# the stock one would start, which reads its settings in the home.
@test "the screen's portal is up before the desktop portal asks for it, and is the only one" {
  transaction
  starts nova-portal-hyprland.service
  starts xdg-desktop-portal.service
  fails starts xdg-desktop-portal-hyprland.service
  awk '$2 == "Unit" && NF == 3 { here = ($3 == "nova-portal-hyprland.service:") }
    here && $1 == "Before:" && $2 == "xdg-desktop-portal.service" { found = 1 } END { exit !found }' "$SCRATCH/transaction"
}

# The portal asks D-Bus for the password store, which starts gnome-keyring
# where KWallet, the login's, has not answered yet.
@test "the password store is up before the desktop portal asks for it" {
  transaction
  awk '$2 == "Unit" && NF == 3 { here = ($3 == "nova-keyring.service:") }
    here && $1 == "Before:" && $2 == "xdg-desktop-portal.service" { found = 1 } END { exit !found }' "$SCRATCH/transaction"
}

@test "another desktop's login starts nothing of Nova's" {
  sed -i 's/ nova-session\.target//' "$units/a-login.target"
  transaction
  fails grep -E 'Action: nova-.* -> start' "$SCRATCH/transaction"
}

@test "the session's end is the end of every unit that started with it" {
  local file
  grep -qx 'BindsTo=graphical-session.target' "$units/nova-session.target"
  for file in "$units"/nova-session.target.wants/*; do
    grep -qE '^(PartOf|BindsTo)=.*(nova|graphical)-session\.target' "$file" || { echo "${file##*/} outlives it"; false; }
  done
}
