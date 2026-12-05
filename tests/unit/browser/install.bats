#!/usr/bin/env bats
# nova-browser-install: Chrome, once online, after an install that could not
# build it. Every command it runs is a stub, but nova-apps-build, which builds
# as a user of its own (tests/unit/apps/build.bats), with its seams: its
# systemd-run is told what to have built.

load ../test_helper

COMMIT=0123456789abcdef0123456789abcdef01234567

setup() {
  setup_scratch
  export NOVA_BROWSER_PENDING="$SCRATCH/var/lib/nova/browser-pending"
  export NOVA_APPS_BUILD=$REPO_ROOT/src/apps/bin/nova-apps-build NOVA_APPS_BUILD_DIR="$SCRATCH/cache/nova-apps-build"
  export NOVA_APPS_BUILT_DIR=$SCRATCH/cache/nova-apps-built NOVA_APPS_BUILD_RUN=$SCRATCH/run/nova-apps-build
  export NOVA_UPDATE_LOCK="$SCRATCH/run/nova-update.lock" NOVA_LOCK_WAIT=1
  export NOVA_BIN="$SCRATCH/lib" CALLS="$SCRATCH/calls" NOVA_FLATPAK="$SCRATCH/flatpak"
  TRIES=$SCRATCH/var/lib/nova/browser-tries FAILED=$SCRATCH/var/lib/nova/browser-failed
  mkdir -p "${NOVA_BROWSER_PENDING%/*}" "$NOVA_BIN" "$SCRATCH/bin" "$SCRATCH/run"
  # The build's folder as systemd makes a DynamicUser's CacheDirectory: a
  # link into private/, which makepkg resolves (pwd -P), so that the result
  # names the package under the real folder.
  REAL_BUILD=$SCRATCH/cache/private/nova-apps-build
  mkdir -p "$REAL_BUILD"
  ln -s private/nova-apps-build "$NOVA_APPS_BUILD_DIR"
  : >"$CALLS"
  echo ada >"$NOVA_BROWSER_PENDING"
  # Each stub notes how it was run.
  note() { printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-}" >"$3"; chmod +x "$3"; }
  note pacman 'exit 1' "$SCRATCH/bin/pacman"
  note curl '' "$SCRATCH/bin/curl"
  note getent '[[ $2 == ada ]] && echo "ada:x:1000:1000:Ada:/home/ada:/bin/bash"' "$SCRATCH/bin/getent"
  # As the account: its Flatpak exports are read through it, here as the
  # test's own account.
  note setpriv 'while (($#)) && [[ $1 != -- ]]; do shift; done; shift; [[ ${1:-} != find ]] || exec "$@"' "$SCRATCH/bin/setpriv"
  # No build left running by an earlier one (is-active).
  note systemctl '[[ $1 != --quiet ]]' "$SCRATCH/bin/systemctl"
  # NetworkManager: a connection that is not metered.
  note busctl 'echo "u 4"' "$SCRATCH/bin/busctl"
  note nova-update-apply '' "$NOVA_BIN/nova-update-apply"
  note nova-apps-install '' "$NOVA_BIN/nova-apps-install"
  note nova-default-browser '' "$NOVA_BIN/nova-default-browser"
  # The build: what systemd-run is asked, a download, and a package with its
  # result line.
  note systemd-run 'mkdir -p "$NOVA_APPS_BUILD_DIR/google-chrome" "$NOVA_APPS_BUILD_DIR/sources"
: >"$NOVA_APPS_BUILD_DIR/sources/google-chrome-stable_1-1_amd64.deb"
[[ -z ${BUILT:-} ]] || { : >"$NOVA_APPS_BUILD_DIR/google-chrome/google-chrome-1-1-x86_64.pkg.tar"; echo "$BUILT" >"$NOVA_APPS_BUILD_DIR/google-chrome/result"; }' \
    "$SCRATCH/bin/systemd-run"
  export PATH="$SCRATCH/bin:$PATH"
  # The package as the build lists it, and as it is handed back: moved into
  # root's own folder for root's own runs.
  BUILT_FILE=$REAL_BUILD/google-chrome/google-chrome-1-1-x86_64.pkg.tar
  PACKAGE=$NOVA_APPS_BUILT_DIR/root/google-chrome/google-chrome-1-1-x86_64.pkg.tar
  export BUILT="built google-chrome $COMMIT $BUILT_FILE"
}

