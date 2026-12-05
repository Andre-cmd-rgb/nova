#!/usr/bin/env bats

# nova update, end to end with the root step, the system and the app builds
# stubbed: what it does after a release is applied.

load ../test_helper

setup() {
  setup_scratch
  # The builds' folders and the answers kept, in the scratch, never this
  # account's own.
  export XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config"
  export CALLS="$SCRATCH/calls" PKGVER="$SCRATCH/pkgver"
  export NOVA_MIRRORLIST="$SCRATCH/nova-mirrorlist" NOVA_REPOFILE="$SCRATCH/nova-repo"
  export NOVA_UPDATE_SYNC_DIR="$SCRATCH/sync"
  export NOVA_UPDATE_APPLY="$SCRATCH/bin/nova-update-apply" NOVA_UPDATE_APPS="$SCRATCH/bin/nova-apps-install"
  mkdir -p "$SCRATCH/bin"
  # The nova package installed, at the pkgver given: in $PKGVER, and as its
  # folder in a pacman database of the test's own, which nova update reads.
  export NOVA_PACMAN_DB="$SCRATCH/pacman-local"
  cat >"$SCRATCH/bin/pkgver-set" <<'SET'
#!/bin/bash
: "${NOVA_PACMAN_DB:?}"
echo "$1" >"$PKGVER"
rm -rf "$NOVA_PACMAN_DB"/nova-*
mkdir -p "$NOVA_PACMAN_DB/nova-$1-1"
printf '%%NAME%%\nnova\n\n%%VERSION%%\n%s-1\n\n' "$1" >"$NOVA_PACMAN_DB/nova-$1-1/desc"
SET
  chmod +x "$SCRATCH/bin/pkgver-set"
  "$SCRATCH/bin/pkgver-set" 1.0.0beta.1
  printf 'version = "1.0.0-beta.2"\narch_date = "2026/10/19"\nnova_repo = "https://example.org/repo"\n' >"$SCRATCH/release.toml"
  stub pacman 'echo "nova $(cat "$PKGVER")-1"'
  stub pacman-conf
  stub pkexec '"$@"'
  # --repairs reads what $SCRATCH/repairs says a repair would do: nothing,
  # unless a test writes it.
  stub nova-update-apply '[[ $1 != --repairs ]] || { cat "$SCRATCH/repairs" 2>/dev/null; exit 0; }; pkgver-set 1.0.0beta.2'
  stub nova-shell
  stub nova-restart-shell
  # Where the battery runs out: nothing learned, unless $SCRATCH/empty says.
  stub nova-battery '[[ $1 != empty ]] || cat "$SCRATCH/empty" 2>/dev/null'
  # Never the session's own services: the real one would stop and start
  # this computer's.
  stub nova-session-settle
  stub nova-apps-install 'echo current'
  # What it would say goes to $CALLS, never to this computer's notifications.
  stub nova-notification-send
  # No update is running, whatever else is: the real pgrep would find another
  # test's nova-update-apply, or this computer's own.
  stub pgrep 'exit 1'
  # No Flathub apps, unless a test lists some in $SCRATCH/flatpak-user or
  # -system: flatpak is never this computer's, which would update its apps.
  export NOVA_UPDATE_FLATPAK="$SCRATCH/bin/flatpak"
  printf '#!/bin/bash\nif [[ $1 == list ]]; then cat "$SCRATCH/flatpak-${2#--}" 2>/dev/null; exit 0; fi\necho "flatpak $*" >>"$CALLS"\nexit "$(cat "$SCRATCH/flatpak-status" 2>/dev/null || echo 0)"\n' \
    >"$SCRATCH/bin/flatpak"
  chmod +x "$SCRATCH/bin/flatpak"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  local body=${2:-exit 0}
  # nova-update-apply's battery check, whatever the stub does otherwise:
  # it fails with what $SCRATCH/power says, where that is there.
  [[ $1 != nova-update-apply ]] ||
    body='[[ $1 != --check-power ]] || { [[ ! -e $SCRATCH/power ]] || { cat "$SCRATCH/power" >&2; exit 1; }; exit 0; }'$'\n'$body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "$body" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

update() { "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes; }

@test "a running shell is restarted on the new release" {
  run update
  [ "$status" -eq 0 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  grep -qx 'nova-restart-shell ' "$CALLS"
  [[ $output == *"Restarting the shell"* ]]
}

@test "the session's services move onto the new release before the shell restarts" {
  run update
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^(nova-session-settle|nova-restart-shell)' "$CALLS" | paste -sd,)" = "nova-session-settle,nova-restart-shell" ]
  grep -qx 'nova-session-settle ' "$CALLS"
}

@test "no shell running, none started; the session's services move all the same" {
  stub nova-shell 'exit 1'
  run update
  [ "$status" -eq 0 ]
  fails grep -q nova-restart-shell "$CALLS"
  [ "$(grep -c '^nova-session-settle' "$CALLS")" = 1 ]
}

@test "nova unchanged, the shell and the session's services are left alone" {
  stub nova-update-apply
  run update
  [ "$status" -eq 0 ]
  fails grep -q nova-restart-shell "$CALLS"
  ! grep -q nova-session-settle "$CALLS"
}

@test "services that could not move are a warning, not a failed update" {
  stub nova-session-settle 'exit 1'
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"the session's services follow the new release at the next login"* ]]
  grep -qx 'nova-restart-shell ' "$CALLS"
}

@test "a failed update restarts nothing" {
  stub nova-update-apply 'exit 3'
  run update
  [ "$status" -eq 3 ]
  ! grep -q nova-restart-shell "$CALLS"
}

# pacman stopped partway after nova went in: the rest of the system is the
# old release's, which the shell and the services running stay whole on.
@test "an update pacman stopped partway restarts nothing, though nova went in" {
  stub nova-update-apply 'pkgver-set 1.0.0beta.2; echo "nova update: pacman stopped with only part of v1.0.0-beta.2 in" >&2; exit 1'
  run update
  [ "$status" -eq 1 ]
  fails grep -q nova-restart-shell "$CALLS"
  fails grep -q nova-session-settle "$CALLS"
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  run "$REPO_ROOT/src/cli/bin/nova-update" --status "$SCRATCH/st/status.json" --release-file "$SCRATCH/release.toml"
  [ "$(jq -r .state "$SCRATCH/st/status.json")" = failed ]
  fails grep -q nova-restart-shell "$CALLS"
  fails grep -q nova-session-settle "$CALLS"
}

# The update that finishes it: nova already in, the shell moves all the same.
@test "the update that finishes one cut short moves the shell, though nova was in before it" {
  pkgver-set 1.0.0beta.2
  echo 'old repo' >"$NOVA_REPOFILE.nova-prev"
  printf '# nova-release: v1.0.0-beta.2\nServer = https://example.org/repo\n' >"$NOVA_REPOFILE"
  run update
  [ "$status" -eq 0 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  grep -qx 'nova-session-settle ' "$CALLS"
  grep -qx 'nova-restart-shell ' "$CALLS"
}

@test "a screen locked meanwhile: the shell restarts once it is unlocked" {
  # Refused under the lock once, then done, in the unit the update leaves;
  # systemd-run runs that unit's command here and now.
  stub nova-restart-shell '[[ -e $SCRATCH/unlocked ]] || { touch "$SCRATCH/unlocked"; exit 75; }'
  stub systemctl 'exit 3'
  stub systemd-run 'shift 4; "$@"'
  run update
  [ "$status" -eq 0 ]
  grep -q '^systemd-run --user --collect --quiet --unit=nova-shell-restart-pending bash -c ' "$CALLS"
  [[ $output == *"restarts on the new release once it is unlocked"* ]]
  [[ $output != *"log out and back in"* ]]
  [ "$(grep -oE '^(nova-session-settle|nova-restart-shell|systemd-run)' "$CALLS" | paste -sd,)" = "nova-session-settle,nova-restart-shell,systemd-run,nova-restart-shell" ]
}

@test "a shell that will not restart is a warning, not a failed update" {
  stub nova-restart-shell 'exit 1'
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"log out and back in"* ]]
}

# The apps' builds: Chrome built by the build user (nova-apps-build), in
# root's folder for the account, and listed in the folder it is given.
build_chrome() {
  stub nova-apps-install 'case $1 in
    --build) printf "built google-chrome %s %s\n" "$(printf a%.0s {1..40})" "/var/cache/nova-apps-built/1000/google-chrome/google-chrome-141.0-1-x86_64.pkg.tar.zst" >>"$2/result" ;;
  esac'
}

@test "in a terminal, Chrome and VS Code are built first and go in with the release: one password for both" {
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  run update
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^(nova-apps-install --[a-z]+|pkexec|sudo)' "$CALLS" | paste -sd' ')" = \
    "nova-apps-install --build pkexec nova-apps-install --record" ]
  grep -qE "^pkexec $NOVA_UPDATE_APPLY --tag v1.0.0-beta.2 .*--noconfirm --package /var/cache/nova-apps-built/1000/google-chrome/google-chrome-141.0-1-x86_64.pkg.tar.zst\$" "$CALLS"
  grep -qx 'nova-apps-install --build .* --update --noconfirm' "$CALLS"
  grep -qx "nova-apps-install --record google-chrome $(printf a%.0s {1..40})" "$CALLS"
  # The build's list and output in a folder of this account's own in /tmp,
  # gone once the update is done; nothing in ~/.cache, where a Flatpak app
  # given that folder could change them.
  local build
  build=$(grep -m 1 -oE '/tmp/nova-update-build\.[^/ ]+' "$CALLS")
  [ ! -e "$build" ]
  [ -z "$(ls -A "$XDG_CACHE_HOME/nova" 2>/dev/null)" ]
  # Asked first, a recipe that changed is asked about in the terminal too:
  # --ask then, which a build is told, or it asks nothing.
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  run bash -c 'echo y | "$1" --release-file "$2"' _ "$REPO_ROOT/src/cli/bin/nova-update" "$SCRATCH/release.toml"
  [ "$status" -eq 0 ]
  grep -qx 'nova-apps-install --build .* --update --ask' "$CALLS"
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
}

@test "in a terminal, an app the root step did not put in: Nova updated, Flathub's after it, and the app named" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  stub nova-update-apply 'pkgver-set 1.0.0beta.2; exit 4'
  run update
  [ "$status" -eq 4 ]
  grep -q '^nova-restart-shell' "$CALLS"
  grep -qx 'flatpak update --user -y --noninteractive' "$CALLS"
  fails grep -q -- '--record' "$CALLS"
  [[ $output == *"nova-update: Chrome could not be updated; nova apps update tries again"* ]]
}

@test "with Nova already current, the apps are still updated" {
  pkgver-set 1.0.0beta.2
  run update
  [ "$status" -eq 0 ]
  # Asked only what a repair would do, which is nothing: no root step.
  [ "$(grep '^nova-update-apply' "$CALLS")" = "nova-update-apply --repairs" ]
  fails grep -q '^pkexec' "$CALLS"
  grep -qE '^nova-apps-install --update --result [^ ]+ --noconfirm$' "$CALLS"
}

