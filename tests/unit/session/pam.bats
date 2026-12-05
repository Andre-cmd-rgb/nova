#!/usr/bin/env bats

# The fingerprint at the password prompts of polkit and sudo: the PAM and
# sudoers files that put it ahead of the password, and the check that skips
# the reader while it is out of reach or a session is locked, and waits a
# moment while fprintd still holds it after the last finger.

load ../test_helper

PAM=$REPO_ROOT/data/session/pam.d
LID_OPEN=$REPO_ROOT/src/cli/bin/nova-hw-laptop-open
ALLOWED=$REPO_ROOT/src/cli/bin/nova-fingerprint-allowed
SUDOERS=$REPO_ROOT/data/session/sudoers.d/20-nova-pam

setup() {
  setup_scratch
  export NOVA_LID_PATH=$SCRATCH/lid
  # logind as loginctl answers: the sessions in $SESSIONS, a line each
  # ("<id> <LockedHint>"), or a failure while $SCRATCH/no-logind exists.
  export SESSIONS=$SCRATCH/sessions NO_LOGIND=$SCRATCH/no-logind
  export NOVA_LOGINCTL=$SCRATCH/loginctl
  : >"$SESSIONS"
  cat >"$NOVA_LOGINCTL" <<'STUB'
#!/bin/bash
[[ ! -e $NO_LOGIND ]] || { echo "Failed to connect to bus" >&2; exit 1; }
case $1 in
  list-sessions) awk '{ print $1, 1000, "andre", "seat0" }' "$SESSIONS" ;;
  show-session) awk -v id="$2" '$1 == id { print $2; found = 1 } END { exit !found }' "$SESSIONS" ;;
  *) exit 2 ;;