teardown() { teardown_scratch; }

installer() { "$REPO_ROOT/data/browser/nova-browser-install"; }

# The wait after the last failed try is over.
later() {
  local count
  read -r count _ <"$TRIES"
  echo "$count 0" >"$TRIES"
  : >"$CALLS"
}

# Done: no more tries, the build's folder and root's for Chrome empty, and
# the timer stopped.
finished() {
  [ ! -e "$TRIES" ]
  [ -z "$(ls -A "$NOVA_APPS_BUILD_DIR")" ]
  [ ! -e "$NOVA_APPS_BUILT_DIR/root/google-chrome" ]
  grep -qx 'systemctl --no-block stop nova-browser-install.timer' "$CALLS"
}

@test "without the installer's file, nothing at all" {
  rm "$NOVA_BROWSER_PENDING"
  run installer
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

@test "offline, it ends at once, keeps the file for the next run, and counts no failure" {
  note curl 'exit 6' "$SCRATCH/bin/curl"
  run installer
  [ "$status" -eq 0 ]
  # Nothing in the journal every few minutes, no tries file or not.
  [ -z "$output" ]
  [ -e "$NOVA_BROWSER_PENDING" ]
  [ ! -e "$TRIES" ]
  fails grep -q 'systemd-run\|nova-update-apply\|systemctl' "$CALLS"
}

@test "on a metered connection, or one NetworkManager guesses is, it waits for another" {
  local metered
  for metered in 1 3; do
    note busctl "echo 'u $metered'" "$SCRATCH/bin/busctl"
    run installer
    [ "$status" -eq 0 ]
    [[ $output == *"the connection is metered"* ]]
    [ -e "$NOVA_BROWSER_PENDING" ]
    [ ! -e "$TRIES" ]
    fails grep -q 'curl\|systemd-run' "$CALLS"
  done
  # A guess of no is no.
  note busctl "echo 'u 4'" "$SCRATCH/bin/busctl"
  run installer
  [ "$status" -eq 0 ]
  grep -q 'nova-update-apply' "$CALLS"
}

@test "Chrome already in: the file goes, nothing is built, and the timer stops" {
  note pacman 'exit 0' "$SCRATCH/bin/pacman"
  mkdir -p "$REAL_BUILD/google-chrome"
  touch "$REAL_BUILD/google-chrome/left"
  run installer
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  fails grep -q 'systemd-run' "$CALLS"
  finished
}

@test "another browser went in since the install: the file goes, and Chrome is not added" {
  note nova-default-browser 'echo firefox' "$NOVA_BIN/nova-default-browser"
  run installer
  [ "$status" -eq 0 ]
  [[ $output == *"a browser went in since the install (firefox)"* ]]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  [ ! -e "$FAILED" ]
  fails grep -q 'systemd-run\|curl' "$CALLS"
  finished
}

# A browser from Flathub, the system's or the account's, is one too: Chrome
# beside a Flatpak Firefox would be a second browser nobody asked for.
@test "a Flatpak browser went in since: the file goes too, and no other Flatpak app counts" {
  local apps=$NOVA_FLATPAK/exports/share/applications mine=$SCRATCH/home/ada/.local/share/flatpak/exports/share/applications
  note getent "[[ \$2 == ada ]] && echo 'ada:x:1000:1000:Ada:$SCRATCH/home/ada:/bin/bash'" "$SCRATCH/bin/getent"
  mkdir -p "$apps" "$mine"
  printf '[Desktop Entry]\nName=Text\nMimeType=text/plain;x-scheme-handler/mailto;\n' >"$apps/org.example.Text.desktop"
  # An app that opens no web link is none.
  run installer
  [ "$status" -eq 0 ]
  grep -q 'systemd-run' "$CALLS"
  [[ $output == *"Chrome is installed"* ]]
  local entry
  for entry in "$apps/org.mozilla.firefox.desktop" "$mine/io.gitlab.librewolf-community.desktop"; do
    rm -rf "$apps"/*firefox* "$mine"/*
    echo ada >"$NOVA_BROWSER_PENDING"
    : >"$CALLS"
    printf '[Desktop Entry]\nName=Web\nMimeType=text/html;x-scheme-handler/http;x-scheme-handler/https\n' >"$entry"
    run installer
    [ "$status" -eq 0 ]
    [[ $output == *"a browser went in since the install ($(basename "$entry" .desktop))"* ]]
    [ ! -e "$NOVA_BROWSER_PENDING" ]
    fails grep -q 'systemd-run\|curl' "$CALLS"
  done
}

# The security sweep of 2026-12-04: root read the account's Flatpak exports
# itself, following links, under no time limit, so a FIFO planted there hung
# the root job for good, and a link to a device had root open it. They are
# read as the account, files only, and within 20 seconds.
@test "the account's Flatpak exports are read as the account, and a FIFO or a link to one there hangs nothing" {
  local mine=$SCRATCH/home/ada/.local/share/flatpak/exports/share/applications
  note getent "[[ \$2 == ada ]] && echo 'ada:x:1000:1000:Ada:$SCRATCH/home/ada:/bin/bash'" "$SCRATCH/bin/getent"
  mkdir -p "$mine" "$SCRATCH/home/ada/app"
  mkfifo "$mine/org.example.Fifo.desktop" "$SCRATCH/home/ada/app/fifo"
  ln -s "$SCRATCH/home/ada/app/fifo" "$mine/org.example.Linked.desktop"
  ln -s /dev/zero "$mine/org.example.Zero.desktop"
  # A browser exported as Flatpak does it: a link into the app's folder.
  printf '[Desktop Entry]\nName=Web\nMimeType=x-scheme-handler/https\n' >"$SCRATCH/home/ada/app/web.desktop"
  ln -s "$SCRATCH/home/ada/app/web.desktop" "$mine/org.example.Web.desktop"
  run timeout 60 "$REPO_ROOT/data/browser/nova-browser-install"
  [ "$status" -eq 0 ]
  [[ $output == *"a browser went in since the install (org.example.Web)"* ]]
  grep -qxF -- "setpriv --reuid=1000 --regid=1000 --clear-groups --no-new-privs -- find $mine -maxdepth 1 -name *.desktop -xtype f -exec grep -lsD skip -E ^MimeType=(.*;)?x-scheme-handler/https(;|\$) -- {} +" "$CALLS"
}

# The recheck of 2026-12-05: the recipe's commit is remembered as the
# account, in a file of the account's, which it could make a FIFO: writing
# it held this root service for hours.
@test "remembering the commit for the account waits for nothing the account put in the way" {
  local state=$SCRATCH/home/ada/.local/state/nova/aur
  note getent "[[ \$2 == ada ]] && echo 'ada:x:1000:1000:Ada:$SCRATCH/home/ada:/bin/bash'" "$SCRATCH/bin/getent"
  note setpriv 'while (($#)) && [[ $1 != -- ]]; do shift; done; shift; exec "$@"' "$SCRATCH/bin/setpriv"
  note nova-apps-install "exec \"$REPO_ROOT/src/cli/bin/nova-apps-install\" \"\$@\"" "$NOVA_BIN/nova-apps-install"
  mkdir -p "$state"
  mkfifo "$state/google-chrome"
  run timeout 30 "$REPO_ROOT/data/browser/nova-browser-install"
  [ "$status" -eq 0 ]
  [[ $output == *"Chrome is installed"* && $output != *"was not remembered"* ]]
  [ -f "$state/google-chrome" ]
  [ "$(cat "$state/google-chrome")" = "$COMMIT" ]
  [ "$(ls -A "$state")" = google-chrome ]
  # One that never ends is stopped once its time is up.
  echo ada >"$NOVA_BROWSER_PENDING"
  note nova-apps-install 'exec sleep 300' "$NOVA_BIN/nova-apps-install"
  SECONDS=0
  NOVA_BROWSER_RECORD_WAIT=1 run timeout 30 "$REPO_ROOT/data/browser/nova-browser-install"
  [ "$status" -eq 0 ]
  [[ $output == *"Chrome is in, but its recipe's commit was not remembered for ada"* ]]
  ((SECONDS < 15))
}

# W4 of the review of 2026-12-04: what ran as the account went through
# runuser, a PAM session for it (pam_systemd, a "session opened" in the
# journal) every few minutes while Chrome waited, offline too. setpriv
# opens none: the account's uid and group, no other group, and no new
# privilege.
@test "what runs as the account opens no PAM session for it, offline or online" {
  local mine=$SCRATCH/home/ada/.local/share/flatpak/exports/share/applications
  note getent "[[ \$2 == ada ]] && echo 'ada:x:1001:1002:Ada:$SCRATCH/home/ada:/bin/bash'" "$SCRATCH/bin/getent"
  mkdir -p "$mine"
  local tool
  for tool in runuser su sudo; do note "$tool" 'exit 1' "$SCRATCH/bin/$tool"; done
  # Offline: the exports are read as the account all the same.
  note curl 'exit 6' "$SCRATCH/bin/curl"
  run installer
  [ "$status" -eq 0 ]
  grep -q "^setpriv --reuid=1001 --regid=1002 --clear-groups --no-new-privs -- find $mine " "$CALLS"
  # Online: built, installed, and remembered for the account.
  note curl '' "$SCRATCH/bin/curl"
  : >"$CALLS"
  run installer
  [ "$status" -eq 0 ]
  grep -q "^setpriv --reuid=1001 --regid=1002 --clear-groups --no-new-privs -- env -u XDG_STATE_HOME HOME=$SCRATCH/home/ada $NOVA_BIN/nova-apps-install --record google-chrome $COMMIT\$" "$CALLS"
  [[ $output != *"was not remembered"* ]]
  fails grep -qE '^(runuser|su|sudo) ' "$CALLS"
}

@test "online: built by a user of its own, installed as an update's packages are, remembered for the account, and the file goes" {
  run installer
  [ "$status" -eq 0 ]
  # A user that exists for the build alone, in a folder of its own, for an
  # hour at most, its downloads in that folder.
  grep -q -- '--property=DynamicUser=yes' "$CALLS"
  grep -q -- '--property=CacheDirectory=nova-apps-build' "$CALLS"
  grep -q -- '--property=RuntimeMaxSec=1h' "$CALLS"
  # Nobody's home, and no device, for the build.
  grep -q -- '--property=ProtectHome=yes' "$CALLS"
  grep -q -- '--property=PrivateDevices=yes' "$CALLS"
  grep -q -- "--setenv=HOME=$NOVA_APPS_BUILD_DIR" "$CALLS"
  grep -qF -- '--here --build "$HOME/$2" --sources "$HOME/sources" --only "$2"' "$CALLS"
  grep -q -- "$NOVA_BIN/nova-apps-install google-chrome" "$CALLS"
  grep -qx "nova-update-apply --packages-only --package $PACKAGE" "$CALLS"
  grep -qx -- "setpriv --reuid=1000 --regid=1000 --clear-groups --no-new-privs -- env -u XDG_STATE_HOME HOME=/home/ada $NOVA_BIN/nova-apps-install --record google-chrome $COMMIT" "$CALLS"
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  [[ $output == *"Chrome is installed"* ]]
  # The downloads and the package go once it is in.
  finished
}

@test "the package makepkg names under the folder's real path, as DynamicUser links it, goes in" {
  [ -L "$NOVA_APPS_BUILD_DIR" ]
  run installer
  [ "$status" -eq 0 ]
  grep -qx "nova-update-apply --packages-only --package $PACKAGE" "$CALLS"
  [ ! -e "$TRIES" ]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  # Kept from a try before, it goes in too, unbuilt.
  echo ada >"$NOVA_BROWSER_PENDING"
  mkdir -p "${PACKAGE%/*}"
  : >"$PACKAGE"
  echo "built google-chrome $COMMIT $PACKAGE" >"${PACKAGE%/*}/result"
  : >"$CALLS"
  run installer
  [ "$status" -eq 0 ]
  fails grep -q 'systemd-run' "$CALLS"
  grep -qx "nova-update-apply --packages-only --package $PACKAGE" "$CALLS"
}

@test "a failed build keeps the downloads, and the next try waits 3 minutes, then 15, then an hour" {
  BUILT='' run installer
  [ "$status" -eq 1 ]
  [[ $output == *"Chrome did not build; it is tried again in 3 minutes"* ]]
  [ -e "$NOVA_BROWSER_PENDING" ]
  [ -e "$NOVA_APPS_BUILD_DIR/sources/google-chrome-stable_1-1_amd64.deb" ]
  fails grep -q 'nova-update-apply\|nova-browser-install.timer' "$CALLS"
  [ "$(cut -d' ' -f1 "$TRIES")" = 1 ]
  # A run before the wait is over ends at once.
  : >"$CALLS"
  run installer
  [ "$status" -eq 0 ]
  fails grep -q 'curl\|systemd-run' "$CALLS"
  later
  BUILT='' run installer
  [[ $output == *"it is tried again in 15 minutes"* ]]
  later
  BUILT='' run installer
  [[ $output == *"it is tried again in 60 minutes"* ]]
  [ "$(cut -d' ' -f1 "$TRIES")" = 3 ]
}

@test "the fifth failure gives up: the file becomes browser-failed, for the welcome and the App Center to offer Chrome again" {
  local try
  BUILT='' run installer
  for try in 2 3 4; do
    later
    BUILT='' run installer
    [ -e "$NOVA_BROWSER_PENDING" ]
  done
  later
  BUILT='' run installer
  [ "$status" -eq 1 ]
  [[ $output == *"Chrome did not build, 5 times; Chrome is no longer tried here"* ]]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  [ "$(cat "$FAILED")" = ada ]
  finished
}

@test "a recipe changed beyond the release's, held, counts as a failed try" {
  BUILT='held google-chrome' run installer
  [ "$status" -eq 1 ]
  [[ $output == *"changed more than the version since this Nova release checked it"* ]]
  [ "$(cut -d' ' -f1 "$TRIES")" = 1 ]
}

@test "an AUR that does not answer is no failure" {
  BUILT='unreachable google-chrome' run installer
  [ "$status" -eq 0 ]
  [ ! -e "$TRIES" ]
  [ -e "$NOVA_BROWSER_PENDING" ]
}

@test "a package that built but did not go in is kept, and the next try installs it without building" {
  note nova-update-apply 'exit 1' "$NOVA_BIN/nova-update-apply"
  run installer
  [ "$status" -eq 1 ]
  [[ $output == *"Chrome built, but did not go in; it is tried again in 3 minutes"* ]]
  [ -e "$NOVA_BROWSER_PENDING" ]
  [ -e "$PACKAGE" ]
  fails grep -q 'setpriv .*--record' "$CALLS"
  later
  note nova-update-apply '' "$NOVA_BIN/nova-update-apply"
  run installer
  [ "$status" -eq 0 ]
  fails grep -q 'systemd-run' "$CALLS"
  grep -qx "nova-update-apply --packages-only --package $PACKAGE" "$CALLS"
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  finished
}

@test "while an update holds its lock, the package waits for a later run, and no failure is counted" {
  local held
  exec {held}<>"$NOVA_UPDATE_LOCK"
  flock "$held"
  run installer
  exec {held}>&-
  [ "$status" -eq 0 ]
  [[ $output == *"a Nova update is running: Chrome, built, goes in on a later run"* ]]
  fails grep -q 'nova-update-apply' "$CALLS"
  [ ! -e "$TRIES" ]
  [ -e "$PACKAGE" ]
  : >"$CALLS"
  run installer
  [ "$status" -eq 0 ]
  fails grep -q 'systemd-run' "$CALLS"
  [ ! -e "$NOVA_BROWSER_PENDING" ]
}

@test "a result that names a file outside the build's folder is not installed" {
  BUILT="built google-chrome $COMMIT /etc/passwd" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  later
  BUILT="built google-chrome $COMMIT $NOVA_APPS_BUILD_DIR/google-chrome/../../../etc/passwd" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  later
  # Beside the app's folder, not in it (nova-apps-build checks the rest:
  # tests/unit/apps/build.bats).
  mkdir -p "$SCRATCH/cache/private/other"
  : >"$SCRATCH/cache/private/other/google-chrome-1-1-x86_64.pkg.tar"
  BUILT="built google-chrome $COMMIT $SCRATCH/cache/private/other/google-chrome-1-1-x86_64.pkg.tar" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  later
  BUILT="built google-chrome not-a-commit $BUILT_FILE" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  [ -e "$NOVA_BROWSER_PENDING" ]
}

@test "a file that names no account is given up on: the App Center has Chrome" {
  echo 'Ada; rm -rf /' >"$NOVA_BROWSER_PENDING"
  run installer
  [ "$status" -eq 1 ]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  [ -e "$FAILED" ]
  fails grep -q 'systemd-run' "$CALLS"
  echo nobody-here >"$NOVA_BROWSER_PENDING"
  run installer
  [ "$status" -eq 1 ]
  fails grep -q 'systemd-run' "$CALLS"
}

# The units run it as installed, only while the installer's file is there,
# and the timer is on in every Nova.
@test "the timer and its service: on, and inert without the installer's file" {
  local service=$REPO_ROOT/data/browser/nova-browser-install.service timer=$REPO_ROOT/data/browser/nova-browser-install.timer
  local file
  file=$(sed -n 's/^PENDING=\${NOVA_BROWSER_PENDING:-\(.*\)}$/\1/p' "$REPO_ROOT/data/browser/nova-browser-install")
  [ "$file" = /var/lib/nova/browser-pending ]
  grep -qx "ConditionPathExists=$file" "$service"
  grep -qx "ConditionPathExists=$file" "$timer"
  grep -qx 'ExecStart=/usr/lib/nova/nova-browser-install' "$service"
  # The build's hour, the half hour for the lock and the install's time, and
  # never longer: a step that hangs ends with the try.
  grep -qx 'TimeoutStartSec=3h' "$service"
  grep -q 'install -Dm755 data/browser/nova-browser-install $(DESTDIR)$(NOVA_LIB)/nova-browser-install' "$REPO_ROOT/data/browser/install.mk"
  grep -q 'timers.target.wants/nova-browser-install.timer' "$REPO_ROOT/data/browser/install.mk"
  # The installer writes the same file, and Settings reads it.
  grep -q 'var/lib/nova/browser-pending' "$REPO_ROOT/installer/setup.bash"
  grep -q "NOVA_BROWSER_PENDING:-$file}" "$REPO_ROOT/src/cli/bin/nova-settings"
}