@test "with Nova already current, the repairs nova doctor points at are made, with one authentication" {
  pkgver-set 1.0.0beta.2
  printf '%s\n' "Installing this computer's graphics drivers: lib32-vulkan-intel" >"$SCRATCH/repairs"
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is already on v1.0.0-beta.2."* ]]
  [[ $output == *"This computer needs a repair, which needs no new release:
  Installing this computer's graphics drivers: lib32-vulkan-intel"* ]]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qx 'pkexec .*/nova-update-apply --repair --noconfirm' "$CALLS"
  # The apps built before it, to go in with it.
  grep -qx 'nova-apps-install --build .* --update --noconfirm' "$CALLS"
  fails grep -q -- '--result' "$CALLS"
  build_chrome
  : >"$CALLS"
  run update
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qE '^pkexec .*/nova-update-apply --repair --noconfirm --package .*/google-chrome-141.0-1-x86_64.pkg.tar.zst$' "$CALLS"
  stub nova-apps-install 'echo current' 
  # Asked first, without --yes; a no leaves it.
  : >"$CALLS"
  run bash -c 'echo n | "$1" --release-file "$2"' _ "$REPO_ROOT/src/cli/bin/nova-update" "$SCRATCH/release.toml"
  [ "$status" -eq 0 ]
  [[ $output == *"Left as it is"* ]]
  fails grep -q '^pkexec' "$CALLS"
  # A dry run says it, and does nothing.
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --dry-run
  [ "$status" -eq 0 ]
  [[ $output == *"lib32-vulkan-intel"* && $output == *"Dry run: nothing changed."* ]]
  fails grep -q '^pkexec' "$CALLS"
}

@test "a failed update leaves the apps alone" {
  stub nova-update-apply 'exit 3'
  run update
  [ "$status" -eq 3 ]
  fails grep -q -- '^nova-apps-install --update' "$CALLS"
  fails grep -q '^flatpak' "$CALLS"
}

@test "a failed update leaves the apps alone: none goes in on its own after it" {
  build_chrome
  stub nova-update-apply 'exit 1'
  run update
  [ "$status" -eq 1 ]
  [ "$(grep -c '^nova-apps-install' "$CALLS")" -eq 1 ]
  grep -qx 'nova-apps-install --build .* --update --noconfirm' "$CALLS"
  fails grep -q '^flatpak' "$CALLS"
}

@test "an app that will not build: Nova updated, the app named, and the run ends with problems" {
  stub nova-apps-install '[[ $1 != --build ]] || echo "failed google-chrome" >>"$2/result"; exit 1'
  run update
  [ "$status" -eq 4 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  [[ $output == *"nova-update: Chrome could not be updated; nova apps update tries again"* ]]
  # Nothing to say which: either.
  stub nova-apps-install 'exit 1'
  run update
  [ "$status" -eq 4 ]
  [[ $output == *"Chrome or VS Code could not be updated; nova apps update tries again"* ]]
}

# A build that hangs (git or curl waiting on a server that went quiet) or
# goes on and on: stopped, all of it, and Nova's update goes on without it.
@test "an app build that says nothing for too long is stopped, and Nova goes in without it" {
  export NOVA_UPDATE_BUILD_STALL=2
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "==> google-chrome"; sleep 60 & echo $! >"$SCRATCH/sleep"; wait'
  run update
  [ "$status" -eq 4 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  [[ $output == *"nova-update: the apps' build said nothing for 2 seconds, and was stopped (at Chrome); what it had not built is left as it is"* ]]
  [[ $output == *"nova-update: Chrome could not be updated; nova apps update tries again"* ]]
  fails running "$(cat "$SCRATCH/sleep")"
  # One that goes on talking, past its hour.
  export NOVA_UPDATE_BUILD_STALL=600 NOVA_UPDATE_BUILD_LIMIT=2
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "==> visual-studio-code-bin"; while :; do echo downloading; sleep 0.2; done'
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  run update
  [ "$status" -eq 4 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  [[ $output == *"the apps' build took more than 2 seconds, and was stopped (at VS Code)"* ]]
}

@test "asking in a terminal, a build has no quiet limit, and says first what Ctrl+C skips" {
  export NOVA_UPDATE_BUILD_STALL=1
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "==> google-chrome"; sleep 3'
  run bash -c 'echo y | "$1" --release-file "$2"' _ "$REPO_ROOT/src/cli/bin/nova-update" "$SCRATCH/release.toml"
  [ "$status" -eq 0 ]
  local hint="Ctrl+C skips Chrome's and VS Code's builds; Nova's update and Flathub's apps go on."
  [ "$(grep -cxF "$hint" <<<"$output")" -eq 1 ]
  # As the first app's build begins: before a word of the build's.
  [ "$(grep -nxF "$hint" <<<"$output" | cut -d: -f1)" -lt "$(grep -nxF "==> google-chrome" <<<"$output" | cut -d: -f1)" ]
  [[ $output != *"said nothing"* ]]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  # Told --yes, nothing waits for an answer: the quiet limit stands, and
  # Ctrl+C is not said.
  pkgver-set 1.0.0beta.1
  run update
  [[ $output != *"Ctrl+C"* ]]
  [[ $output == *"said nothing for 1 second, and was stopped (at Chrome)"* ]]
}

@test "asking in a terminal, with no app behind, Ctrl+C is not said, and what the build said is" {
  # Nothing to build: no "==> <app>" line, a word of its own.
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "nova-apps-install: Chrome and VS Code are up to date"'
  run bash -c 'echo y | "$1" --release-file "$2"' _ "$REPO_ROOT/src/cli/bin/nova-update" "$SCRATCH/release.toml"
  [ "$status" -eq 0 ]
  [[ $output != *"Ctrl+C"* ]]
  [ "$(grep -cxF "nova-apps-install: Chrome and VS Code are up to date" <<<"$output")" -eq 1 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
}

@test "Ctrl+C while the apps are built stops them alone: Nova goes in without them" {
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "==> visual-studio-code-bin"; sleep 60 & echo $! >"$SCRATCH/sleep"; touch "$SCRATCH/building"; wait'
  # As a terminal's Ctrl+C reaches it: SIGINT, which a job started with &
  # would otherwise ignore from the start, and bash could then not trap.
  env --default-signal=INT "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes >"$SCRATCH/out" 2>&1 &
  local pid=$! status=0
  for _ in $(seq 100); do [[ ! -e $SCRATCH/building ]] || break; sleep 0.1; done
  kill -INT "$pid"
  wait "$pid" || status=$?
  [ "$status" -eq 4 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  grep -qF "nova-update: the apps' build was stopped with Ctrl+C (at VS Code); what it had not built is left as it is" "$SCRATCH/out"
  grep -qF "VS Code could not be updated; nova apps update tries again" "$SCRATCH/out"
  fails running "$(cat "$SCRATCH/sleep")"
}

# After a cut, the system first: the apps are built once it is whole, as
# they would be on their own.
@test "the update that finishes one cut short builds no app before it" {
  build_chrome
  echo 'old repo' >"$NOVA_REPOFILE.nova-prev"
  printf '# nova-release: v1.0.0-beta.2\nServer = https://example.org/repo\n' >"$NOVA_REPOFILE"
  run update
  [ "$status" -eq 0 ]
  fails grep -q -- '^nova-apps-install --build' "$CALLS"
  [ "$(grep -oE '^(pkexec|nova-apps-install --update)' "$CALLS" | paste -sd,)" = "pkexec,nova-apps-install --update" ]
}

# Run as root, nova update sources the library beside it and reads pacman's
# own database, whatever the environment says: the seams go first, on the
# line the check reads, and under the real EUID alone (NOVA_UPDATE_EUID=0,
# the tests' root, keeps the test's database).
@test "as root, nova update drops the NOVA_PACMAN_ seams before it reads one, and only those" {
  local first
  first=$(grep -nE -m 1 '^[^#]*NOVA_PACMAN_' "$REPO_ROOT/src/cli/bin/nova-update")
  [[ $first == *':if ((EUID == 0)); then unset "${!NOVA_PACMAN_@}"; fi' ]]
  # The line where EUID is 0, here where it is not.
  local line=${first#*:}
  run env -i NOVA_PACMAN_LOCAL="$SCRATCH/lib" NOVA_PACMAN_DB="$SCRATCH/db" NOVA_PACMAN_CONF="$SCRATCH/conf" NOVA_UPDATE_APPLY="$SCRATCH/apply" \
    /usr/bin/bash -c "${line/'((EUID == 0))'/true}; compgen -e -X '!NOVA_*'"
  [ "$status" -eq 0 ]
  [ "$output" = NOVA_UPDATE_APPLY ]
}

@test "run as root, the apps behind are named and left for nova apps update, which is no problem" {
  export NOVA_UPDATE_EUID=0
  stub nova-apps-install '[[ $1 == --check ]] && echo "apps google-chrome visual-studio-code-bin"'
  run update
  [ "$status" -eq 0 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  fails grep -q -- '--update' <(grep '^nova-apps-install' "$CALLS")
  [[ $output == *"Chrome and VS Code can be updated with nova apps update, run as yourself."* ]]
  # None behind, or the AUR out of reach: nothing said.
  stub nova-apps-install 'echo current'
  run update
  [ "$status" -eq 0 ]
  [[ $output != *"nova apps update"* ]]
  stub nova-apps-install 'exit 1'
  run update
  [ "$status" -eq 0 ]
  # One of Flathub's alone: said why nothing is done.
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --only org.gimp.GIMP
  [ "$status" -eq 0 ]
  [[ $output == *"org.gimp.GIMP is not updated as root, whose Flathub apps are not yours: run nova update --apps-only --only org.gimp.GIMP as yourself."* ]]
  fails grep -q '^flatpak update' "$CALLS"
}

@test "Flathub's apps are updated after the release and Chrome and VS Code, where there are any" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"Updating the apps from Flathub."* ]]
  [ "$(grep -oE '^(nova-update-apply --tag|nova-apps-install|flatpak update)' "$CALLS" | paste -sd' ')" = "nova-apps-install nova-update-apply --tag flatpak update" ]
  grep -qx 'flatpak update --user -y --noninteractive' "$CALLS"
  fails grep -q -- '--system' "$CALLS"
}

@test "with no Flathub apps, flatpak updates nothing" {
  run update
  [ "$status" -eq 0 ]
  [[ $output != *"Flathub"* ]]
  fails grep -q '^flatpak' "$CALLS"
}

@test "Flathub's apps that will not update: Nova updated, and the run ends with problems" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-system"
  echo 1 >"$SCRATCH/flatpak-status"
  run update
  [ "$status" -eq 4 ]
  grep -qx 'flatpak update --system -y --noninteractive' "$CALLS"
  [[ $output == *"nova-update: Flathub's apps could not be updated; nova apps update tries again"* ]]
  stub nova-apps-install '[[ $1 != --build ]] || echo "failed google-chrome" >>"$2/result"; exit 1'
  pkgver-set 1.0.0beta.1
  run update
  [[ $output == *"nova-update: Chrome and Flathub's apps could not be updated; nova apps update tries again"* ]]
}

@test "nova apps update: Chrome and VS Code, then Flathub's apps" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  run "$REPO_ROOT/src/cli/bin/nova-apps-update" --noconfirm
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^(nova-apps-install|flatpak update)' "$CALLS" | paste -sd' ')" = "nova-apps-install flatpak update" ]
  grep -qx 'nova-apps-install --update --noconfirm' "$CALLS"
  # Flathub's apps that will not update: said under its own name.
  echo 1 >"$SCRATCH/flatpak-status"
  run "$REPO_ROOT/src/cli/bin/nova-apps-update" --noconfirm
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-update: Flathub's apps could not be updated; run nova apps update again"* ]]
}

@test "an app held for a recipe that changed waits, and is no problem" {
  stub nova-apps-install '[[ $1 != --build ]] || echo "held visual-studio-code-bin" >>"$2/result"; exit 1'
  run update
  [ "$status" -eq 0 ]
  [[ $output != *"could not be updated"* ]]
  # With Nova current, and no repair: nova apps install on its own.
  pkgver-set 1.0.0beta.2
  stub nova-apps-install '[[ $2 != --result ]] || echo "held visual-studio-code-bin" >>"$3"; exit 1'
  run update
  [ "$status" -eq 0 ]
  [[ $output != *"could not be updated"* ]]
}

@test "the check names the apps that are behind, after Nova's own part" {
  pkgver-set 1.0.0beta.2
  stub nova-apps-install 'echo "apps google-chrome"'
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9
  echo "$(date +%s) v1.0.0-beta.2" >"$NOVA_UPDATE_CACHE"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -eq 0 ]
  [ "$output" = "apps google-chrome" ]
  # The version installed is read from pacman's database: pacman, asked,
  # starts gpg's programs seven times, at each of the badge's checks.
  fails grep -q '^pacman' "$CALLS"
  # Beside a release, both: Settings shows the one, the App Center the other.
  pkgver-set 1.0.0beta.1
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "available 1.0.0-beta.2 apps google-chrome" ]
  # An AUR that does not answer leaves the apps out.
  stub nova-apps-install 'exit 1'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "available 1.0.0-beta.2" ]
}

@test "the check says an update that did not finish first, before a release, and without GitHub" {
  pkgver-set 1.0.0beta.2
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9
  echo "$(date +%s) v1.0.0-beta.2" >"$NOVA_UPDATE_CACHE"
  printf '# Managed by nova update; the next update rewrites this file.\n# nova-release: v1.0.0-beta.2\n' >"$NOVA_REPOFILE"
  touch "$NOVA_REPOFILE.nova-prev"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -eq 0 ]
  [ "$output" = "unfinished 1.0.0-beta.2" ]
  # While it runs, it is not unfinished.
  stub pgrep
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "current" ]
  echo "$(date +%s) v1.0.0-beta.3" >"$NOVA_UPDATE_CACHE"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "available 1.0.0-beta.3" ]
  # Stopped before nova itself went in, or with a newer release out, or with
  # no network (no cached answer, GitHub out of reach): unfinished.
  stub pgrep 'exit 1'
  pkgver-set 1.0.0beta.1
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "unfinished 1.0.0-beta.2" ]
  rm "$NOVA_UPDATE_CACHE"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -eq 0 ]
  [ "$output" = "unfinished 1.0.0-beta.2" ]
}

