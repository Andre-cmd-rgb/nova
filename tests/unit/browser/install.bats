#!/usr/bin/env bats
# nova-browser-install: Chrome, once online, after an install that could not
# build it. Every command it runs is a stub; the build's is told what to have
# built.

load ../test_helper

COMMIT=0123456789abcdef0123456789abcdef01234567

setup() {
  setup_scratch
  export NOVA_BROWSER_PENDING="$SCRATCH/var/lib/nova/browser-pending"
  export NOVA_BROWSER_BUILD="$SCRATCH/cache/nova-browser-build"
  export NOVA_BIN="$SCRATCH/lib" CALLS="$SCRATCH/calls"
  mkdir -p "${NOVA_BROWSER_PENDING%/*}" "$NOVA_BROWSER_BUILD" "$NOVA_BIN" "$SCRATCH/bin"
  : >"$CALLS"
  echo ada >"$NOVA_BROWSER_PENDING"
  # Each stub notes how it was run.
  note() { printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-}" >"$3"; chmod +x "$3"; }
  note pacman 'exit 1' "$SCRATCH/bin/pacman"
  note curl '' "$SCRATCH/bin/curl"
  note getent '[[ $2 == ada ]] && echo "ada:x:1000:1000:Ada:/home/ada:/bin/bash"' "$SCRATCH/bin/getent"
  note runuser '' "$SCRATCH/bin/runuser"
  note nova-update-apply '' "$NOVA_BIN/nova-update-apply"
  note nova-apps-install '' "$NOVA_BIN/nova-apps-install"
  # The build: what systemd-run is asked, and a package with its result line.
  note systemd-run 'mkdir -p "$NOVA_BROWSER_BUILD/out"; [[ -z ${BUILT:-} ]] || { : >"$NOVA_BROWSER_BUILD/out/google-chrome-1-1-x86_64.pkg.tar"; echo "$BUILT" >"$NOVA_BROWSER_BUILD/out/result"; }' "$SCRATCH/bin/systemd-run"
  export PATH="$SCRATCH/bin:$PATH"
  export BUILT="built google-chrome $COMMIT $NOVA_BROWSER_BUILD/out/google-chrome-1-1-x86_64.pkg.tar"
}

teardown() { teardown_scratch; }

installer() { "$REPO_ROOT/data/browser/nova-browser-install"; }

@test "without the installer's file, nothing at all" {
  rm "$NOVA_BROWSER_PENDING"
  run installer
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

@test "offline, it ends at once and keeps the file for the next run" {
  note curl 'exit 6' "$SCRATCH/bin/curl"
  run installer
  [ "$status" -eq 0 ]
  [ -e "$NOVA_BROWSER_PENDING" ]
  fails grep -q 'systemd-run\|nova-update-apply' "$CALLS"
}

@test "Chrome already in: the file goes, and nothing is built" {
  note pacman 'exit 0' "$SCRATCH/bin/pacman"
  run installer
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  fails grep -q 'systemd-run' "$CALLS"
}

@test "online: built by a user of its own, installed as an update's packages are, remembered for the account, and the file goes" {
  run installer
  [ "$status" -eq 0 ]
  # A user that exists for the build alone, in a folder of its own.
  grep -q -- '--property=DynamicUser=yes' "$CALLS"
  grep -q -- '--property=CacheDirectory=nova-browser-build' "$CALLS"
  grep -q -- "--setenv=HOME=$NOVA_BROWSER_BUILD" "$CALLS"
  grep -q -- "$NOVA_BIN/nova-apps-install google-chrome" "$CALLS"
  grep -qx "nova-update-apply --packages-only --package $NOVA_BROWSER_BUILD/out/google-chrome-1-1-x86_64.pkg.tar" "$CALLS"
  grep -qx "runuser -u ada -- env -u XDG_STATE_HOME HOME=/home/ada $NOVA_BIN/nova-apps-install --record google-chrome $COMMIT" "$CALLS"
  [ ! -e "$NOVA_BROWSER_PENDING" ]
  # The package is thrown away once in.
  [ ! -e "$NOVA_BROWSER_BUILD/out" ]
  [[ $output == *"Chrome is installed"* ]]
}

@test "a build that fails, or an install that does, keeps the file for the next run" {
  BUILT='' run installer
  [ "$status" -eq 1 ]
  [ -e "$NOVA_BROWSER_PENDING" ]
  fails grep -q 'nova-update-apply' "$CALLS"
  [[ $output == *"Chrome did not build"* ]]
  note nova-update-apply 'exit 1' "$NOVA_BIN/nova-update-apply"
  run installer
  [ "$status" -eq 1 ]
  [ -e "$NOVA_BROWSER_PENDING" ]
  fails grep -q 'runuser' "$CALLS"
  [[ $output == *"did not go in"* ]]
}

@test "a result that names a file outside the build's folder is not installed" {
  BUILT="built google-chrome $COMMIT /etc/passwd" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  BUILT="built google-chrome $COMMIT $NOVA_BROWSER_BUILD/out/../../../etc/passwd" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  BUILT="built google-chrome not-a-commit $NOVA_BROWSER_BUILD/out/google-chrome-1-1-x86_64.pkg.tar" run installer
  [ "$status" -eq 1 ]
  fails grep -q 'nova-update-apply' "$CALLS"
  [ -e "$NOVA_BROWSER_PENDING" ]
}

@test "a file that names no account is given up on: the App Center has Chrome" {
  echo 'Ada; rm -rf /' >"$NOVA_BROWSER_PENDING"
  run installer
  [ "$status" -eq 1 ]
  [ ! -e "$NOVA_BROWSER_PENDING" ]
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
  grep -q 'install -Dm755 data/browser/nova-browser-install $(DESTDIR)$(NOVA_LIB)/nova-browser-install' "$REPO_ROOT/data/browser/install.mk"
  grep -q 'timers.target.wants/nova-browser-install.timer' "$REPO_ROOT/data/browser/install.mk"
  # The installer writes the same file, and Settings reads it.
  grep -q 'var/lib/nova/browser-pending' "$REPO_ROOT/installer/setup.bash"
  grep -q "NOVA_BROWSER_PENDING:-$file}" "$REPO_ROOT/src/cli/bin/nova-settings"
}
