#!/usr/bin/env bats

# The fingerprint at the password prompts of polkit and sudo: the PAM and
# sudoers files that put it ahead of the password, and the check that skips
# the reader while it is out of reach or a session is locked.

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
}

teardown() {
  teardown_scratch
}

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

@test "the check's jump lands past the fingerprint, on the password" {
  local f
  for f in polkit-1 nova-sudo; do
    run pam_lines "$PAM/$f"
    [ "${lines[0]}" = "auth [success=ignore default=1] pam_exec.so quiet /usr/lib/nova/bin/nova-fingerprint-allowed" ]
    [ "${lines[1]}" = "-auth sufficient pam_fprintd.so timeout=15" ]
    [[ ${lines[2]} == "auth include "* ]]
  done
}

@test "polkit-1 runs polkit's own stack after the fingerprint" {
  [[ -f /usr/lib/pam.d/polkit-1 ]] || skip "polkit is not installed"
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
  command -v visudo >/dev/null || skip "sudo is not installed"
  visudo -cqf "$SUDOERS"
  grep -qx 'Defaults pam_service=nova-sudo, pam_login_service=nova-sudo' "$SUDOERS"
  [ -f "$PAM/nova-sudo" ]
}

@test "the drop-in's name has no dot, or sudo would skip it" {
  [[ $(basename "$SUDOERS") != *.* && $(basename "$SUDOERS") != *~ ]]
}