@test "the check says a repair that is due when nothing else waits, and asks no authentication for it" {
  pkgver-set 1.0.0beta.2
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9 NOVA_UPDATE_NOTIFIED="$SCRATCH/state/notified"
  echo "$(date +%s) v1.0.0-beta.2" >"$NOVA_UPDATE_CACHE"
  printf '%s\n' "Installing this computer's graphics drivers: lib32-vulkan-intel" >"$SCRATCH/repairs"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -eq 0 ]
  [ "$output" = repair ]
  [ "$(grep '^nova-update-apply' "$CALLS")" = "nova-update-apply --repairs" ]
  fails grep -q '^pkexec' "$CALLS"
  # The badge's check passes it on, and says it in no notification.
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = repair ]
  fails grep -q '^nova-notification-send' "$CALLS"
  # Apps behind are said after it; a release instead of it: the update that
  # brings the release makes the repair too.
  stub nova-apps-install 'echo "apps google-chrome"'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "repair apps google-chrome" ]
  pkgver-set 1.0.0beta.1
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = "available 1.0.0-beta.2 apps google-chrome" ]
  # Nothing to repair, or a helper that cannot say: current.
  pkgver-set 1.0.0beta.2
  stub nova-apps-install 'echo current'
  rm "$SCRATCH/repairs"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = current ]
  printf '%s\n' "Installing game controllers' rules: steam-devices" >"$SCRATCH/repairs"
  stub nova-update-apply 'exit 1'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = current ]
}

@test "the badge's check says an update once, and again only after Nova was current" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9 NOVA_UPDATE_NOTIFIED="$SCRATCH/state/notified"
  stub nova-notification-send
  echo "$(date +%s) v1.0.0-beta.2" >"$NOVA_UPDATE_CACHE"
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$status" -eq 0 ]
  [ "$output" = "available 1.0.0-beta.2" ]
  grep -qx 'nova-notification-send -g 󰚰 -- Nova 1.0.0-beta.2 is available Settings → Software Update installs it. --exec nova-shell shell summon nova.settings {"page":"updates"}' "$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = "available 1.0.0-beta.2" ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 1 ]
  # Current, then the apps behind: neither is a notification. The badge and
  # Settings say the apps.
  pkgver-set 1.0.0beta.2
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = current ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 1 ]
  stub nova-apps-install 'echo "apps google-chrome visual-studio-code-bin"'
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = "apps google-chrome visual-studio-code-bin" ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 1 ]
  # A release out after that is said again: Nova was current in between.
  pkgver-set 1.0.0beta.1
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = "available 1.0.0-beta.2 apps google-chrome visual-studio-code-bin" ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 2 ]
  grep -q '^nova-notification-send -g 󰚰 -- Nova 1.0.0-beta.2 is available ' "$CALLS"
  # The apps caught up beside it: no news of Nova's.
  stub nova-apps-install 'echo current'
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$output" = "available 1.0.0-beta.2" ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 2 ]
  # Without --notify, as Settings asks, nothing is said.
  rm -f "$NOVA_UPDATE_NOTIFIED"
  run "$REPO_ROOT/src/cli/bin/nova-update-check"
  [ "$output" = "available 1.0.0-beta.2" ]
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 2 ]
}

@test "the badge's check tries again an update it could not say" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9 NOVA_UPDATE_NOTIFIED="$SCRATCH/state/notified"
  echo "$(date +%s) v1.0.0-beta.2" >"$NOVA_UPDATE_CACHE"
  stub nova-notification-send 'exit 1'
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$status" -eq 0 ]
  [ "$output" = "available 1.0.0-beta.2" ]
  stub nova-notification-send
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 2 ]
  [ "$(cat "$NOVA_UPDATE_NOTIFIED")" = "available 1.0.0-beta.2" ]
}

@test "the badge's check, offline, says nothing and keeps what it said" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_API=http://127.0.0.1:9 NOVA_UPDATE_NOTIFIED="$SCRATCH/state/notified"
  mkdir -p "$SCRATCH/state"
  echo "available 1.0.0-beta.2" >"$NOVA_UPDATE_NOTIFIED"
  stub nova-notification-send
  stub curl 'exit 7'
  run "$REPO_ROOT/src/cli/bin/nova-update-check" --notify
  [ "$status" -ne 0 ]
  [ -z "$output" ] || [[ $output != available* && $output != current ]]
  fails grep -q '^nova-notification-send' "$CALLS"
  [ "$(cat "$NOVA_UPDATE_NOTIFIED")" = "available 1.0.0-beta.2" ]
}

@test "following candidates: switched on and off, and the check then offers them" {
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates" NOVA_UPDATE_CACHE="$SCRATCH/cache"
  pkgver-set 1.0.0
  # GitHub: v1.0.0 is the latest release, v1.1.0-rc.1 the newest of all.
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; url=$1; shift; done
    case $url in
      */releases/latest) echo "{\"tag_name\":\"v1.0.0\"}" >"$out" ;;
      *"/releases?"*) echo "[{\"tag_name\":\"v1.1.0-rc.1\",\"draft\":false},{\"tag_name\":\"v1.0.0\",\"draft\":false}]" >"$out" ;;
    esac
    printf 200'
  check() { "$REPO_ROOT/src/cli/bin/nova-update" --check; }
  candidates() { "$REPO_ROOT/src/cli/bin/nova-update" --candidates "$@"; }

  # Each says what is now true, in a sentence; with neither, what is.
  [ "$(candidates)" = "This computer gets final releases only." ]
  [ "$(check)" = current ]
  run candidates on
  [ "$status" -eq 0 ]
  [ "$output" = "This computer now gets test releases (candidates) too." ]
  [ "$(candidates)" = "This computer gets test releases (candidates) too." ]
  [ "$(check)" = "available 1.1.0-rc.1" ]
  run candidates off
  [ "$output" = "This computer now gets final releases only." ]
  [ "$(check)" = current ]
  run candidates maybe
  [ "$status" -ne 0 ]
  [ "$(candidates)" = "This computer gets final releases only." ]
}

@test "following candidates, on a computer that runs one: until the next final release, said so" {
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates" NOVA_UPDATE_CACHE="$SCRATCH/cache"
  candidates() { "$REPO_ROOT/src/cli/bin/nova-update" --candidates "$@"; }
  pkgver-set 1.0.0rc.17
  [ "$(candidates)" = "This computer runs a test release: it gets test releases (candidates) until the next final release, then final releases only." ]
  [ "$(candidates on)" = "This computer now gets test releases (candidates) too." ]
  [ "$(candidates off)" = "This computer now gets final releases only, from the next final release on." ]
}

@test "candidates: the newest release by version, whatever order GitHub lists them in" {
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates" NOVA_UPDATE_CACHE="$SCRATCH/cache"
  pkgver-set 1.1.0rc.2
  # A final shares its candidate's commit, so GitHub can list a later
  # candidate above it.
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; url=$1; shift; done
    case $url in
      *"/releases?"*) echo "[{\"tag_name\":\"v1.1.0-rc.3\",\"draft\":false},{\"tag_name\":\"v1.2.0-rc.1\",\"draft\":true},{\"tag_name\":\"v1.1.0\",\"draft\":false},{\"tag_name\":\"v1.1.0-rc.2\",\"draft\":false}]" >"$out" ;;
    esac
    printf 200'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -eq 0 ]
  [ "$output" = "available 1.1.0" ]
}

@test "a draft of the release's own tag, listed above it, is not the release" {
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates" NOVA_UPDATE_CACHE="$SCRATCH/cache"
  pkgver-set 1.1.0rc.2
  # A token that may write the repository is shown drafts too. The draft has
  # no files yet; the published release has them.
  cat >"$SCRATCH/list.json" <<'JSON'
[{"tag_name":"v1.1.0","draft":true,"assets":[]},
 {"tag_name":"v1.1.0","draft":false,"assets":[{"name":"release.toml","browser_download_url":"https://dl.example.org/release.toml"},{"name":"release.toml.sig","browser_download_url":"https://dl.example.org/release.toml.sig"}]}]
JSON
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; url=$1; shift; done
    echo "$url" >>"$SCRATCH/fetched"
    case $url in
      *"/releases?"*) cp "$SCRATCH/list.json" "$out" ;;
    esac
    printf 200'
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes
  # The published release's files are the ones asked for.
  grep -qx 'https://dl.example.org/release.toml' "$SCRATCH/fetched"
}

# GitHub, listing the releases <tag>... in that order (a tag with a * is
# flagged a pre-release), its latest the first final among them.
github_lists() { # tag...
  local tag list='' latest=''
  for tag in "$@"; do
    list+="${list:+,}{\"tag_name\":\"v${tag%\*}\",\"draft\":false,\"prerelease\":$([[ $tag == *\* ]] && echo true || echo false)}"
    [[ -n $latest || $tag == *[-*]* ]] || latest="{\"tag_name\":\"v$tag\"}"
  done
  echo "[$list]" >"$SCRATCH/list.json"
  if [[ -n $latest ]]; then echo "$latest" >"$SCRATCH/latest.json"; else rm -f "$SCRATCH/latest.json"; fi
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; url=$1; shift; done
    case $url in
      */releases/latest) [[ -e $SCRATCH/latest.json ]] || { printf 404; exit 0; }; cp "$SCRATCH/latest.json" "$out" ;;
      *"/releases?"*) cp "$SCRATCH/list.json" "$out" ;;
    esac
    printf 200'
  rm -f "$NOVA_UPDATE_CACHE"
}