esac
STUB
  chmod +x "$NOVA_LOGINCTL"
  # No system bus, unless a test makes one: fprintd is not running.
  export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$SCRATCH/no-bus
  export NOVA_PROC=$SCRATCH/proc
  # The check's sleep, a poll each: it counts them in $POLLS, and at the
  # poll $RELEASE_AT fprintd lets go of the reader, at $LOCK_AT a session
  # locks. No time passes.
  export POLLS=$SCRATCH/polls RELEASE_AT='' LOCK_AT=''
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/sleep" <<'STUB'
#!/bin/bash
polls=$(($(cat "$POLLS" 2>/dev/null || echo 0) + 1))
echo "$polls" >"$POLLS"
[[ $polls != "$RELEASE_AT" ]] || rm -f "$NOVA_PROC"/*/fd/*
[[ $polls != "$LOCK_AT" ]] || echo '1 yes' >"$SESSIONS"
STUB
  chmod +x "$SCRATCH/bin/sleep"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  [ ! -s "$SCRATCH/pids" ] || xargs kill <"$SCRATCH/pids" 2>/dev/null || true
  teardown_scratch
}

# A system bus of the test's own, which would start $SCRATCH/started for
# fprintd's name if asked to start fprintd.
system_bus() {
  mkdir -p "$SCRATCH/services"
  cat >"$SCRATCH/bus.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:path=$SCRATCH/bus</listen>
  <servicedir>$SCRATCH/services</servicedir>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
EOF
  printf '[D-BUS Service]\nName=net.reactivated.Fprint\nExec=/usr/bin/touch %s/started\n' "$SCRATCH" \
    >"$SCRATCH/services/net.reactivated.Fprint.service"
  dbus-daemon --config-file="$SCRATCH/bus.conf" --nofork --nopidfile 3>&- &
  echo $! >>"$SCRATCH/pids"
  for _ in $(seq 100); do [ -S "$SCRATCH/bus" ] && break; /usr/bin/sleep 0.05; done
  export DBUS_SYSTEM_BUS_ADDRESS=unix:path=$SCRATCH/bus
}

# fprintd on that bus: a program that holds its name, whose open files are
# $NOVA_PROC/<its pid>/fd, the reader's device file <path> among them when
# one is given (and a socket and /dev/null, as fprintd has).
fprintd() { # [path]
  system_bus
  DBUS_SESSION_BUS_ADDRESS=$DBUS_SYSTEM_BUS_ADDRESS dbus-test-tool black-hole --session \
    --name=net.reactivated.Fprint 3>&- &
  echo $! >>"$SCRATCH/pids"
  FPRINTD=$!
  for _ in $(seq 100); do
    busctl --system call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
      GetConnectionUnixProcessID s net.reactivated.Fprint >/dev/null 2>&1 && break
    /usr/bin/sleep 0.05
  done
  mkdir -p "$NOVA_PROC/$FPRINTD/fd"
  ln -s /dev/null "$NOVA_PROC/$FPRINTD/fd/0"
  ln -s 'socket:[4242]' "$NOVA_PROC/$FPRINTD/fd/3"
  [ -z "${1:-}" ] || ln -s "$1" "$NOVA_PROC/$FPRINTD/fd/9"
}

polls() { cat "$POLLS" 2>/dev/null || echo 0; }

# The PAM lines of a file, comments and blank lines dropped, each line's
# columns joined by one space.
pam_lines() { sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$1" | tr -s ' \t' ' '; }

@test "the lid check says no only for a shut lid, so PAM skips the reader then" {
  write_file "$NOVA_LID_PATH/LID/state" 'state:      open'
  run "$LID_OPEN"
  [ "$status" -eq 0 ]
  write_file "$NOVA_LID_PATH/LID/state" 'state:      closed'
  run "$LID_OPEN"
  [ "$status" -ne 0 ]
}

@test "without a lid, a desktop's, the reader stays in" {
  run "$LID_OPEN"
  [ "$status" -eq 0 ]
}

@test "a finger may answer while the lid is open and no session is locked" {
  printf '1 no\n2 no\n' >"$SESSIONS"
  run "$ALLOWED"
  [ "$status" -eq 0 ]
  write_file "$NOVA_LID_PATH/LID/state" 'state:      open'
  run "$ALLOWED"
  [ "$status" -eq 0 ]
}

@test "no finger with the lid shut" {
  printf '1 no\n' >"$SESSIONS"
  write_file "$NOVA_LID_PATH/LID/state" 'state:      closed'
  run "$ALLOWED"
  [ "$status" -ne 0 ]
}

@test "no finger while any session is locked, so a sudo in the background cannot take the lock's touch" {
  printf '1 yes\n2 no\n' >"$SESSIONS"
  run "$ALLOWED"
  [ "$status" -ne 0 ]
  printf '2 no\n1 yes\n' >"$SESSIONS"
  run "$ALLOWED"
  [ "$status" -ne 0 ]
}

@test "no finger when logind cannot be asked; a session that ended since the listing says nothing" {
  printf '1 no\n' >"$SESSIONS"
  touch "$NO_LOGIND"
  run "$ALLOWED"
  [ "$status" -ne 0 ]
  rm "$NO_LOGIND"
  # Listed, then gone: show-session fails for it.
  cat >"$NOVA_LOGINCTL" <<'STUB'
#!/bin/bash
case $1 in
  list-sessions) echo '7 1000 andre seat0' ;;
  show-session) exit 1 ;;
esac
STUB
  run "$ALLOWED"
  [ "$status" -eq 0 ]
}

@test "with fprintd not running, a finger may answer at once, and asking does not start fprintd" {
  printf '1 no\n' >"$SESSIONS"
  system_bus
  run "$ALLOWED"
  [ "$status" -eq 0 ]
  [ "$(polls)" = 0 ]
  [ ! -e "$SCRATCH/started" ]
}

@test "fprintd with the reader closed: a finger may answer at once" {
  printf '1 no\n' >"$SESSIONS"
  fprintd
  run "$ALLOWED"
  [ "$status" -eq 0 ]
  [ "$(polls)" = 0 ]
}

@test "fprintd still holding the reader after the last finger: the check waits until it lets go" {
  printf '1 no\n' >"$SESSIONS"
  fprintd /dev/bus/usb/003/005
  RELEASE_AT=3 run "$ALLOWED"
  [ "$status" -eq 0 ]
  [ "$(polls)" = 3 ]
}

@test "a reader held for good is waited for two seconds, then pam_fprintd may try as before" {
  printf '1 no\n' >"$SESSIONS"
  fprintd /dev/bus/usb/003/005
  run "$ALLOWED"
  [ "$status" -eq 0 ]
  [ "$(polls)" = 20 ]
}

@test "a lock that comes while the check waits takes the finger away" {
  printf '1 no\n' >"$SESSIONS"
  fprintd /dev/bus/usb/003/005
  RELEASE_AT=5 LOCK_AT=2 run "$ALLOWED"
  [ "$status" -ne 0 ]
}

@test "under a lock the check says no at once, without waiting for the reader" {
  printf '1 yes\n' >"$SESSIONS"
  fprintd /dev/bus/usb/003/005
  run "$ALLOWED"
  [ "$status" -ne 0 ]
  [ "$(polls)" = 0 ]
}

@test "each kind of reader fprintd may open counts, and nothing else it has open does" {
  local path
  printf '1 no\n' >"$SESSIONS"
  fprintd
  for path in /dev/bus/usb/001/002 /dev/spidev1.0 /dev/hidraw3 /dev/cros_fp; do
    rm -f "$POLLS"
    ln -sfn "$path" "$NOVA_PROC/$FPRINTD/fd/9"
    RELEASE_AT=1 run "$ALLOWED"
    [ "$status" -eq 0 ]
    [ "$(polls)" = 1 ] || { echo "$path: $(polls) polls"; false; }
  done
  for path in /dev/urandom /dev/ttyS0 /var/lib/fprint/andre/synaptics/0/7 'anon_inode:[eventfd]'; do
    rm -f "$POLLS"
    ln -sfn "$path" "$NOVA_PROC/$FPRINTD/fd/9"
    run "$ALLOWED"
    [ "$status" -eq 0 ]
    [ "$(polls)" = 0 ] || { echo "$path: $(polls) polls"; false; }
  done
}

@test "the check's jump lands past the fingerprint, on the password" {
  local f
  for f in polkit-1 nova-sudo; do
    run pam_lines "$PAM/$f"
    [ "${lines[0]}" = "auth [success=ignore default=1] pam_exec.so quiet seteuid /usr/lib/nova/bin/nova-fingerprint-allowed" ]
    [ "${lines[1]}" = "-auth sufficient pam_fprintd.so timeout=15" ]
    [[ ${lines[2]} == "auth include "* ]]
  done
}

# Every stack Nova ships that takes a finger has the check right before the
# reader, run as root (seteuid: sudo's own user could not see what fprintd
# has open), so that none takes the lock's touch or gives up on a reader
# fprintd is still letting go of. The lock's own stack is the one without:
# it is the lock, and the shell tries it again after a quick failure
# (plugins/lock/Service.qml, scanAgain).
@test "each stack with the reader has the check, as root, right before it; the lock's has none" {
  local f found=0 wrong=()
  for f in "$PAM"/*; do
    run pam_lines "$f"
    for i in "${!lines[@]}"; do
      [[ ${lines[i]} =~ ^-?auth\ .*pam_fprintd\.so ]] || continue
      found=$((found + 1))
      if [[ ${f##*/} == nova-lock-fingerprint ]]; then
        ((i == 0)) || wrong+=("${f##*/}: the lock's reader comes after something")
      elif ((i == 0)) || [[ ${lines[i - 1]} != "auth [success=ignore default=1] pam_exec.so quiet seteuid /usr/lib/nova/bin/nova-fingerprint-allowed" ]]; then
        wrong+=("${f##*/}: no check, as root, right before the reader")
      fi
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$found" -eq 3 ]
}

