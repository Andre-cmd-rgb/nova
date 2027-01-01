#!/usr/bin/env bats

# nova-apps-job, with stand-ins for flatpak, pkexec and systemd: what it
# runs, and what it writes for the App Center to read.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls NOVA_APPS_JOB=1 NOVA_APPS_APPLY=/apply
  JOBS=$XDG_RUNTIME_DIR/nova/apps/jobs
  mkdir -p "$SCRATCH/bin"
  : >"$CALLS"
  # Flathub is there for the whole computer, unless the test says for whom;
  # an install prints what the test wrote and ends as it says.
  stub flatpak 'echo "flatpak $*" >>"$CALLS"
    case "$1 $2" in
      "remotes --user") [[ ! -e $SCRATCH/user ]] || echo flathub; exit ;;
      "info --user") [[ -e $SCRATCH/user ]]; exit ;;
      remote-add*) exit ;;
    esac
    cat "$SCRATCH/out" 2>/dev/null
    exit "$(cat "$SCRATCH/code" 2>/dev/null || echo 0)"'
  stub pkexec 'echo "pkexec $*" >>"$CALLS"
    cat "$SCRATCH/out" 2>/dev/null
    exit "$(cat "$SCRATCH/code" 2>/dev/null || echo 0)"'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  stub nova-apps-refresh 'echo "refresh $*" >>"$CALLS"'
  stub hyprctl 'cat "$SCRATCH/window" 2>/dev/null || echo "{}"'
  stub systemctl 'echo "systemctl $*" >>"$CALLS"; exit 1'
  stub systemd-run 'echo "systemd-run $*" >>"$CALLS"'
  export PATH=$SCRATCH/bin:$REPO_ROOT/src/apps/bin:$PATH
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

last() { tail -n 1 "$JOBS" | jq -r "$1"; }

@test "it runs on by itself, a service for each app" {
  unset NOVA_APPS_JOB
  run nova-apps-job install org.gimp.GIMP GIMP flathub org.gimp.GIMP
  [ "$status" -eq 0 ]
  grep -qE '^systemd-run --user .*--unit=nova-apps-org.gimp.GIMP .* install org.gimp.GIMP GIMP flathub org.gimp.GIMP$' "$CALLS"
  [ ! -e "$JOBS" ]
  run nova-apps-job cancel org.gimp.GIMP
  grep -qx 'systemctl --user stop nova-apps-org.gimp.GIMP.service' "$CALLS"
}

@test "Flathub: one bar for all its parts, then done" {
  printf 'Looking for matches…\nInstalling 1/2… ██ 50%%  2.1 MB/s\nInstalling 2/2… ███ 20%%\n' >"$SCRATCH/out"
  run nova-apps-job install org.gimp.GIMP 'The "GIMP"' flathub org.gimp.GIMP
  [ "$status" -eq 0 ]
  grep -qx 'flatpak install --system -y --app flathub org.gimp.GIMP' "$CALLS"
  [ "$(jq -r 'select(.state == "running") | .progress' "$JOBS" | tr '\n' ' ')" = "-1 25 60 " ]
  [ "$(last '.id + " " + .state')" = "org.gimp.GIMP done" ]
  grep -qF 'notify --app-name App Center -i nova-app-store -u normal -- The "GIMP" is installed' "$CALLS"
}

@test "Flathub: this account's own where it is set up so, and the app's data goes with it" {
  touch "$SCRATCH/user"
  nova-apps-job install org.gimp.GIMP GIMP flathub org.gimp.GIMP
  grep -qx 'flatpak install --user -y --app flathub org.gimp.GIMP' "$CALLS"
  nova-apps-job remove org.gimp.GIMP GIMP flathub org.gimp.GIMP
  grep -qx 'flatpak uninstall --user -y --delete-data --app org.gimp.GIMP' "$CALLS"
  grep -qx 'flatpak uninstall --user -y --unused' "$CALLS"
  fails grep -q 'notify.*removed' "$CALLS"
}

@test "the repositories: through nova-apps-apply, the download the longest part of the bar" {
  printf 'Packages (2) gimp-3  gegl-1\n@50\ninstalling gegl...\ninstalling gimp...\n:: Running post-transaction hooks...\n' >"$SCRATCH/out"
  run nova-apps-job install org.gimp.GIMP GIMP repo gimp gimp-help
  [ "$status" -eq 0 ]
  grep -qx 'pkexec /apply install gimp gimp-help' "$CALLS"
  [ "$(jq -r 'select(.state == "running") | .progress' "$JOBS" | tr '\n' ' ')" = "-1 0 35 82 95 96 " ]
}