@test "the check's answer is never written through a link put where it is kept, nor read from one" {
  unset NOVA_UPDATE_CACHE
  check() { "$REPO_ROOT/src/cli/bin/nova-update" --check; }
  pkgver-set 1.0.0rc.15
  printf '%s v1.0.0-rc.99\n' "$(date +%s)" >"$SCRATCH/theirs"
  printf 'mine\n' >"$SCRATCH/bashrc"
  mkdir -p "$XDG_RUNTIME_DIR/nova" "$SCRATCH/victim"
  # In place of the file: the user's file is neither read nor written over.
  ln -s "$SCRATCH/theirs" "$XDG_RUNTIME_DIR/nova/update-check"
  github_lists 1.0.0-rc.16 1.0.0-rc.15
  [ "$(check)" = "available 1.0.0-rc.16" ]
  [ ! -L "$XDG_RUNTIME_DIR/nova/update-check" ]
  rm "$XDG_RUNTIME_DIR/nova/update-check"
  ln -s "$SCRATCH/bashrc" "$XDG_RUNTIME_DIR/nova/update-check"
  [ "$(check)" = "available 1.0.0-rc.16" ]
  [ "$(cat "$SCRATCH/bashrc")" = mine ]
  # In place of the folder: nothing is kept, and the check still answers.
  rm -r "$XDG_RUNTIME_DIR/nova"
  ln -s "$SCRATCH/victim" "$XDG_RUNTIME_DIR/nova"
  [ "$(check)" = "available 1.0.0-rc.16" ]
  [ -z "$(ls -A "$SCRATCH/victim")" ]
  # Candidates switched on forget the answer: the link goes, not its file.
  rm "$XDG_RUNTIME_DIR/nova"
  mkdir "$XDG_RUNTIME_DIR/nova"
  ln -s "$SCRATCH/bashrc" "$XDG_RUNTIME_DIR/nova/update-check"
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates"
  "$REPO_ROOT/src/cli/bin/nova-update" --candidates on
  [ ! -L "$XDG_RUNTIME_DIR/nova/update-check" ]
  [ "$(cat "$SCRATCH/bashrc")" = mine ]
}

@test "the check's answer is kept in the runtime folder: one an app put in the cache is never read" {
  unset NOVA_UPDATE_CACHE
  pkgver-set 1.0.0rc.15
  github_lists 1.0.0-rc.16 1.0.0-rc.15
  # A Flatpak app given xdg-cache keeps an answer there that says Nova is
  # current, and so hides rc.16.
  mkdir -p "$XDG_CACHE_HOME/nova"
  printf '%s v1.0.0-rc.15\n' "$(date +%s)" >"$XDG_CACHE_HOME/nova/update-check"
  [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.0-rc.16" ]
  [ "$(cut -d' ' -f2 "$XDG_RUNTIME_DIR/nova/update-check")" = v1.0.0-rc.16 ]
  [ "$(cut -d' ' -f2 "$XDG_CACHE_HOME/nova/update-check")" = v1.0.0-rc.15 ]
}

@test "a tag that is not a version is neither said nor kept" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache"
  pkgver-set 1.0.0
  github_lists 1.0.1 1.0.0
  # Kept: asked anew, and the badge never shows its text.
  printf '%s v9.9.9 apps google-chrome\n' "$(date +%s)" >"$NOVA_UPDATE_CACHE"
  [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.1" ]
  [ "$(cut -d' ' -f2- "$NOVA_UPDATE_CACHE")" = v1.0.1 ]
  printf '%s v1.0.2\033]8;;https://example.org\033\\\n' "$(date +%s)" >"$NOVA_UPDATE_CACHE"
  [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.1" ]
  # Nor one longer than a tag of Nova's: a 65-character candidate, a
  # 10-digit number.
  local long
  long=$(printf 'r%.0s' {1..65})
  for tag in "v1.0.2-$long" v1.0.2000000000; do
    printf '%s %s\n' "$(date +%s)" "$tag" >"$NOVA_UPDATE_CACHE"
    [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.1" ]
  done
  # 64 is one.
  printf '%s v1.0.2-%s\n' "$(date +%s)" "${long:1}" >"$NOVA_UPDATE_CACHE"
  [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.2-${long:1}" ]
  # From GitHub: refused, and nothing kept.
  rm "$NOVA_UPDATE_CACHE"
  echo '{"tag_name":"v2.0.0 apps evil"}' >"$SCRATCH/latest.json"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -ne 0 ]
  [[ $output == *"not a version"* && $output != *available* ]]
  [ ! -e "$NOVA_UPDATE_CACHE" ]
}

@test "a check's answer kept with a time ahead of now is asked anew" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache"
  pkgver-set 1.0.0rc.15
  github_lists 1.0.0-rc.16 1.0.0-rc.15
  echo "$(($(date +%s) + 86400)) v1.0.0-rc.99" >"$NOVA_UPDATE_CACHE"
  [ "$("$REPO_ROOT/src/cli/bin/nova-update" --check)" = "available 1.0.0-rc.16" ]
  [ "$(cut -d' ' -f1 "$NOVA_UPDATE_CACHE")" -le "$(date +%s)" ]
}

@test "a system installed from a candidate goes to the next final release, and leaves candidates there" {
  export NOVA_UPDATE_CANDIDATES="$SCRATCH/config/update-candidates" NOVA_UPDATE_CACHE="$SCRATCH/cache"
  check() { "$REPO_ROOT/src/cli/bin/nova-update" --check; }
  pkgver-set 1.0.0rc.15
  # A final newer than it is out, and a newer candidate after it: the final.
  github_lists 1.0.1-rc.1 1.0.0 1.0.0-rc.15
  [ "$(check)" = "available 1.0.0" ]
  # In any order GitHub lists them, and past a final flagged a pre-release.
  github_lists 1.0.0-rc.15 1.0.1-rc.1 1.0.1\* 1.0.0
  [ "$(check)" = "available 1.0.0" ]
  # No final newer than it yet: the next candidate.
  github_lists 1.0.0-rc.16 1.0.0-rc.15
  [ "$(check)" = "available 1.0.0-rc.16" ]
  github_lists 1.0.0-rc.16 1.0.0-rc.15 0.9.0
  [ "$(check)" = "available 1.0.0-rc.16" ]
  # On that final, a candidate after it is not followed.
  pkgver-set 1.0.0
  github_lists 1.0.1-rc.1 1.0.0
  [ "$(check)" = current ]
  # Unless candidates are switched on, where it is.
  "$REPO_ROOT/src/cli/bin/nova-update" --candidates on
  github_lists 1.0.1-rc.1 1.0.0
  [ "$(check)" = "available 1.0.1-rc.1" ]
  # And on, a candidate installed follows the newest of all.
  pkgver-set 1.0.0rc.15
  github_lists 1.0.1-rc.1 1.0.0 1.0.0-rc.15
  [ "$(check)" = "available 1.0.1-rc.1" ]
}

# GitHub with release v1.0.0-beta.2, whose assets are the files in $SCRATCH/served.
serve_release() { # asset...
  mkdir -p "$SCRATCH/served"
  local assets='' name
  for name in "$@"; do
    assets+="${assets:+,}{\"name\":\"$name\",\"browser_download_url\":\"https://dl.example.org/$name\"}"
  done
  stub curl "while ((\$#)); do [[ \$1 == -o ]] && out=\$2; url=\$1; shift; done
    case \$url in
      */releases/tags/v1.0.0-beta.2) echo '{\"tag_name\":\"v1.0.0-beta.2\",\"assets\":[$assets]}' >\"\$out\" ;;
      https://dl.example.org/*) cp \"$SCRATCH/served/\${url##*/}\" \"\$out\" ;;
    esac
    printf 200"
}

@test "a release's release.toml is taken only signed by Nova's key" {
  test_key
  export NOVA_UPDATE_KEY=$TEST_KEY
  serve_release release.toml release.toml.sig
  cp "$SCRATCH/release.toml" "$SCRATCH/served/"
  test_sign "$SCRATCH/served/release.toml"
  run "$REPO_ROOT/src/cli/bin/nova-update" --version v1.0.0-beta.2 --yes
  [ "$status" -eq 0 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
}

@test "a release.toml changed after it was signed changes nothing" {
  test_key
  export NOVA_UPDATE_KEY=$TEST_KEY
  serve_release release.toml release.toml.sig
  cp "$SCRATCH/release.toml" "$SCRATCH/served/"
  test_sign "$SCRATCH/served/release.toml"
  sed -i 's|example.org/repo|example.net/repo|' "$SCRATCH/served/release.toml"
  run "$REPO_ROOT/src/cli/bin/nova-update" --version v1.0.0-beta.2 --yes
  [ "$status" -ne 0 ]
  [[ $output == *"not signed by Nova's key"* ]]
  ! grep -q '^nova-update-apply' "$CALLS"
}

@test "a release.toml signed by another key, or not at all, changes nothing" {
  test_key
  serve_release release.toml release.toml.sig
  cp "$SCRATCH/release.toml" "$SCRATCH/served/"
  test_sign "$SCRATCH/served/release.toml"
  # Nova's key is some other one.
  export NOVA_UPDATE_KEY=$SCRATCH/other-key.asc
  GNUPGHOME=$SCRATCH/gnupg-other
  mkdir -m 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'Other <other@example.org>' ed25519 sign never 2>/dev/null
  gpg --batch --armor --export >"$NOVA_UPDATE_KEY"
  gpgconf --kill all
  run "$REPO_ROOT/src/cli/bin/nova-update" --version v1.0.0-beta.2 --yes
  [ "$status" -ne 0 ]
  [[ $output == *"not signed by Nova's key"* ]]

  serve_release release.toml
  run "$REPO_ROOT/src/cli/bin/nova-update" --version v1.0.0-beta.2 --yes
  [ "$status" -ne 0 ]
  [[ $output == *"has no release.toml.sig"* ]]
  ! grep -q '^nova-update-apply' "$CALLS"
}

@test "a used-up rate limit says so" {
  export NOVA_UPDATE_CACHE="$SCRATCH/cache"
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; shift; done; echo "{}" >"$out"; printf 403'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$status" -ne 0 ]
  [[ $output == *"rate limit"* ]]
}

# A system on the release before, pinned to the Arch snapshot of <date>.
pinned() { # date
  printf '# nova-release: v1.0.0-beta.1\n# arch-date: %s\n' "$1" >"$NOVA_MIRRORLIST"
  printf '# nova-release: v1.0.0-beta.1\n' >"$NOVA_REPOFILE"
}

@test "an update moves to the release's Arch snapshot" {
  pinned 2026/10/06
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"Arch snapshot  2026/10/06 -> 2026/10/19"* ]]
  grep -q -- '--arch-date 2026/10/19 --nova-repo https://example.org/repo --from v1.0.0-beta.1' "$CALLS"
}

@test "an update does not go back to an older Arch snapshot unless asked" {
  pinned 2026/10/27
  run update
  [ "$status" -ne 0 ]
  [[ $output == *"older than what is installed (nova 1.0.0beta.1, Arch snapshot 2026/10/27)"* ]]
  fails grep -q nova-update-apply "$CALLS"
}