@test "polkit-1 runs polkit's own stack after the fingerprint" {
  [[ -f /usr/lib/pam.d/polkit-1 ]] || needs polkit
  diff <(pam_lines "$PAM/polkit-1" | tail -n +3) <(pam_lines /usr/lib/pam.d/polkit-1)
}

@test "nova-sudo runs sudo's own stack after the fingerprint" {
  run pam_lines "$PAM/nova-sudo"
  [ "${lines[2]}" = "auth include sudo" ]
  [ "${lines[3]}" = "account include sudo" ]
  [ "${lines[4]}" = "session include sudo" ]
  [ "${#lines[@]}" -eq 5 ]
}

@test "the sudoers drop-in parses, and names the PAM service Nova ships" {
  command -v visudo >/dev/null || needs "sudo's visudo"
  visudo -cqf "$SUDOERS"
  grep -qx 'Defaults pam_service=nova-sudo, pam_login_service=nova-sudo' "$SUDOERS"
  [ -f "$PAM/nova-sudo" ]
}

# The recheck of 2026-12-05: sudo kept the caller's PATH, as Arch's sudoers
# sets no secure_path, so a program the account put first on it ran as root
# in place of what sudo was asked for, and of what that runs by name.
@test "sudo runs what it finds in root's own folders, never on the caller's PATH" {
  local paths folder
  paths=$(sed -nE 's/^Defaults[[:space:]]+secure_path="([^"]*)"$/\1/p' "$SUDOERS")
  [ "$paths" = /usr/local/sbin:/usr/local/bin:/usr/bin ]
  # Each folder root's own, none of an account's, none relative.
  for folder in ${paths//:/ }; do
    [[ $folder == /usr/* && $folder != *..* ]]
  done
}

@test "the drop-in's name has no dot, or sudo would skip it" {
  [[ $(basename "$SUDOERS") != *.* && $(basename "$SUDOERS") != *~ ]]
}
