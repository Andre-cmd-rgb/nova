#!/usr/bin/env bats
# nova-apps-build: Chrome or VS Code built by a user that exists for the
# build alone, for an account through pkexec and for nova-browser-install.
# As this account, with its seams: systemd-run and systemctl are stubs, the
# build's stand-in told what to leave in the folder.

load ../test_helper

bats_require_minimum_version 1.5.0

COMMIT=0123456789abcdef0123456789abcdef01234567

setup() {
  setup_scratch
  # The build's folder as systemd makes a DynamicUser's CacheDirectory: a
  # link into private/, which only root opens.
  export NOVA_APPS_BUILD_DIR=$SCRATCH/cache/nova-apps-build
  REAL=$SCRATCH/cache/private/nova-apps-build
  mkdir -p "$REAL" "$SCRATCH/bin" "$SCRATCH/lib"
  chmod 700 "$SCRATCH/cache/private"
  ln -s private/nova-apps-build "$NOVA_APPS_BUILD_DIR"
  # Root's own folders: the packages, for whoever asked, and the lock's.
  export NOVA_APPS_BUILT_DIR=$SCRATCH/cache/nova-apps-built NOVA_APPS_BUILD_RUN=$SCRATCH/run/nova-apps-build NOVA_BIN=$SCRATCH/lib
  export CALLS=$SCRATCH/calls UNIT_WORDS=$SCRATCH/unit
  : >"$CALLS"
  # systemd-run: each word it is given on a line of $UNIT_WORDS, what the
  # build's folder holds as it starts, and the proxy file it is given, as it
  # was then; then what the build would leave, unless $BUILT says otherwise
  # ("built", the default, a package holding $MARK, "held", "none", or a
  # result line of a test's own), and its downloads.
  cat >"$SCRATCH/bin/systemd-run" <<'STUB'
#!/bin/bash
echo "systemd-run" >>"$CALLS"
printf '%s\n' "$@" >"$UNIT_WORDS"
/usr/bin/ls -A "$NOVA_APPS_BUILD_DIR/" >"$SCRATCH/found"
file=$(/usr/bin/sed -n 's/^--property=EnvironmentFile=//p' "$UNIT_WORDS")
[[ -z $file ]] || { /usr/bin/stat -c %a -- "$file" >"$SCRATCH/proxy-mode"; /usr/bin/cp -- "$file" "$SCRATCH/proxy-file"; }
echo "the build's output"
dir=$NOVA_APPS_BUILD_DIR/google-chrome
/usr/bin/mkdir -p "$dir" "$NOVA_APPS_BUILD_DIR/sources" "$NOVA_APPS_BUILD_DIR/.local/state"
: >"$NOVA_APPS_BUILD_DIR/sources/google-chrome-stable_142.0-1_amd64.deb"
[[ -z ${HANG:-} ]] || { echo $$ >"$SCRATCH/hanging"; until [[ -e $SCRATCH/stopped ]]; do /usr/bin/sleep 0.1; done; exit 1; }
case ${BUILT:-built} in
  built)
    printf '%s' "${MARK:-}" >"$dir/google-chrome-142.0-1-x86_64.pkg.tar"
    echo "built google-chrome $COMMIT $NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar" >"$dir/result" ;;
  held) echo "held google-chrome" >"$dir/result" ;;
  none) ;;
  *)
    # The file the line names, made where the scratch is.
    file=${BUILT##* }
    [[ $file != "$SCRATCH"/* || -e $file ]] || { /usr/bin/mkdir -p "${file%/*}" && : >"$file"; }
    echo "$BUILT" >"$dir/result" ;;
esac
STUB
  # systemctl: said, and a stop is what ends a build that hangs. No unit is
  # left running, unless $SCRATCH/left says; asked, it waits for
  # $SCRATCH/go where $SCRATCH/slow says.
  cat >"$SCRATCH/bin/systemctl" <<'STUB'
#!/bin/bash
echo "systemctl $*" >>"$CALLS"
case $1 in
  --quiet)
    [[ ! -e $SCRATCH/slow ]] || { : >"$SCRATCH/asked"; until [[ -e $SCRATCH/go ]]; do /usr/bin/sleep 0.1; done; }
    [[ -e $SCRATCH/left ]] ;;
  stop) : >"$SCRATCH/stopped" ;;
esac
STUB
  chmod +x "$SCRATCH/bin/systemd-run" "$SCRATCH/bin/systemctl"
  export COMMIT PATH="$SCRATCH/bin:$PATH"
  # The package the build leaves; the one handed back, in root's folder for
  # whoever asked: root's own runs', or account 1000's.
  BUILT_FILE=$REAL/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar
  PACKAGE=$NOVA_APPS_BUILT_DIR/root/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar
  ACCOUNT_PACKAGE=$NOVA_APPS_BUILT_DIR/1000/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar
}

teardown() {
  [[ -z ${HELPER_PID:-} ]] || kill "$HELPER_PID" 2>/dev/null || true
  teardown_scratch
}

builder() { "$REPO_ROOT/src/apps/bin/nova-apps-build" "$@"; }

# As an account asks, through pkexec, which runs it in its own process: for
# account $AS (1000 unless said), naming the process that runs pkexec, its
# parent.
as_account() { PKEXEC_UID=${AS:-1000} bash -c '"$0" "$@" --caller "$$"; exit $?' "$REPO_ROOT/src/apps/bin/nova-apps-build" "$@"; }

# The words systemd-run was given, a line each.
unit_has() { grep -qxF -- "$1" "$UNIT_WORDS"; }

@test "an account's build: a user of its own, the recipe commit it approved, its proxy alone, and the package's line" {
  local value='http://a"b$c\d`e@proxy.lan:3128'
  run --separate-stderr as_account google-chrome --commit "$COMMIT" --proxies <<EOF
https_proxy=http://user:p%40ss@proxy.lan:3128
no_proxy=localhost, .lan

ALL_PROXY=socks5h://127.0.0.1:1080
HTTP_PROXY=$value
EOF
  [ "$status" -eq 0 ]
  # What it prints is the result alone; the build's output goes to stderr.
  [ "$output" = "built google-chrome $COMMIT $ACCOUNT_PACKAGE" ]
  [[ $stderr == *"the build's output"* ]]
  # A user that exists for the build alone, in the folder only it writes,
  # with nobody's home and no device in sight, for an hour at most, its
  # arguments as they are.
  unit_has --property=DynamicUser=yes
  unit_has --property=CacheDirectory=nova-apps-build
  unit_has --property=ProtectHome=yes
  unit_has --property=PrivateDevices=yes
  unit_has --property=RuntimeMaxSec=1h
  unit_has --expand-environment=no
  unit_has --unit=nova-apps-build.service
  # nova apps install as that user, on its own folder, at that commit alone.
  grep -qF -- 'exec "$1" --here --build "$HOME/$2" --sources "$HOME/sources" --only "$2" "${@:3}"' "$UNIT_WORDS"
  unit_has --approve
  unit_has "google-chrome=$COMMIT"
  unit_has "$NOVA_BIN/nova-apps-install"
  # Its environment: its home, no question from git, and the proxy, in a
  # file of root's own that systemd reads; nothing else, and no proxy in a
  # word of the unit's, which every account can read (systemctl show).
  [ "$(grep -c '^--setenv=' "$UNIT_WORDS")" -eq 2 ]
  unit_has "--setenv=HOME=$NOVA_APPS_BUILD_DIR"
  unit_has --setenv=GIT_TERMINAL_PROMPT=0
  unit_has "--property=EnvironmentFile=$NOVA_APPS_BUILD_RUN/proxy.env"
  fails grep -q 'proxy\.lan\|127\.0\.0\.1' "$UNIT_WORDS"
  [ "$(cat "$SCRATCH/proxy-mode")" = 600 ]
  # Each as systemd reads such a file back: double-quoted, \ " ` $ escaped.
  [ "$(cat "$SCRATCH/proxy-file")" = 'https_proxy="http://user:p%40ss@proxy.lan:3128"
no_proxy="localhost, .lan"
ALL_PROXY="socks5h://127.0.0.1:1080"
HTTP_PROXY="http://a\"b\$c\\d\`e@proxy.lan:3128"' ]
  [ "$(sed -nE 's/^HTTP_PROXY="(.*)"$/\1/p' "$SCRATCH/proxy-file" | sed -E 's/\\([\\"`$])/\1/g')" = "$value" ]
  # Gone with the build.
  [ ! -e "$NOVA_APPS_BUILD_RUN/proxy.env" ]
  # The package is root's, for that account, in a folder only root opens;
  # nothing of the build user's is left.
  [ -f "$ACCOUNT_PACKAGE" ]
  [ "$(stat -c %a "$ACCOUNT_PACKAGE")" = 600 ]
  [ "$(stat -c %a "$NOVA_APPS_BUILT_DIR")" = 700 ]
  [ "$(stat -c %a "$NOVA_APPS_BUILT_DIR/1000")" = 700 ]
  [ -z "$(ls -A "$REAL")" ]
}

@test "an account names the commit it approved, and asks for a build alone: anything else is refused before anything runs" {
  local words bad
  while IFS= read -r words; do
    eval "set -- $words"
    PKEXEC_UID=1000 run builder "$@"
    [ "$status" -eq 2 ]
    [[ $output == *"Usage: nova-apps-build"* ]]
  done <<EOF
google-chrome --caller 1
google-chrome --commit $COMMIT
google-chrome --keep --commit $COMMIT --caller 1
google-chrome --wipe --caller 1
google-chrome --commit $COMMIT --wipe --caller 1
google-chrome --commit ${COMMIT:0:12} --caller 1
google-chrome --commit "$COMMIT; rm -rf /" --caller 1
google-chrome --commit $COMMIT --caller 0
google-chrome --commit $COMMIT --caller 1x
google-chrome --commit $COMMIT --caller ''
pacman --commit $COMMIT --caller 1
'google-chrome visual-studio-code-bin' --commit $COMMIT --caller 1
google-chrome --commit $COMMIT --caller 1 --proxy http_proxy=http://proxy.lan:3128
google-chrome --commit $COMMIT --caller 1 --build /tmp
EOF
  PKEXEC_UID=root run builder google-chrome --commit "$COMMIT" --caller 1
  [ "$status" -eq 2 ]
  # The proxy, on stdin: one of its names, and a printable value.
  while IFS= read -r bad; do
    run as_account google-chrome --commit "$COMMIT" --proxies <<<"$bad"
    [ "$status" -eq 2 ]
    [[ $output == *"Usage: nova-apps-build"* ]]
  done <<'EOF'
LD_PRELOAD=/tmp/x.so
BASH_ENV=/tmp/x
http_proxy https_proxy=x
http_proxy=
http_proxy
http_proxy=a	b
EOF
  run as_account google-chrome --commit "$COMMIT" --proxies < <(printf 'http_proxy=a\nExecStartPre=/bin/sh\n')
  [ "$status" -eq 2 ]
  run as_account google-chrome --commit "$COMMIT" --proxies < <(printf 'http_proxy=%s\n' "$(printf 'x%.0s' {1..2049})")
  [ "$status" -eq 2 ]
  [ ! -e "$UNIT_WORDS" ]
  [ ! -s "$CALLS" ]
  [ ! -e "$NOVA_APPS_BUILD_RUN" ]
}

@test "as an account, without root, it does nothing: it is root's, through pkexec" {
  unset NOVA_APPS_BUILD_DIR
  run builder google-chrome --commit "$COMMIT"
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-build: this runs as root"* ]]
  [ ! -s "$CALLS" ]
}

@test "the result: held, failed and unreachable as the build said; a package outside the app's folder, another app's, a link or of another commit is none" {
  local beside
  BUILT=held run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$status" -eq 1 ]
  [ "$output" = "held google-chrome" ]
  BUILT="unreachable google-chrome" run --separate-stderr builder google-chrome --commit "$COMMIT"
  [ "$output" = "unreachable google-chrome" ]
  BUILT=none run --separate-stderr builder google-chrome
  [ "$status" -eq 1 ]
  [ "$output" = "failed google-chrome" ]
  # Beside the app's folder, not in it: there by a way out of it, from the
  # real folder or through the link, in a folder whose name starts as its
  # does, or deeper in it.
  # The build's stand-in makes the file each names.
  for beside in /etc/passwd "$SCRATCH/cache/private/other" "$REAL/google-chrome/../../other" \
    "$NOVA_APPS_BUILD_DIR/google-chrome/../../other" "$REAL/google-chrome.evil" "$NOVA_APPS_BUILD_DIR/google-chrome.evil" \
    "$REAL/google-chrome/deeper"; do
    [[ $beside == /etc/passwd ]] || beside=$beside/google-chrome-142.0-1-x86_64.pkg.tar
    BUILT="built google-chrome $COMMIT $beside" run --separate-stderr builder google-chrome --commit "$COMMIT"
    [ "$status" -eq 1 ]
    [ "$output" = "failed google-chrome" ]
  done
  # Another app's package, in the app's folder; a commit other than the one
  # asked for.
  BUILT="built google-chrome $COMMIT $NOVA_APPS_BUILD_DIR/google-chrome/pacman-7.0-1-x86_64.pkg.tar" run --separate-stderr builder google-chrome --commit "$COMMIT"
  [ "$output" = "failed google-chrome" ]
  BUILT="built google-chrome ${COMMIT//0/f} $BUILT_FILE" run --separate-stderr builder google-chrome --commit "$COMMIT"
  [ "$output" = "failed google-chrome" ]
  # The package a link, the result a link or a FIFO, or the app's folder a
  # link out of the build's folder, which the build put there: none of it
  # is read.
  cat >"$SCRATCH/bin/systemd-run" <<'STUB'
#!/bin/bash
/usr/bin/mkdir -p "$NOVA_APPS_BUILD_DIR/google-chrome"
: >"$NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar"
echo "built google-chrome $COMMIT $NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar" >"$SCRATCH/elsewhere"
case $KIND in
  package) /usr/bin/rm "$NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar"
    /usr/bin/ln -s /etc/passwd "$NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar"
    /usr/bin/cp "$SCRATCH/elsewhere" "$NOVA_APPS_BUILD_DIR/google-chrome/result" ;;
  link) /usr/bin/ln -s "$SCRATCH/elsewhere" "$NOVA_APPS_BUILD_DIR/google-chrome/result" ;;
  fifo) /usr/bin/mkfifo "$NOVA_APPS_BUILD_DIR/google-chrome/result" ;;
  folder) /usr/bin/rm -rf "$NOVA_APPS_BUILD_DIR/google-chrome"; /usr/bin/ln -s "$SCRATCH" "$NOVA_APPS_BUILD_DIR/google-chrome"; /usr/bin/cp "$SCRATCH/elsewhere" "$SCRATCH/result" ;;
esac
STUB
  for KIND in package link fifo folder; do
    KIND=$KIND run --separate-stderr timeout 20 "$REPO_ROOT/src/apps/bin/nova-apps-build" google-chrome --commit "$COMMIT"
    [ "$status" -eq 1 ]
    [ "$output" = "failed google-chrome" ]
  done
}

@test "the package makepkg names under the folder's real path, as DynamicUser links it, is the same" {
  BUILT="built google-chrome $COMMIT $BUILT_FILE" run --separate-stderr builder google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  [ "$output" = "built google-chrome $COMMIT $PACKAGE" ]
}

# nova update's Stop and its watch of a silent build, and Ctrl+C, end the
# account's processes, whose signal cannot reach this, root's.
@test "its caller gone, the build is stopped within seconds" {
  HANG=1 bash -c '"$1" google-chrome --commit "$2" >/dev/null 2>&1; echo after' _ "$REPO_ROOT/src/apps/bin/nova-apps-build" "$COMMIT" &
  local caller=$! helper=''
  for _ in $(seq 100); do [[ -e $SCRATCH/hanging ]] && break; sleep 0.1; done
  [ -e "$SCRATCH/hanging" ]
  helper=$(pgrep -P "$caller")
  HELPER_PID=$helper
  kill -KILL "$caller"
  for _ in $(seq 100); do running "$helper" || break; sleep 0.1; done
  fails running "$helper"
  grep -qx 'systemctl stop nova-apps-build.service' "$CALLS"
}

@test "told to end, as its service is, it stops the build" {
  HANG=1 "$REPO_ROOT/src/apps/bin/nova-apps-build" google-chrome >"$SCRATCH/out" 2>&1 &
  HELPER_PID=$!
  for _ in $(seq 100); do [[ -e $SCRATCH/hanging ]] && break; sleep 0.1; done
  [ -e "$SCRATCH/hanging" ]
  kill -TERM "$HELPER_PID"
  for _ in $(seq 100); do running "$HELPER_PID" || break; sleep 0.1; done
  fails running "$HELPER_PID"
  grep -qx 'systemctl stop nova-apps-build.service' "$CALLS"
  [ "$(tail -n 1 "$SCRATCH/out")" = "failed google-chrome" ]
}

@test "one build at a time; one left running by a run killed outright is stopped first" {
  mkdir -p "$NOVA_APPS_BUILD_RUN"
  bash -c 'exec 9>>"$1" && flock 9 && exec sleep 30' _ "$NOVA_APPS_BUILD_RUN/lock" &
  local holder=$!
  for _ in $(seq 50); do flock -n "$NOVA_APPS_BUILD_RUN/lock" true || break; sleep 0.1; done
  run --separate-stderr builder google-chrome --commit "$COMMIT"
  kill "$holder"
  [ "$status" -eq 1 ]
  [ "$output" = "failed google-chrome" ]
  [[ $stderr == *"another build of Chrome or VS Code is running"* ]]
  [ ! -s "$CALLS" ]
  wait "$holder" || true
  touch "$SCRATCH/left"
  run --separate-stderr builder google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  [ "$(paste -sd' ' "$CALLS")" = "systemctl --quiet is-active nova-apps-build.service systemctl stop nova-apps-build.service systemd-run" ]
}

# nova-browser-install, between its tries.
@test "--keep keeps the downloads, and hands back a package an earlier build of root's made; --wipe empties root's folder for the app and the build's" {
  run --separate-stderr builder google-chrome --keep
  [ "$status" -eq 0 ]
  [ "$output" = "built google-chrome $COMMIT $PACKAGE" ]
  [ "$(ls -A "$REAL")" = sources ]
  [ -f "$REAL/sources/google-chrome-stable_142.0-1_amd64.deb" ]
  : >"$CALLS"
  run --separate-stderr builder google-chrome --keep
  [ "$status" -eq 0 ]
  [ "$output" = "built google-chrome $COMMIT $PACKAGE" ]
  [ ! -s "$CALLS" ]
  # An account's build makes its own, and the downloads go after it; root's
  # package stays.
  run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  grep -qx systemd-run "$CALLS"
  [ -z "$(ls -A "$REAL")" ]
  [ -f "$PACKAGE" ]
  [ -f "$ACCOUNT_PACKAGE" ]
  run builder google-chrome --wipe
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_APPS_BUILT_DIR/root/google-chrome" ]
  [ -z "$(ls -A "$REAL")" ]
  [ -f "$ACCOUNT_PACKAGE" ]
}

# The review of the build user (review192): every build is the same user's,
# which owned every app's folder and its home, and a recipe is a script it
# runs. A build of the other app, or one any account at the computer asked
# for, of a recipe pushed to the AUR with harm in mind, could plant a
# package and its line, which nova-browser-install's --keep then installed
# as root with no password; or change the one another account's root step
# was about to take.
@test "--keep hands back only a package root's own build made: one a build left in the build user's folder is never taken" {
  local planted=$REAL/google-chrome/google-chrome-999.0-1-x86_64.pkg.tar
  mkdir -p "$REAL/google-chrome"
  echo planted >"$planted"
  echo "built google-chrome ${COMMIT//0/f} $planted" >"$REAL/google-chrome/result"
  run --separate-stderr builder google-chrome --keep
  [ "$status" -eq 0 ]
  [ "$output" = "built google-chrome $COMMIT $PACKAGE" ]
  grep -qx systemd-run "$CALLS"
  [ ! -e "$planted" ]
  # Nor one in another account's folder: root's alone.
  rm -r "$NOVA_APPS_BUILT_DIR/root"
  run --separate-stderr as_account google-chrome --commit "$COMMIT"
  : >"$CALLS"
  run --separate-stderr builder google-chrome --keep
  grep -qx systemd-run "$CALLS"
}

@test "a build for one account leaves the package another's build made as it was" {
  MARK=ada AS=1001 run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  local ada=$NOVA_APPS_BUILT_DIR/1001/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar
  [ "$output" = "built google-chrome $COMMIT $ada" ]
  MARK=bob AS=1002 run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  [ "$output" = "built google-chrome $COMMIT $NOVA_APPS_BUILT_DIR/1002/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar" ]
  [ "$(cat "$ada")" = ada ]
  [ "$(cat "$NOVA_APPS_BUILT_DIR/1002/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar")" = bob ]
  # The same account's next build replaces its own.
  MARK=ada2 AS=1001 run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$(cat "$ada")" = ada2 ]
}

@test "each build begins and ends with the build user's folder empty: its home, what it remembers, another app's leftovers" {
  mkdir -p "$REAL/.local/state/nova/aur" "$REAL/visual-studio-code-bin"
  echo "google-chrome $COMMIT" >"$REAL/.local/state/nova/aur/google-chrome"
  : >"$REAL/visual-studio-code-bin/visual-studio-code-bin-1.142.0-1-x86_64.pkg.tar"
  run --separate-stderr as_account google-chrome --commit "$COMMIT"
  [ "$status" -eq 0 ]
  [ ! -s "$SCRATCH/found" ]
  [ -z "$(ls -A "$REAL")" ]
}

# review192: the lock was a file in /run anyone could open, and so hold
# for ever with flock: no build again, and Chrome's after an offline install
# given up after its five tries.
@test "the lock, and the proxy's file, are root's alone" {
  umask 022
  run --separate-stderr as_account google-chrome --commit "$COMMIT" --proxies <<<"https_proxy=http://proxy.lan:3128"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$NOVA_APPS_BUILD_RUN")" = 700 ]
  [ "$(stat -c %a "$NOVA_APPS_BUILD_RUN/lock")" = 600 ]
  [ "$(cat "$SCRATCH/proxy-mode")" = 600 ]
  # A folder there before, as another's, is made root's alone.
  chmod 755 "$NOVA_APPS_BUILD_RUN"
  run --separate-stderr builder google-chrome
  [ "$(stat -c %a "$NOVA_APPS_BUILD_RUN")" = 700 ]
}

# review192: the caller was read as the process this began under. One that
# ended while pkexec asked polkit (nova update's Stop, Ctrl+C) left this to
# systemd's user manager, which it then took for its caller: the build ran
# its hour, holding the lock.
@test "a caller gone before this began has nothing built; nor has one that is not its parent" {
  local other
  run --separate-stderr env PKEXEC_UID=1000 bash -c '"$0" "$@"; exit $?' "$REPO_ROOT/src/apps/bin/nova-apps-build" google-chrome --commit "$COMMIT" --caller 999999999
  [ "$status" -eq 1 ]
  [ "$output" = "failed google-chrome" ]
  [[ $stderr == *"the build's caller is gone: nothing is built"* ]]
  sleep 30 &
  other=$!
  run --separate-stderr env PKEXEC_UID=1000 bash -c '"$0" "$@"; exit $?' "$REPO_ROOT/src/apps/bin/nova-apps-build" google-chrome --commit "$COMMIT" --caller "$other"
  kill "$other"
  [ "$status" -eq 1 ]
  [ "$output" = "failed google-chrome" ]
  [ ! -s "$CALLS" ]
  [ ! -e "$NOVA_APPS_BUILD_RUN" ]
}

# review192: a TERM between the trap and systemd-run was let pass, and the
# build began anyway.
@test "told to end before the build began, it begins none" {
  touch "$SCRATCH/slow"
  "$REPO_ROOT/src/apps/bin/nova-apps-build" google-chrome >"$SCRATCH/out" 2>&1 &
  HELPER_PID=$!
  for _ in $(seq 100); do [[ -e $SCRATCH/asked ]] && break; sleep 0.1; done
  [ -e "$SCRATCH/asked" ]
  kill -TERM "$HELPER_PID"
  touch "$SCRATCH/go"
  local status=0
  wait "$HELPER_PID" || status=$?
  [ "$status" -eq 1 ]
  [ "$(tail -n 1 "$SCRATCH/out")" = "failed google-chrome" ]
  fails grep -qx systemd-run "$CALLS"
}

@test "the person at the computer has one built without a password; anyone else is asked for an administrator's" {
  local policy=$REPO_ROOT/src/apps/polkit/org.nova.apps-build.policy
  grep -qx '      <allow_active>yes</allow_active>' "$policy"
  grep -qx '      <allow_inactive>auth_admin</allow_inactive>' "$policy"
  grep -qx '      <allow_any>auth_admin</allow_any>' "$policy"
  grep -qF '<annotate key="org.freedesktop.policykit.exec.path">/usr/lib/nova/nova-apps-build</annotate>' "$policy"
  # The account's half asks pkexec for that path, and nova-browser-install
  # runs it too.
  grep -qx 'BUILDER=${NOVA_APPS_BUILD:-/usr/lib/nova/nova-apps-build}' "$REPO_ROOT/src/cli/bin/nova-apps-install"
  grep -qx 'BUILDER=${NOVA_APPS_BUILD:-/usr/lib/nova/nova-apps-build}' "$REPO_ROOT/data/browser/nova-browser-install"
  grep -q 'install -Dm755 $(APPS_SRC)/bin/nova-apps-build $(DESTDIR)$(NOVA_LIB)/nova-apps-build' "$REPO_ROOT/src/apps/install.mk"
}

# What a build leaves, and the package after it went in, until the next
# build for the account and app: systemd-tmpfiles takes what is left a day
# after it last changed.
@test "what a build leaves goes a day after it last changed, the folders themselves as they were made; nova-browser-install's old folder and its link at boot" {
  command -v systemd-tmpfiles >/dev/null || needs systemd-tmpfiles
  local conf=$REPO_ROOT/data/systemd/tmpfiles.d/nova.conf root=$SCRATCH/root folder built
  folder=$(sed -nE 's|^BUILD=\$\{NOVA_APPS_BUILD_DIR:-/var/cache/([a-z-]+)\}$|\1|p' "$REPO_ROOT/src/apps/bin/nova-apps-build")
  built=$(sed -nE 's|^OUT=\$\{NOVA_APPS_BUILT_DIR:-(/var/cache/[a-z-]+)\}$|\1|p' "$REPO_ROOT/src/apps/bin/nova-apps-build")
  [ "$folder" = nova-apps-build ]
  [ "$built" = /var/cache/nova-apps-built ]
  grep -qx "e /var/cache/private/$folder - - - 1d" "$conf"
  grep -qx "d $built 0700 root root 1d" "$conf"
  mkdir -p "$root/var/cache/private/$folder/sources" "$root/var/cache/private/nova-browser-build/out" "$root$built/1000/google-chrome"
  ln -s private/nova-browser-build "$root/var/cache/nova-browser-build"
  chmod 700 "$root/var/cache/private" "$root$built" "$root$built/1000"
  chmod 750 "$root/var/cache/private/$folder"
  : >"$root/var/cache/private/$folder/sources/google-chrome-stable_142.0-1_amd64.deb"
  : >"$root$built/1000/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar"
  # A day is a second here: a file's change time cannot be set back.
  grep -E "^(e /var/cache/private/$folder|d $built) " "$conf" | sed 's/1d$/1s/' >"$SCRATCH/now.conf"
  systemd-tmpfiles --clean --root="$root" "$conf"
  [ -f "$root/var/cache/private/$folder/sources/google-chrome-stable_142.0-1_amd64.deb" ]
  [ -f "$root$built/1000/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar" ]
  sleep 2
  systemd-tmpfiles --clean --root="$root" "$SCRATCH/now.conf"
  [ -z "$(ls -A "$root/var/cache/private/$folder")" ]
  [ "$(stat -c %a "$root/var/cache/private/$folder")" = 750 ]
  [ ! -e "$root$built/1000/google-chrome/google-chrome-142.0-1-x86_64.pkg.tar" ]
  [ -d "$root$built" ]
  systemd-tmpfiles --remove --root="$root" "$conf"
  [ -d "$root/var/cache/private/nova-browser-build" ]
  [ -L "$root/var/cache/nova-browser-build" ]
  systemd-tmpfiles --boot --remove --root="$root" "$conf"
  [ ! -e "$root/var/cache/private/nova-browser-build" ]
  [ ! -L "$root/var/cache/nova-browser-build" ]
}