@test "going back to a release whose packages are gone says so, and changes nothing" {
  pinned 2026/10/27
  stub curl 'printf 404'
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --allow-downgrade
  [ "$status" -ne 0 ]
  [[ $output == *"v1.0.0-beta.2's packages are no longer kept"* ]]
  [[ $output == *"nova recovery"* ]]
  fails grep -q nova-update-apply "$CALLS"
  grep -q '^curl .*https://example.org/repo/nova.db' "$CALLS"
  # Still there, or a bucket that cannot be asked: pacman has the last word.
  for answer in 200 ''; do
    stub curl "printf '$answer'"
    run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --allow-downgrade
    [ "$status" -eq 0 ]
    grep -q -- '^nova-update-apply .*--allow-downgrade' "$CALLS"
    : >"$CALLS"
  done
}

@test "a system pinned to no snapshot yet moves to the release's" {
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"Arch snapshot  unpinned -> 2026/10/19"* ]]
}

@test "stable machines reject candidate tags and pre-release flags from latest" {
  pkgver-set 1.0.0
  export NOVA_UPDATE_CACHE="$SCRATCH/cache" NOVA_UPDATE_CANDIDATES="$SCRATCH/candidates"
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; shift; done
    cp "$SCRATCH/latest.json" "$out"
    printf 200'
  for release in '{"tag_name":"v1.1.0-rc.1","prerelease":false}' '{"tag_name":"v1.1.0","prerelease":true}'; do
    echo "$release" >"$SCRATCH/latest.json"
    run "$REPO_ROOT/src/cli/bin/nova-update" --check
    [ "$status" -eq 0 ]
    [ "$output" = current ]
    [ ! -e "$NOVA_UPDATE_CACHE" ]
    run "$REPO_ROOT/src/cli/bin/nova-update" --yes
    [ "$status" -eq 0 ]
    [[ $output == *"No final Nova release is published yet"* ]]
  done
  # Nothing applied: the check asks only what a repair would do.
  [ -z "$(grep '^nova-update-apply' "$CALLS" | grep -vx 'nova-update-apply --repairs')" ]
  # The check offers a repair with no release to move to, so the run makes it,
  # and nothing else.
  printf '%s\n' "Installing this computer's graphics drivers: lib32-vulkan-intel" >"$SCRATCH/repairs"
  run "$REPO_ROOT/src/cli/bin/nova-update" --check
  [ "$output" = repair ]
  : >"$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes
  [ "$status" -eq 0 ]
  [[ $output == *"This computer needs a repair"* ]]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qx 'pkexec .*/nova-update-apply --repair --noconfirm' "$CALLS"
}

@test "an interrupted update retries even when its nova package is already installed" {
  pkgver-set 1.0.0beta.2
  printf '# nova-release: v1.0.0-beta.2\n' >"$NOVA_REPOFILE"
  printf 'old repo' >"$NOVA_REPOFILE.nova-prev"
  run update
  [ "$status" -eq 0 ]
  [[ $output == *"an earlier update did not finish"* ]]
  [[ $output == *"nova update --version v1.0.0-beta.2 --yes"* ]]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
}

@test "an unfinished update is finished with GitHub out of reach, from the release its pins name" {
  printf '# Managed by nova update; the next update rewrites this file.\n# nova-release: v1.0.0-beta.2\n# arch-date: 2026/10/19\nServer = https://archive.archlinux.org/repos/2026/10/19/$repo/os/$arch\n' >"$NOVA_MIRRORLIST"
  printf '# Managed by nova update; the next update rewrites this file.\n# nova-release: v1.0.0-beta.2\nServer = https://example.org/repo\n' >"$NOVA_REPOFILE"
  touch "$NOVA_REPOFILE.nova-prev"
  stub curl 'exit 7'
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes
  [[ $output == *"GitHub cannot be reached: finishing the update to v1.0.0-beta.2 from what this computer already has."* ]]
  grep -qx 'nova-update-apply --tag v1.0.0-beta.2 --version 1.0.0-beta.2 --arch-date 2026/10/19 --nova-repo https://example.org/repo --from v1.0.0-beta.2 --noconfirm' "$CALLS"
  # Asked for another release, it needs GitHub.
  : >"$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes --version 1.0.0-beta.3
  [ "$status" -eq 1 ]
  [[ $output == *"cannot reach GitHub"* ]]
  fails grep -q '^nova-update-apply --tag' "$CALLS"
  # Nothing unfinished: GitHub out of reach is said, as ever.
  rm "$NOVA_REPOFILE.nova-prev"
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes
  [ "$status" -eq 1 ]
  [[ $output == *"cannot reach GitHub"* ]]
}

@test "the latest-release shortcut also waits for unfinished boot checks" {
  pkgver-set 1.0.0beta.2
  mkdir -p "$NOVA_UPDATE_SYNC_DIR.nova-prev"
  serve_release release.toml release.toml.sig
  cp "$SCRATCH/release.toml" "$SCRATCH/served/release.toml"
  touch "$SCRATCH/served/release.toml.sig"
  stub gpg 'cat'
  stub gpgv
  export NOVA_UPDATE_KEY="$SCRATCH/key"
  touch "$NOVA_UPDATE_KEY"
  # The candidate list and its assets are the same release already installed.
  cat >"$SCRATCH/list.json" <<'JSON'
[{"tag_name":"v1.0.0-beta.2","draft":false,"assets":[{"name":"release.toml","browser_download_url":"https://dl.example.org/release.toml"},{"name":"release.toml.sig","browser_download_url":"https://dl.example.org/release.toml.sig"}]}]
JSON
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; url=$1; shift; done
    case $url in
      *"/releases?"*) cp "$SCRATCH/list.json" "$out" ;;
      https://dl.example.org/*) cp "$SCRATCH/served/${url##*/}" "$out" ;;
    esac
    printf 200'
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes
  [ "$status" -eq 0 ]
  [[ $output != *"Nova is up to date"* ]]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
}

@test "--check-boot runs the root half's boot check and nothing else" {
  stub nova-update-apply 'exit 3'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check-boot
  [ "$status" -eq 3 ]
  [ "$(cat "$CALLS")" = "pkexec $NOVA_UPDATE_APPLY --check-boot
nova-update-apply --check-boot" ]
}

# The root step's 2 is words it does not take; nova update's own 2 is an
# update declined, so the root step's is a failure, 1, in each of the three
# ways it runs it.
@test "the root step's usage error is a failure, 1, not a declined update" {
  stub nova-update-apply 'echo "nova update: unknown argument: --new" >&2; exit 2'
  run "$REPO_ROOT/src/cli/bin/nova-update" --check-boot
  [ "$status" -eq 1 ]
  run update
  [ "$status" -eq 1 ]
  [[ $output == *"nova update: unknown argument: --new"* ]]
  run settings_update
  [ "$status" -eq 1 ]
  [ "$(field state)" = '"failed"' ]
  [ "$(field error)" = '"unknown argument: --new"' ]
}

# --- Settings: nova update --status, with no terminal ---------------------------

settings_update() { # extra arguments
  "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --status "$SCRATCH/run/status.json" "$@"
}

field() { jq -c ".$1" "$SCRATCH/run/status.json"; }

@test "Settings: one authentication installs the release with the apps built for it" {
  export XDG_CACHE_HOME=$SCRATCH/cache
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  stub nova-update-apply 'pkgver-set 1.0.0beta.2
    echo "==> pacman -Su --noconfirm"
    echo "The running kernel was replaced: restart to finish the update."
    echo "Nova is now on v1.0.0-beta.2."'
  stub nova-notification-send
  run settings_update
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(field state)" = '"done"' ]
  [ "$(field progress)" = 100 ]
  [ "$(field version)" = '"1.0.0-beta.2"' ]
  [ "$(field restart)" = true ]
  [ "$(field apps)" = '["google-chrome"]' ]
  [ "$(field scope)" = '"all"' ]
  # Built first, then one root step for both, then remembered.
  [ "$(grep -oE '^(nova-apps-install --[a-z]+|pkexec)' "$CALLS" | paste -sd' ')" = \
    "nova-apps-install --build pkexec nova-apps-install --record" ]
  grep -qE "^pkexec $NOVA_UPDATE_APPLY --tag v1.0.0-beta.2 .*--noconfirm --package /var/cache/nova-apps-built/1000/google-chrome/google-chrome-141.0-1-x86_64.pkg.tar.zst\$" "$CALLS"
  grep -qx 'nova-apps-install --build .* --update --noconfirm' "$CALLS"
  grep -qx "nova-apps-install --record google-chrome $(printf a%.0s {1..40})" "$CALLS"
  grep -q '^nova-notification-send .*Restart to finish the update Nova 1.0.0-beta.2 is installed.' "$CALLS"
  # The shell last, after Settings has the result.
  [ "$(tail -n 1 "$CALLS")" = 'nova-restart-shell ' ]
  grep -q 'Nova is now on v1.0.0-beta.2.' "$SCRATCH/run/status.log"
  [ -z "$(ls "$XDG_CACHE_HOME/nova")" ]
}

@test "Nova alone: the release, with no app built and Flathub's left as they are" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  # In a terminal.
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --system-only
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -q '^nova-update-apply --tag v1.0.0-beta.2' "$CALLS"
  fails grep -q '^nova-apps-install' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
  # From Settings: the same, and the state says it was Nova alone.
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  run settings_update --system-only
  [ "$status" -eq 0 ]
  [ "$(field state)" = '"done"' ]
  [ "$(field scope)" = '"nova"' ]
  [ "$(field apps)" = '[]' ]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qE "^pkexec $NOVA_UPDATE_APPLY --tag v1.0.0-beta.2 .*--noconfirm\$" "$CALLS"
  fails grep -q '^nova-apps-install' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
}

@test "Nova alone, already current: a repair is its one root step, with no app" {
  pkgver-set 1.0.0beta.2
  printf '%s\n' "Removing NVIDIA drivers this computer cannot use: nvidia-utils" >"$SCRATCH/repairs"
  build_chrome
  run settings_update --system-only
  [ "$(field state)" = '"done"' ]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qE '^pkexec .*/nova-update-apply --repair --noconfirm$' "$CALLS"
  fails grep -q '^nova-apps-install' "$CALLS"
}

@test "the apps alone: Chrome and VS Code, then Flathub's, and the release left as it is" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  # In a terminal.
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --apps-only
  [ "$status" -eq 0 ]
  fails grep -q -- '--tag' "$CALLS"
  [ "$(grep -oE '^(nova-apps-install|flatpak update)' "$CALLS" | paste -sd' ')" = "nova-apps-install flatpak update" ]
  grep -qE '^nova-apps-install --update --result [^ ]+ --noconfirm$' "$CALLS"
  # From the App Center: one root step for the apps built, then Flathub's.
  : >"$CALLS"
  export XDG_CACHE_HOME=$SCRATCH/cache
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  # What the state says while the root step runs: the app it installs.
  stub pkexec 'cp "$SCRATCH/run/status.json" "$SCRATCH/during.json"; "$@"'
  run settings_update --apps-only
  [ "$status" -eq 0 ]
  [ "$(field state)" = '"done"' ]
  [ "$(field scope)" = '"apps"' ]
  [ "$(field apps)" = '["google-chrome","flathub"]' ]
  [ "$(field at)" = '[]' ]
  [ "$(jq -c '[.text, .at]' "$SCRATCH/during.json")" = '["Waiting for authentication",["google-chrome"]]' ]
  fails grep -q -- '--tag' "$CALLS"
  [ "$(grep -oE '^(nova-apps-install --[a-z]+|pkexec|flatpak update)' "$CALLS" | paste -sd' ')" = \
    "nova-apps-install --build pkexec nova-apps-install --record flatpak update" ]
  grep -qE "^pkexec $NOVA_UPDATE_APPLY --packages-only --package [^ ]+/google-chrome-141.0-1-x86_64.pkg.tar.zst\$" "$CALLS"
}

