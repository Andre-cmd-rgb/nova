#!/usr/bin/env bats

# data/session/bin/nova-session-guard: it guards a person's own login, and
# ends only the one session it guards. On 12-04 a user manager a test had
# started ran the installed guard, which ended every session of the user (the
# real desktop with it); and the greeter's manager ran it too, which ended the
# greeter every 19 seconds after a logout.
#
# The guard runs with only stand-ins on PATH, and the few real tools it needs
# linked in by their full paths: a stand-in left out reaches no real loginctl
# or systemctl. loginctl logs each call and answers from $SCRATCH: display
# (logind's Display session for the user), sessions/<id> (that session's
# User=, Type=, Seat= and Remote=, as `session` writes them), refuse
# (terminate-session fails). nova-shell answers with lock-state, or
# nothing (a lock that never engages).

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls GUARD_UID=1000 GUARD_USER=person
  # A session's own, where the tests are run from one.
  unset XDG_SESSION_ID NOVA_LOGIN
  mkdir -p "$SCRATCH/bin" "$SCRATCH/sessions"
  : >"$CALLS"
  cat >"$SCRATCH/bin/id" <<'EOF'
#!/bin/bash
case $* in
  -u) echo "$GUARD_UID" ;;
  -un) echo "$GUARD_USER" ;;
  *) exec /usr/bin/id "$@" ;;
esac
EOF
  cat >"$SCRATCH/bin/loginctl" <<'EOF'
#!/bin/bash
echo "loginctl $*" >>"$CALLS"
case $1 in
  show-user) if [[ -e $SCRATCH/display ]]; then echo "$(<"$SCRATCH/display")"; fi ;;
  show-session)
    if [[ ! -e $SCRATCH/sessions/$2 ]]; then
      echo "Failed to get session path: No session '$2' known" >&2
      exit 1
    fi
    # show-session <id> -p <property> --value
    while IFS='=' read -r key value; do
      if [[ $key == "$4" ]]; then echo "$value"; fi
    done <"$SCRATCH/sessions/$2" ;;
  terminate-session) [[ ! -e $SCRATCH/refuse ]] ;;
esac
EOF
  cat >"$SCRATCH/bin/nova-shell" <<'EOF'