@test "a password not given is no failure" {
  echo 126 >"$SCRATCH/code"
  run nova-apps-job install org.gimp.GIMP GIMP repo gimp
  [ "$(last .state)" = cancelled ]
  fails grep -q notify "$CALLS"
}

@test "why it failed, in words that say what to do" {
  try() { # exit-status output words
    echo "$1" >"$SCRATCH/code"
    printf '%s\n' "$2" >"$SCRATCH/out"
    run nova-apps-job install org.gimp.GIMP GIMP repo gimp
    [ "$status" -eq 1 ]
    [[ $(last .error) == *"$3"* ]] || { last .; return 1; }
  }
  try 1 "error: failed retrieving file 'x' from y : Could not resolve host: y" "Check the connection"
  try 1 "error: not enough free disk space" "not enough space"
  try 1 "nova-apps-apply: kiosk needs it" "Kiosk needs it."
  try 1 "error: failed to init transaction (unable to lock database)" "Something else is installing"
  try 1 "error: failed to commit transaction (invalid or corrupted package (PGP signature))" "damaged, or not signed"
  try 1 "error: failed to prepare transaction (could not satisfy dependencies)" "Update the system"
  try 1 "error: Flatpak system operation Deploy not allowed for user" "administrator"
  try 1 "error: failed to commit transaction (conflicting files)" "together with something that is there already"
  try 1 $':: jack2-1.9-1 and pipewire-jack-1:1.4-1 are in conflict (jack). Remove pipewire-jack? [y/N]\nerror: failed to prepare transaction (conflicting dependencies)' "together with pipewire-jack."
  try 1 "" "Try again"
  try 75 "" "Something else is installing"
  try 127 "" "administrator"
  [ "$(last .update)" = false ]
  # Lists as old as the system, which pacman says in two ways.
  try 3 "" "Update the system first"
  [ "$(last .update)" = true ]
  try 1 "error: failed retrieving file 'x' from y : The requested URL returned error: 404" "Update the system first"
  grep -q 'notify .*GIMP could not be installed' "$CALLS"
}

@test "nothing is announced while the App Center is the window in use" {
  echo '{"title": "App Center"}' >"$SCRATCH/window"
  run nova-apps-job install org.gimp.GIMP GIMP flathub org.gimp.GIMP
  [ "$(last .state)" = done ]
  fails grep -q notify "$CALLS"
}

@test "one at a time, and stopping one says so" {
  mkdir -p "${JOBS%/*}"
  exec {held}>"${JOBS%/*}/turn"
  flock "$held"
  nova-apps-job install org.gimp.GIMP GIMP flathub org.gimp.GIMP {held}>&- &
  local job=$!
  for _ in {1..50}; do [[ -s $JOBS ]] && break; sleep 0.1; done
  [ "$(last .state)" = waiting ]
  fails grep -q 'flatpak install' "$CALLS"
  pkill -TERM -P "$job" || true
  kill "$job"
  wait "$job" || true
  [ "$(last .state)" = cancelled ]
}

@test "set-up: one password, the theme for apps in a sandbox, then the list of apps" {
  stub nova-theme-apply 'echo "theme $*" >>"$CALLS"'
  run nova-apps-job setup
  [ "$status" -eq 0 ]
  grep -qx 'pkexec /apply setup' "$CALLS"
  [ "$(grep -xE 'pkexec /apply setup|theme gtk|refresh --force' "$CALLS")" = $'pkexec /apply setup\ntheme gtk\nrefresh --force' ]
  grep -q 'notify .*The App Center is ready' "$CALLS"
  # Flathub out of reach: the apps of the repositories are there all the same.
  stub nova-apps-refresh 'exit 1'
  stub nova-apps-catalog 'echo catalog >>"$CALLS"'
  nova-apps-job setup
  grep -qx catalog "$CALLS"
}

@test "only what it is meant for" {
  for words in "" "install x" "install x X snap x" "install x X repo --root=/" "setup now"; do
    # shellcheck disable=SC2086 # a word each
    run nova-apps-job $words
    [ "$status" -eq 2 ]
  done
  [ ! -s "$CALLS" ]
}