@test "the apps alone: one of Flathub's, in the installation that has it, and nothing else" {
  echo org.gimp.GIMP >"$SCRATCH/flatpak-system"
  echo org.inkscape.Inkscape >"$SCRATCH/flatpak-user"
  build_chrome
  run settings_update --apps-only --only org.gimp.GIMP
  [ "$status" -eq 0 ]
  [ "$(field state)" = '"done"' ]
  [ "$(field only)" = '"org.gimp.GIMP"' ]
  [ "$(field apps)" = '["org.gimp.GIMP"]' ]
  grep -qx 'flatpak update --system -y --noninteractive org.gimp.GIMP' "$CALLS"
  [ "$(grep -c '^flatpak update' "$CALLS")" -eq 1 ]
  fails grep -q '^nova-apps-install' "$CALLS"
  fails grep -q '^pkexec' "$CALLS"
  # One flatpak cannot update: named, why, and the App Center opened on it.
  : >"$CALLS"
  echo 1 >"$SCRATCH/flatpak-status"
  run settings_update --apps-only --only org.gimp.GIMP
  [ "$status" -eq 4 ]
  [ "$(field state)" = '"problems"' ]
  [ "$(field failed)" = '["org.gimp.GIMP"]' ]
  [ "$(field reasons)" = '{"org.gimp.GIMP":"Flathub could not update it"}' ]
  grep -q '^nova-notification-send .* -- org.gimp.GIMP could not be updated Flathub could not update it. Try again in the App Center. --exec nova-shell shell summon nova.store {"page":"updates"}$' "$CALLS"
  # In a terminal too.
  : >"$CALLS"; rm "$SCRATCH/flatpak-status"
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --only org.inkscape.Inkscape
  [ "$status" -eq 0 ]
  [ "$(grep '^flatpak update' "$CALLS")" = 'flatpak update --user -y --noninteractive org.inkscape.Inkscape' ]
  fails grep -q '^nova-apps-install' "$CALLS"
  # One no installation has fails.
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --only org.kde.krita
  [ "$status" -eq 4 ]
  [[ $output == *"org.kde.krita is not installed from Flathub"* ]]
}

@test "the apps alone: Chrome alone leaves Flathub's apps as they are" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  run settings_update --apps-only --only google-chrome
  [ "$(field state)" = '"done"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  grep -qx 'nova-apps-install --build .* --update --noconfirm --only google-chrome' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
  : >"$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --only google-chrome --yes
  grep -qE '^nova-apps-install --update --result [^ ]+ --only google-chrome --noconfirm$' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
}

@test "an app the root step refused, and one whose recipe could not be had: each with its reason" {
  stub nova-apps-install 'case $1 in --build)
    printf "built google-chrome %s %s\n" "$(printf a%.0s {1..40})" "$2/google-chrome-141.0-1-x86_64.pkg.tar.zst" >>"$2/result"
    echo "unreachable visual-studio-code-bin" >>"$2/result" ;; esac'
  stub nova-update-apply 'echo "nova update: this computer'"'"'s packages are older than its package lists: update Nova first" >&2; exit 1'
  run settings_update --apps-only
  [ "$(field state)" = '"failed"' ]
  [ "$(field failed)" = '["visual-studio-code-bin","google-chrome"]' ]
  [ "$(jq -r '.reasons["google-chrome"]' "$SCRATCH/run/status.json")" = "this computer's packages are older than its package lists: update Nova first" ]
  [ "$(jq -r '.reasons["visual-studio-code-bin"]' "$SCRATCH/run/status.json")" = "could not download its recipe from the AUR: check the connection" ]
  grep -q '^nova-notification-send .* -- VS Code and Chrome could not be updated This computer.s packages are older' "$CALLS"
}

@test "what the run is for, as asked: Nova and the apps go together or alone, never both alone" {
  run "$REPO_ROOT/src/cli/bin/nova-update" --system-only --apps-only
  [ "$status" -eq 1 ]
  [[ $output == *"--apps-only and --system-only"* ]]
  run "$REPO_ROOT/src/cli/bin/nova-update" --only google-chrome
  [ "$status" -eq 1 ]
  [[ $output == *"add --apps-only"* ]]
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --only firefox
  [ "$status" -eq 1 ]
  [[ $output == *"--only takes google-chrome, visual-studio-code-bin or a Flathub app's ID"* ]]
  run "$REPO_ROOT/src/cli/bin/nova-update" --apps-only --version v1.0.0
  [ "$status" -eq 1 ]
  [[ $output == *"--version moves Nova, which --apps-only leaves as it is"* ]]
  fails grep -q '^pkexec' "$CALLS"
}

@test "Settings: a dismissed authentication changes nothing and says so" {
  export XDG_CACHE_HOME=$SCRATCH/cache
  build_chrome
  stub pkexec 'exit 126'
  run settings_update
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '[]' ]
  fails grep -q -- '--record' "$CALLS"
  fails grep -q nova-restart-shell "$CALLS"
}

@test "Settings: a root step that fails says why" {
  stub nova-update-apply 'echo "nova update: pacman could not install v1.0.0-beta.2, and none of it went in: what pacman said is why. Nothing was changed." >&2; exit 1'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"failed"' ]
  [ "$(field error)" = '"pacman could not install v1.0.0-beta.2, and none of it went in: what pacman said is why. Nothing was changed."' ]
  # Its own full stop, and no second one.
  grep -qF -- '-- The update did not finish Pacman could not install v1.0.0-beta.2, and none of it went in: what pacman said is why. Nothing was changed. --exec' "$CALLS"
}

# A later release's root step, which this one runs after pacman puts it in,
# says its errors under its own name, once no system updates from rc.17.
@test "Settings: a later release's root step, under its own name, says why too" {
  stub nova-update-apply 'echo "nova-update-apply: pacman failed; check its output above." >&2; exit 1'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"failed"' ]
  [ "$(field error)" = '"pacman failed; check its output above."' ]
}

@test "Settings: what stops it before the root step says why, also with the window closed" {
  printf 'version = "1.0.0-beta.2"\narch_date = "yesterday"\n' >"$SCRATCH/release.toml"
  stub nova-notification-send
  run settings_update
  [ "$status" -ne 0 ]
  [ "$(field state)" = '"failed"' ]
  [[ $(field error) == *"bad arch_date"* ]]
  fails grep -q pkexec "$CALLS"
  [ "$(grep -c '^nova-notification-send .*The update did not finish Release.toml has a bad arch_date' "$CALLS")" -eq 1 ]
}

@test "Settings: building one reviewed app, the other still waits for its review" {
  mkdir -p "$SCRATCH/run"
  echo '{"state":"done","held":["google-chrome","visual-studio-code-bin"]}' >"$SCRATCH/run/status.json"
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  run settings_update --apps-only --only google-chrome --approve "google-chrome=$(printf b%.0s {1..40})"
  [ "$(field state)" = '"done"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  [ "$(field held)" = '["visual-studio-code-bin"]' ]
}

@test "Settings: an app whose recipe changed waits, says nothing, and nothing else is asked" {
  pkgver-set 1.0.0beta.2
  stub nova-apps-install 'case $1 in --build) echo "held visual-studio-code-bin" >>"$2/result" ;; esac'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"done"' ]
  [ "$(field held)" = '["visual-studio-code-bin"]' ]
  fails grep -q pkexec "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "Settings: Nova already current, with nothing else to do, says nothing" {
  pkgver-set 1.0.0beta.2
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"done"' ]
  fails grep -q pkexec "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "Settings: with Nova current, a repair goes in the one root step with the apps" {
  pkgver-set 1.0.0beta.2
  printf '%s\n' "Removing NVIDIA drivers this computer cannot use: nvidia-utils" >"$SCRATCH/repairs"
  export XDG_CACHE_HOME=$SCRATCH/cache
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"done"' ]
  [ "$(grep -c '^pkexec' "$CALLS")" -eq 1 ]
  grep -qE '^pkexec .*/nova-update-apply --repair --noconfirm --package [^ ]+/google-chrome-141.0-1-x86_64.pkg.tar.zst$' "$CALLS"
}

@test "Settings: with Nova current, an app updated is in the state, and not a notification" {
  pkgver-set 1.0.0beta.2
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"done"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  fails grep -q '^nova-notification-send' "$CALLS"
}

@test "Settings: Flathub's apps updated last, and named when they could not be" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  run settings_update
  [ "$(field state)" = '"done"' ]
  grep -qx 'flatpak update --user -y --noninteractive' "$CALLS"
  echo 1 >"$SCRATCH/flatpak-status"
  run settings_update
  [ "$(field state)" = '"problems"' ]
  [ "$(field failed)" = '["flathub"]' ]
}

@test "Settings: the session's services move right after the root step, before the apps and Flathub, and once" {
  export XDG_CACHE_HOME=$SCRATCH/cache
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  run settings_update
  [ "$(field state)" = '"done"' ]
  [ "$(grep -oE '^(pkexec|nova-session-settle|nova-apps-install --record|flatpak update|nova-restart-shell)' "$CALLS" | paste -sd,)" = \
    "pkexec,nova-session-settle,nova-apps-install --record,flatpak update,nova-restart-shell" ]
}

@test "Settings: a release that went in moves the session's services even when the rest failed" {
  stub nova-update-apply 'pkgver-set 1.0.0beta.2; exit 3'
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"failed"' ]
  [ "$(grep -c '^nova-session-settle' "$CALLS")" = 1 ]
}

@test "Settings: nothing installed, the session's services are left alone" {
  stub pkexec 'exit 126'
  run settings_update
  [ "$(field state)" = '"cancelled"' ]
  fails grep -q nova-session-settle "$CALLS"
}

@test "Settings: Nova installed with no restart to wait for says nothing" {
  stub nova-notification-send
  run settings_update
  [ "$(field state)" = '"done"' ]
  [ "$(field version)" = '"1.0.0-beta.2"' ]
  [ "$(field restart)" = false ]
  fails grep -q nova-notification-send "$CALLS"
}

@test "Settings: a reviewed app alone, approved for its commit" {
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  run settings_update --apps-only --only google-chrome --approve "google-chrome=$(printf b%.0s {1..40})"
  [ "$(field state)" = '"done"' ]
  grep -qx "nova-apps-install --build .* --update --noconfirm --only google-chrome --approve google-chrome=$(printf b%.0s {1..40})" "$CALLS"
  grep -qE "^pkexec $NOVA_UPDATE_APPLY --packages-only --package [^ ]+/google-chrome-141.0-1-x86_64.pkg.tar.zst\$" "$CALLS"
  fails grep -q -- '--tag' "$CALLS"
}

@test "Settings: an app that did not go in is not remembered as built, and the run has problems" {
  build_chrome
  stub nova-update-apply 'pkgver-set 1.0.0beta.2; exit 4'
  run settings_update
  [ "$status" -eq 4 ]
  [ "$(field state)" = '"problems"' ]
  [ "$(field failed)" = '["google-chrome"]' ]
  [ "$(field progress)" = 100 ]
  fails grep -q -- '--record' "$CALLS"
  [ "$(field reasons)" = '{"google-chrome":"it did not go in"}' ]
  # Where the app is tried again: the App Center.
  grep -qx "nova-notification-send -u normal -g 󰚰 -- Chrome could not be updated It did not go in. Try again in the App Center. --exec nova-shell shell summon nova.store {\"page\":\"updates\"}" "$CALLS"
}