#!/bin/bash
echo "nova-shell $*" >>"$CALLS"
if [[ -e $SCRATCH/lock-state ]]; then echo "$(<"$SCRATCH/lock-state")"; fi
EOF
  printf '#!/bin/bash\necho "systemctl $*" >>"$CALLS"\n' >"$SCRATCH/bin/systemctl"
  printf '#!/bin/bash\necho first-unlock >>"$CALLS"\n' >"$SCRATCH/bin/nova-session-first-unlock"
  chmod +x "$SCRATCH"/bin/*
  for tool in sed sleep timeout; do ln -s "$(type -P "$tool")" "$SCRATCH/bin/$tool"; done
}

teardown() { teardown_scratch; }

# A session logind knows: its uid, its type (wayland), its seat (seat0; ""
# for none) and whether it is remote (no; yes for an SSH login's).
session() { # id uid [type] [seat] [remote]
  printf 'User=%s\nType=%s\nSeat=%s\nRemote=%s\n' "$2" "${3:-wayland}" "${4-seat0}" "${5:-no}" >"$SCRATCH/sessions/$1"
}

# The cgroup of the guard a login's own user manager runs.
own_cgroup() { echo "/user.slice/user-$GUARD_UID.slice/user@$GUARD_UID.service/app.slice/nova-session-guard.service"; }

# Runs the guard as the unit would, from <cgroup> (its login's own by
# default; "none" for no cgroup at all), asking for the lock $ATTEMPTS times
# (twice by default). A guard still asking after a minute is stopped.
guard() { # [cgroup]
  local cgroup=${1:-$(own_cgroup)}
  if [[ $cgroup == none ]]; then : >"$SCRATCH/cgroup"; else printf '0::%s\n' "$cgroup" >"$SCRATCH/cgroup"; fi
  : >"$CALLS"
  run timeout 60 env PATH="$SCRATCH/bin" NOVA_SESSION_GUARD_CGROUP="$SCRATCH/cgroup" \
    NOVA_SESSION_GUARD_ATTEMPTS="${ATTEMPTS:-2}" "$REPO_ROOT/data/session/bin/nova-session-guard"
}

# What it asked of logind to end.
terminated() { grep '^loginctl \(terminate\|kill\)-' "$CALLS" || true; }

@test "a user manager nested in a test's scope guards nothing, and asks logind nothing" {
  # 12-04's: a test's systemd --user, in a scope of the real manager's.
  guard "/user.slice/user-$GUARD_UID.slice/user@$GUARD_UID.service/app.slice/run-p2617285-i2617586.scope/app.slice/nova-session-guard.service"
  fails grep -q '^loginctl' "$CALLS"
  # Failed, for nova doctor to say.
  [ "$status" -eq 1 ]
  [[ $output == *"not run by a login's own user manager"* ]]
  # Nor a session's own processes, nor a guard named otherwise, nor nothing.
  for cgroup in "/user.slice/user-$GUARD_UID.slice/session-3.scope" \
    "/user.slice/user-$GUARD_UID.slice/user@$GUARD_UID.service/app.slice/other.service" \
    "/user.slice/user-1001.slice/user@1001.service/app.slice/nova-session-guard.service" none; do
    guard "$cgroup"
    fails grep -q '^loginctl' "$CALLS"
    [ "$status" -eq 1 ]
  done
}

@test "a slice a drop-in nests in app.slice is still its login's own manager's" {
  export XDG_SESSION_ID=3
  session 3 "$GUARD_UID"
  guard "/user.slice/user-$GUARD_UID.slice/user@$GUARD_UID.service/app.slice/app-graphical.slice/nova-session-guard.service"
  [ "$(terminated)" = 'loginctl terminate-session 3' ]
  [ "$status" -eq 1 ]
}

@test "run from the test's own cgroup, with no stand-in for it, it guards nothing and says so" {
  export XDG_SESSION_ID=3
  session 3 "$GUARD_UID"
  run timeout 60 env PATH="$SCRATCH/bin" NOVA_SESSION_GUARD_ATTEMPTS=2 "$REPO_ROOT/data/session/bin/nova-session-guard"
  fails grep -q '^loginctl' "$CALLS"
  [ "$status" -eq 1 ]
  [[ $output == *"not run by a login's own user manager"* ]]
}

@test "a system account's user manager, the greeter's, guards nothing" {
  export GUARD_UID=963 GUARD_USER=greeter
  # Where the greeter's manager ran it on 12-04.
  guard /user.slice/user-963.slice/user@963.service/app.slice/nova-session-guard.service
  # Not even asked for a lock it never shows.
  [ ! -s "$CALLS" ]
  [ "$status" -eq 0 ]
  [[ $output == *"system account"* ]]
  export NOVA_LOGIN=password
  guard /user.slice/user-963.slice/user@963.service/app.slice/nova-session-guard.service
  [ ! -s "$CALLS" ]
  [ "$status" -eq 0 ]
}

@test "a password login runs the first unlock, in its own login's manager alone" {
  export NOVA_LOGIN=password
  guard
  [ "$(cat "$CALLS")" = first-unlock ]
  [ "$status" -eq 0 ]
  guard "/user.slice/user-$GUARD_UID.slice/user@$GUARD_UID.service/app.slice/run-p2617285-i2617586.scope/app.slice/nova-session-guard.service"
  [ ! -s "$CALLS" ]
  [ "$status" -eq 1 ]
}

@test "a lock that never engages ends its own session, the one uwsm recorded, and nothing more" {
  export XDG_SESSION_ID=3
  session 3 "$GUARD_UID"
  echo secure >"$SCRATCH/lock-state"
  guard
  [ "$status" -eq 0 ]
  fails grep -q '^loginctl' "$CALLS"

  rm "$SCRATCH/lock-state"
  guard
  [ "$(terminated)" = 'loginctl terminate-session 3' ]
  [ "$status" -eq 1 ]
  [[ $output == *"the lock did not engage; ending the session"* ]]

  # logind will not end it: nothing else is ended in its place.
  touch "$SCRATCH/refuse"
  guard
  [ "$(terminated)" = 'loginctl terminate-session 3' ]
  [ "$status" -ne 0 ]
}

@test "with no session of its own known, it ends nothing, never every session of the user" {
  guard
  [ -z "$(terminated)" ]
  [ "$status" -eq 1 ]
  [[ $output == *"no session of this login to end"* ]]
}

@test "with no record from uwsm, it ends logind's Display session for the user, once logind says it is the user's and graphical on a seat" {
  echo 4 >"$SCRATCH/display"
  session 4 "$GUARD_UID"
  guard
  [ "$(terminated)" = 'loginctl terminate-session 4' ]
  [ "$status" -eq 1 ]
}

@test "logind's Display session for the user is left alone when it is a console's, an SSH login's or on no seat" {
  echo 5 >"$SCRATCH/display"
  for kind in "tty seat0 no graphical" "tty - yes local" "wayland - no local"; do
    read -r type seat remote said <<<"$kind"
    [[ $seat != - ]] || seat=
    session 5 "$GUARD_UID" "$type" "$seat" "$remote"
    guard
    [ -z "$(terminated)" ]
    [ "$status" -eq 1 ]
    [[ $output == *"session 5 is not a $said one"*", so it is left alone"* ]]
  done
  session 5 "$GUARD_UID" x11 seat0
  guard
  [ "$(terminated)" = 'loginctl terminate-session 5' ]
}

@test "the session uwsm recorded is left alone when it is an SSH login's, or on no seat" {
  # Without uwsm's file the record is the user manager's XDG_SESSION_ID,
  # which an SSH login can set (dbus-update-activation-environment --all).
  export XDG_SESSION_ID=9
  session 9 "$GUARD_UID" tty "" yes
  guard
  [ -z "$(terminated)" ]
  [ "$status" -eq 1 ]
  [[ $output == *"session 9 is not a local one on a seat (remote yes, seat none), so it is left alone"* ]]
  # Each half on its own: remote on a seat, local on none.
  session 9 "$GUARD_UID" wayland seat0 yes
  guard
  [ -z "$(terminated)" ]
  [[ $output == *"session 9 is not a local one on a seat (remote yes, seat seat0)"* ]]
  session 9 "$GUARD_UID" wayland "" no
  guard
  [ -z "$(terminated)" ]
  [[ $output == *"session 9 is not a local one on a seat (remote no, seat none)"* ]]
  # uwsm's record names the session itself: its type is not asked.
  session 9 "$GUARD_UID" tty seat0 no
  guard
  [ "$(terminated)" = 'loginctl terminate-session 9' ]
}

@test "another user's session, or one logind does not know, is left alone" {
  export XDG_SESSION_ID=7
  session 7 1001
  guard
  [ -z "$(terminated)" ]
  [ "$status" -eq 1 ]
  [[ $output == *"session 7 is not this user's (1001), so it is left alone"* ]]
  # A record left from a session that has ended.
  export XDG_SESSION_ID=8
  guard
  [ -z "$(terminated)" ]
  [ "$status" -eq 1 ]
  [[ $output == *"session 8 is not this user's (unknown)"* ]]
}

@test "a deadline from outside is never later than the guard's own 75 asks, 240 ms apart" {
  # No answer, and no waiting between asks: what counts is how many, and
  # the wait asked for each time. 75 asks of 240 ms are its 18 seconds.
  rm "$SCRATCH/bin/sleep"
  printf '#!/bin/bash\necho "sleep $*" >>"$CALLS"\n' >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/sleep"
  export XDG_SESSION_ID=3
  session 3 "$GUARD_UID"
  ATTEMPTS=99999999 guard
  [ "$(grep -c '^nova-shell lock state$' "$CALLS")" -eq 75 ]
  [ "$(grep -c '^sleep 0.24$' "$CALLS")" -eq 75 ]
  [ "$(grep -c '^sleep' "$CALLS")" -eq 75 ]
  [ "$(terminated)" = 'loginctl terminate-session 3' ]
}

@test "a deadline from outside is digits alone: a command written into it does not run" {
  # Bash's arithmetic runs one in the index of an array that is set.
  echo secure >"$SCRATCH/lock-state"
  ATTEMPTS="BASH_VERSINFO[\$(echo ran >$SCRATCH/ran)0]" guard
  [ ! -e "$SCRATCH/ran" ]
  [ "$status" -eq 0 ]
}

@test "the unit hands the guard none of its test seams, whatever the session's environment has" {
  [[ -x /usr/lib/systemd/systemd ]] || needs systemd
  # Every seam the script reads.
  seams=$(grep -oE 'NOVA_SESSION_GUARD_[A-Z_]+' "$REPO_ROOT/data/session/bin/nova-session-guard" | sort -u)
  [ -n "$seams" ]
  units=$SCRATCH/units
  mkdir -p "$units"
  cp "$REPO_ROOT/data/session/systemd/nova-session-guard.service" "$units/"
  for target in graphical-session.target graphical-session-pre.target basic.target default.target shutdown.target; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$units/$target"
  done
  # systemd's own reading of the unit; it starts nothing.
  if ! env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" SYSTEMD_UNIT_PATH="$units" \
    timeout 30 /usr/lib/systemd/systemd --test --user --unit=nova-session-guard.service --no-pager >"$SCRATCH/transaction" 2>"$SCRATCH/systemd.log" ||
    ! grep -q $'^\t→ Unit nova-session-guard.service:' "$SCRATCH/transaction"; then
    # What systemd said, for a run that fails here (CI's, as
    # NOVA_STRICT_TESTS has it); a skip shows none.
    cat "$SCRATCH/systemd.log" >&2
    needs "a systemd that makes a test run here, and prints it as this reads it"
  fi
  unset=$(awk '
    $2 == "Unit" && NF == 3 { here = ($3 == "nova-session-guard.service:") }
    here && /^\t\tUnsetEnvironment: / { print $2 }' "$SCRATCH/transaction")
  missing=$(grep -vxF -f <(printf '%s\n' "$unset") <<<"$seams" || true)
  if [[ -n $missing ]]; then
    printf 'the session can set: %s\n' $missing
    return 1
  fi
}