@test "Settings: an app that did not build, beside a release that waits for a restart, says both" {
  stub nova-apps-install 'case $1 in --build) echo "failed visual-studio-code-bin" >>"$2/result" ;; esac'
  stub nova-update-apply 'pkgver-set 1.0.0beta.2
    echo "The running kernel was replaced: restart to finish the update."'
  run settings_update
  [ "$status" -eq 4 ]
  [ "$(field state)" = '"problems"' ]
  [ "$(field restart)" = true ]
  [ "$(field reasons)" = '{"visual-studio-code-bin":"it could not be built"}' ]
  # The restart first, in Settings, where the notification opens.
  grep -qx '^nova-notification-send -u normal -g 󰚰 -- VS Code could not be updated Nova 1.0.0-beta.2 is installed: restart to finish it. It could not be built. Try again in the App Center. --exec nova-shell shell summon nova.settings {"page":"updates"}' "$CALLS"
  # Nova itself is in: the shell moves onto it all the same.
  [ "$(tail -n 1 "$CALLS")" = 'nova-restart-shell ' ]
}

@test "Settings: a run that ends ends as nova update would in a terminal" {
  run settings_update
  [ "$status" -eq 0 ]
  pkgver-set 1.0.0beta.1
  stub nova-update-apply 'exit 3'
  run settings_update
  [ "$status" -eq 3 ]
  stub pkexec 'exit 126'
  run settings_update
  [ "$status" -eq 2 ]
}

@test "Settings: the root step speaks English, as how far it is reads its lines" {
  # pacman's lines are translated; the progress reads the English ones.
  stub pkexec 'echo "LC_ALL=$LC_ALL" >"$SCRATCH/locale"; "$@"'
  LANG=it_IT.UTF-8 LANGUAGE=it run settings_update
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/locale")" = "LC_ALL=C.UTF-8" ]
}

@test "Settings: how far it is follows the steps and pacman's packages" {
  STATUS=$SCRATCH/status.json
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-update"
  status_write() { echo "$st_progress $st_text" >>"$SCRATCH/progress"; }
  release_flags=(--tag v1.0.0)
  track >/dev/null <<'OUT'
==> Taking the pre-update snapshot
==> Updating the keyrings
==> pacman -Su --noconfirm
Packages (4) a-1-1  b-1-1  c-1-1  d-1-1
 a-1-1-x86_64 downloading...
 b-1-1-x86_64 downloading...
:: Processing package changes...
upgrading a...
upgrading b...
installing c...
removing d...
:: Running post-transaction hooks...
(1/2) Arming ConditionNeedsUpdate...
(2/2) Building the boot images...
==> Installing google-chrome
Packages (1) google-chrome-141.0-1
installing google-chrome...
==> Checking the boot entries
The NVIDIA driver was updated: restart to finish the update.
OUT
  [ "$(cut -d' ' -f1 "$SCRATCH/progress" | paste -sd' ')" = "1 3 5 13 22 50 61 71 82 82 87 92 93 97" ]
  grep -qx '50 Installing' "$SCRATCH/progress"
  grep -qx '87 Finishing' "$SCRATCH/progress"
  [ "$st_restart" = 1 ]
}

@test "the App Center's build that hangs is stopped: the app says why, and the service is free again" {
  export NOVA_UPDATE_BUILD_STALL=2
  stub nova-apps-install '[[ $1 == --build ]] || exit 0; echo "==> google-chrome"; sleep 60 & echo $! >"$SCRATCH/sleep"; wait'
  run settings_update --apps-only
  [ "$status" -eq 4 ]
  [ "$(field state)" = '"problems"' ]
  [ "$(field failed)" = '["google-chrome"]' ]
  [ "$(jq -r '.reasons["google-chrome"]' "$SCRATCH/run/status.json")" = "its build stopped: nothing happened for 2 seconds" ]
  fails running "$(cat "$SCRATCH/sleep")"
}

@test "Settings: building says which app it is at, not what makepkg is at" {
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-update"
  STATUS=$SCRATCH/status.json
  status_write() { echo "$st_progress $st_text: ${st_at[*]}" >>"$SCRATCH/progress"; }
  stub nova-apps-install 'echo "==> google-chrome"; echo "==> Making package: google-chrome 141.0-1" >&2
    echo "==> Retrieving sources..." >&2; echo "==> visual-studio-code-bin"'
  APPS=$SCRATCH/bin/nova-apps-install
  local -a packages=() built=()
  build_apps >/dev/null
  [ "$(cat "$SCRATCH/progress")" = "-1 Building: google-chrome
-1 Building: visual-studio-code-bin" ]
}

@test "nova-update-run starts it as a user service of its own, one at a time" {
  export XDG_RUNTIME_DIR=$SCRATCH/xdg
  stub systemctl 'exit 3'
  stub systemd-run
  run "$REPO_ROOT/src/cli/bin/nova-update-run" --apps-install
  [ "$status" -eq 0 ]
  grep -qx "systemd-run --user --quiet --collect --unit=nova-update --service-type=exec --setenv=PATH=$PATH -- $REPO_ROOT/src/cli/bin/nova-update --status $XDG_RUNTIME_DIR/nova/update/status.json --apps-install" "$CALLS"
  # The apps' runs keep a file of their own, so that one never hides how
  # Nova's ended.
  : >"$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update-run" --apps-only --only google-chrome
  grep -qx "systemd-run .* -- $REPO_ROOT/src/cli/bin/nova-update --status $XDG_RUNTIME_DIR/nova/update/apps.json --apps-only --only google-chrome" "$CALLS"
  : >"$CALLS"
  stub systemctl
  run "$REPO_ROOT/src/cli/bin/nova-update-run"
  [ "$status" -eq 0 ]
  fails grep -q systemd-run "$CALLS"
}

@test "nova-update-run --stop asks the run to stop, and does nothing with none running" {
  stub systemctl
  run "$REPO_ROOT/src/cli/bin/nova-update-run" --stop
  [ "$status" -eq 0 ]
  grep -qx 'systemctl --user kill --kill-whom=main --signal=SIGUSR1 nova-update.service' "$CALLS"
  : >"$CALLS"
  stub systemctl 'exit 3'
  run "$REPO_ROOT/src/cli/bin/nova-update-run" --stop
  [ "$status" -eq 0 ]
  fails grep -q -- '--signal' "$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update-run" --stop --apps-only
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-update-run --stop" ]]
}

# The App Center's Stop, as nova-update-run --stop sends it: SIGUSR1 to the
# run, once <file> says it got that far. Its exit status; 99 when it had not
# ended 10 seconds after Stop, where what it stops goes on for a minute
# (the stubs' sleep 60) or for ever (a wait), and is then ended, all of it
# (in a session of its own), so that the test fails at once.
stop_run() { # file arguments...
  local file=$1 pid status=0
  shift
  setsid "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --status "$SCRATCH/run/status.json" "$@" &
  pid=$!
  for _ in $(seq 100); do [[ ! -e $file ]] || break; sleep 0.1; done
  [ -e "$file" ] || return 97
  kill -USR1 "$pid" || return 98
  for _ in $(seq 100); do running "$pid" || break; sleep 0.1; done
  if running "$pid"; then
    echo "still running 10 seconds after Stop" >&2
    kill -KILL -- "-$pid"
    [[ ! -e $SCRATCH/sleep ]] || kill -KILL "$(cat "$SCRATCH/sleep")" 2>/dev/null || true
    wait "$pid" || true
    return 99
  fi
  wait "$pid" || status=$?
  return "$status"
}

@test "the App Center's Stop ends the apps' build at once: nothing built goes in, no password, and nothing failed" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  # Chrome built, then VS Code under way.
  stub nova-apps-install '[[ $1 == --build ]] || exit 0
    printf "built google-chrome %s %s\n" "$(printf a%.0s {1..40})" "$2/google-chrome-141.0-1-x86_64.pkg.tar.zst" >>"$2/result"
    echo "==> visual-studio-code-bin"; sleep 60 & echo $! >"$SCRATCH/sleep"; touch "$SCRATCH/building"; wait'
  local status=0
  stop_run "$SCRATCH/building" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '[]' ]
  [ "$(field failed)" = '[]' ]
  [ "$(field at)" = '[]' ]
  fails grep -q '^pkexec' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
  fails grep -q '^nova-notification-send' "$CALLS"
  fails running "$(cat "$SCRATCH/sleep")"
  grep -qF "nova-update: the apps' build was stopped, as asked (at VS Code)" "$SCRATCH/run/status.log"
}

@test "the App Center's Stop ends Flathub's download, and what went in before it is said" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  printf '#!/bin/bash\nif [[ $1 == list ]]; then cat "$SCRATCH/flatpak-${2#--}" 2>/dev/null; exit 0; fi\necho "flatpak $*" >>"$CALLS"\n[[ $1 == update ]] || exit 0\necho $$ >"$SCRATCH/sleep"; touch "$SCRATCH/downloading"\nexec sleep 60\n' \
    >"$SCRATCH/bin/flatpak"
  local status=0
  stop_run "$SCRATCH/downloading" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  [ "$(field failed)" = '[]' ]
  [ "$(grep -c '^flatpak' "$CALLS")" -eq 1 ]
  fails running "$(cat "$SCRATCH/sleep")"
}

# A Stop as Flathub's step begins, as the drivers' GL is looked up: seen
# before flatpak starts, which then never does. TERM is ignored in the run,
# and so in all it starts, for this test alone: a flatpak started and ended
# at once (Stop's check as it starts) is then still seen.
@test "the App Center's Stop just before Flathub's download starts no flatpak" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  stub nova-apps-install
  stub nova-flatpak-gl 'touch "$SCRATCH/drivers"; /usr/bin/sleep 1'
  local status=0
  (trap '' TERM; stop_run "$SCRATCH/drivers" --apps-only) || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field failed)" = '[]' ]
  grep -q '^nova-flatpak-gl' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
}

# A Stop that comes once that look is past, but before the run knows the
# download's PID, finds none to end: the download is ended as it starts.
# No signal falls there at will, so a DEBUG trap stands in for Stop's
# trap, at the line that keeps the PID, in a shell of its own.
@test "the App Center's Stop as Flathub's download starts, before its PID is known, ends it" {
  cat >"$SCRATCH/starting" <<'SH'
source "$1/src/cli/bin/nova-update"
stop_watch=1
set -o functrace
trap '[[ $BASH_COMMAND != "child=\$!" ]] || stop_asked=1' DEBUG
stoppable bash -c 'sleep 2; touch "$0"' "$2/downloaded" </dev/null >/dev/null 2>&1
SH
  run bash "$SCRATCH/starting" "$REPO_ROOT" "$SCRATCH"
  [ "$status" -eq 143 ]
  [ ! -e "$SCRATCH/downloaded" ]
}

@test "the App Center's Stop never cuts a root step short: it goes through, and Flathub's are left" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  # The password given: pkexec is root's, and refuses your TERM (EPERM),
  # which ignoring it stands in for.
  stub pkexec 'trap "" TERM; touch "$SCRATCH/installing"; sleep 2; echo "==> pacman -U"; touch "$SCRATCH/installed"; "$@"'
  local status=0
  stop_run "$SCRATCH/installing" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ -e "$SCRATCH/installed" ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  grep -qx "nova-apps-install --record google-chrome $(printf a%.0s {1..40})" "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
}

@test "the App Center's Stop takes back the password asked for: pkexec is ended, and nothing goes in" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  # Asking: pkexec's real user ID is yours until the password is given.
  stub pkexec 'echo $$ >"$SCRATCH/sleep"; touch "$SCRATCH/asking"; exec sleep 60'
  local status=0
  stop_run "$SCRATCH/asking" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '[]' ]
  [ "$(field failed)" = '[]' ]
  fails running "$(cat "$SCRATCH/sleep")"
  fails grep -q '^nova-update-apply' "$CALLS"
  fails grep -q -- '--record' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
  fails grep -q '^nova-notification-send' "$CALLS"
  # Where Stop and pkexec met, gone.
  [ -z "$(find "$SCRATCH/run" -name 'asking.*')" ]
}

@test "the App Center's Stop between the build and the password: none is asked for" {
  build_chrome
  # Stop comes as the root step is made ready: just before it, the version
  # of nova installed is read from pacman's database (nova-pacman-local),
  # here through a library that wraps that read.
  cat >"$SCRATCH/pacman-local-lib" <<EOF
source "$REPO_ROOT/src/cli/nova-pacman-local"
eval "real_\$(declare -f pacman_local_version)"
pacman_local_version() {
  [[ \$1 != nova ]] || { touch "$SCRATCH/readying"; /usr/bin/sleep 1; }
  real_pacman_local_version "\$@"
}
EOF
  export NOVA_PACMAN_LOCAL=$SCRATCH/pacman-local-lib
  stub pacman 'case $2 in google-chrome) echo "google-chrome 140.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  local status=0
  stop_run "$SCRATCH/readying" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '[]' ]
  [ "$(field failed)" = '[]' ]
  fails grep -q '^pkexec' "$CALLS"
}

@test "the App Center's Stop as the password's step is set up: none is asked for" {
  build_chrome
  # Stop comes as the run makes the file where Stop and pkexec meet.
  stub mktemp '[[ $* != *asking.* ]] || { touch "$SCRATCH/meeting"; /usr/bin/sleep 1; }; exec /usr/bin/mktemp "$@"'
  local status=0
  stop_run "$SCRATCH/meeting" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  fails grep -q '^pkexec' "$CALLS"
  [ -z "$(find "$SCRATCH/run" -name 'asking.*')" ]
}

# A Stop whose trap runs once the run has looked at stop_asked, and before
# the step has written its PID, finds no PID to end: the step finds the
# "stop" it wrote, and asks for no password.
@test "the App Center's Stop that the password's step finds where they meet: none is asked for" {
  build_chrome
  # The file made with Stop's line in it already, as such a Stop leaves it.
  stub mktemp 'f=$(/usr/bin/mktemp "$@") || exit; [[ $* != *asking.* ]] || echo stop >"$f"; echo "$f"'
  local status=0
  "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --status "$SCRATCH/run/status.json" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '[]' ]
  [ "$(field failed)" = '[]' ]
  grep -q '^mktemp .*asking\.' "$CALLS"
  fails grep -q '^pkexec' "$CALLS"
  [ -z "$(find "$SCRATCH/run" -name 'asking.*')" ]
}

@test "the App Center's Stop as the password's step ends leaves no file behind" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  build_chrome
  stub pacman 'case $2 in google-chrome) echo "google-chrome 141.0-1" ;; *) echo "nova $(cat "$PKGVER")-1" ;; esac'
  # Stop comes as the file where Stop and pkexec met is removed: from the
  # rm that removes it, to the run (its parent), as it ends. On the run's
  # PATH alone: bats's own rm must still be found once the scratch is gone.
  mkdir "$SCRATCH/hook"
  printf '#!/bin/bash\n/usr/bin/rm "$@" || exit\n[[ $* != *asking.* ]] || { echo "rm $*" >>"$CALLS"; kill -USR1 "$PPID"; }\n' >"$SCRATCH/hook/rm"
  chmod +x "$SCRATCH/hook/rm"
  local status=0
  PATH="$SCRATCH/hook:$PATH" "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --status "$SCRATCH/run/status.json" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field apps)" = '["google-chrome"]' ]
  grep -q '^rm .*asking\.' "$CALLS"
  fails grep -q '^flatpak update' "$CALLS"
  [ -z "$(find "$SCRATCH/run" -name 'asking.*')" ]
}

@test "a Stop that comes as Nova's own run starts is no notice to it either" {
  stub nova-update-apply 'echo 1.0.0beta.2 >"$PKGVER"'
  # Stop comes as the run starts: at its first command (dirname, as it
  # finds where it is), before it has read its arguments. It waits ten
  # seconds at most, so that a test that fails before it says go (a run
  # that ended at Stop) leaves nothing that holds bats up.
  stub dirname 'touch "$SCRATCH/starting"
    for _ in $(/usr/bin/seq 200); do [[ ! -e $SCRATCH/go ]] || break; /usr/bin/sleep 0.05; done
    exec /usr/bin/dirname "$@"'
  "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --status "$SCRATCH/run/status.json" --system-only &
  local pid=$! status=0
  for _ in $(seq 100); do [[ ! -e $SCRATCH/starting ]] || break; sleep 0.1; done
  [ -e "$SCRATCH/starting" ]
  kill -USR1 "$pid"
  touch "$SCRATCH/go"
  wait "$pid" || status=$?
  [ "$status" -eq 0 ]
  [ "$(field state)" = '"done"' ]
  [ "$(cat "$PKGVER")" = 1.0.0beta.2 ]
}

@test "Nova's own run takes no notice of the App Center's Stop" {
  stub nova-update-apply 'touch "$SCRATCH/installing"; sleep 2; echo 1.0.0beta.2 >"$PKGVER"'
  local status=0
  stop_run "$SCRATCH/installing" --system-only || status=$?
  [ "$status" -eq 0 ]
  [ "$(field state)" = '"done"' ]
  [ "$(cat "$PKGVER")" = 1.0.0beta.2 ]
}

# Flathub's automatic update under way for the next <n> looks (forever, with
# none), as systemctl shows its oneshot unit: "activating". Each look said in
# $SCRATCH/looked, and the state as it was then copied to $SCRATCH/during.json.
autoupdating() { # [n]
  echo "${1:-1000000}" >"$SCRATCH/autoupdating"
  stub systemctl '[[ $* == *"--property=ActiveState --value nova-apps-autoupdate.service" ]] || exit 3
    n=$(cat "$SCRATCH/autoupdating" 2>/dev/null || echo 0)
    if (( n > 0 )); then
      echo $((n - 1)) >"$SCRATCH/autoupdating"; touch "$SCRATCH/looked"
      [[ ! -e $SCRATCH/run/status.json ]] || cp "$SCRATCH/run/status.json" "$SCRATCH/during.json"
      echo activating
    else
      echo inactive
    fi'
}

@test "nova update waits for Flathub's automatic update under way, and says so" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  autoupdating 2
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --apps-only
  [ "$status" -eq 0 ]
  [[ $output == *"Flathub's apps are being updated by themselves: waiting for that to end."* ]]
  [ "$(cat "$SCRATCH/autoupdating")" = 0 ]
  [ "$(grep -oE '^(systemctl --user show|flatpak update)' "$CALLS" | uniq | paste -sd,)" = "systemctl --user show,flatpak update" ]
  # None under way: nothing said, nothing waited for.
  : >"$CALLS"
  run "$REPO_ROOT/src/cli/bin/nova-update" --release-file "$SCRATCH/release.toml" --yes --apps-only
  [[ $output != *"waiting"* ]]
  grep -q '^flatpak update' "$CALLS"
}

@test "the App Center's run waits for Flathub's automatic update too, and says so on the app's row" {
  echo org.gimp.GIMP >"$SCRATCH/flatpak-user"
  autoupdating 2
  run settings_update --apps-only --only org.gimp.GIMP
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.text, .at]' "$SCRATCH/during.json")" = '["Waiting for Flathub'"'"'s automatic update",["org.gimp.GIMP"]]' ]
  [ "$(field state)" = '"done"' ]
  [ "$(field apps)" = '["org.gimp.GIMP"]' ]
  grep -qx 'flatpak update --user -y --noninteractive org.gimp.GIMP' "$CALLS"
}

@test "the App Center's Stop ends the wait for Flathub's automatic update" {
  echo app/org.gimp.GIMP/x86_64/stable >"$SCRATCH/flatpak-user"
  stub nova-apps-install
  autoupdating
  local status=0
  stop_run "$SCRATCH/looked" --apps-only || status=$?
  [ "$status" -eq 2 ]
  [ "$(field state)" = '"cancelled"' ]
  [ "$(field failed)" = '[]' ]
  fails grep -q '^flatpak update' "$CALLS"
}

@test "a reason is ended as a sentence as Settings ends it: trailing space trimmed, its own stop kept" {
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-update"
  [ "$(sentence "nothing was changed")" = "nothing was changed." ]
  [ "$(sentence "Nothing was changed.")" = "Nothing was changed." ]
  [ "$(sentence "Do not restart!  ")" = "Do not restart!" ]
  [ "$(sentence "is it in?")" = "is it in?" ]
  [ "$(sentence "and so on…")" = "and so on…" ]
  [ "$(sentence "two words "$'\n')" = "two words." ]
}

@test "a battery too low for the update is said before a password is asked for, in Settings too" {
  echo "nova update: the battery is at 12%, too low to begin an update, which a battery that runs out would leave half done: plug in a charger, any will do, and update then. Nothing was changed." >"$SCRATCH/power"
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes --release-file "$SCRATCH/release.toml"
  [ "$status" -eq 1 ]
  [[ $output == *"nova-update: the battery is at 12%, too low to begin an update"* ]]
  fails grep -q '^pkexec' "$CALLS"
  grep -qx 'nova-update-apply --check-power' "$CALLS"
  # A later release's root step says it under its own name.
  sed -i 's/^nova update: /nova-update-apply: /' "$SCRATCH/power"
  run "$REPO_ROOT/src/cli/bin/nova-update" --yes --release-file "$SCRATCH/release.toml"
  [[ $output == *"nova-update: the battery is at 12%, too low to begin an update"* ]]
  run "$REPO_ROOT/src/cli/bin/nova-update" --status "$SCRATCH/st/status.json" --release-file "$SCRATCH/release.toml"
  [ "$status" -eq 1 ]
  [ "$(jq -r .state "$SCRATCH/st/status.json")" = failed ]
  [[ $(jq -r .error "$SCRATCH/st/status.json") == "the battery is at 12%, too low to begin an update"* ]]
  fails grep -q '^pkexec' "$CALLS"
}

@test "where the battery runs out is read through nova battery empty, and handed on to both battery checks" {
  run update
  [ "$status" -eq 0 ]
  grep -qx 'nova-update-apply --check-power' "$CALLS"
  fails grep -q -- '--battery-empty' "$CALLS"
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  echo 11 >"$SCRATCH/empty"
  run update
  [ "$status" -eq 0 ]
  grep -qx 'nova-battery empty' "$CALLS"
  grep -qx 'nova-update-apply --check-power --battery-empty 11' "$CALLS"
  grep -qE '^nova-update-apply --tag v1\.0\.0-beta\.2 .*--battery-empty 11( |$)' "$CALLS"
  # What nova battery empty says that is no point goes nowhere.
  : >"$CALLS"; pkgver-set 1.0.0beta.1
  echo 'no battery' >"$SCRATCH/empty"
  run update
  [ "$status" -eq 0 ]
  fails grep -q -- '--battery-empty' "$CALLS"
}
