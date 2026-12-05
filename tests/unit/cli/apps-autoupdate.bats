#!/usr/bin/env bats
# nova apps autoupdate: the App Center's "Update Flathub apps automatically",
# and the daily run of its timer, against a stubbed flatpak, NetworkManager,
# polkit and systemd.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_CONFIG_HOME=$SCRATCH/config XDG_STATE_HOME=$SCRATCH/state
  export CALLS=$SCRATCH/calls NOVA_UPDATE_LOCK=$SCRATCH/nova-update.lock
  mkdir -p "$HOME" "$SCRATCH/bin"
  : >"$CALLS"
  # Each installation's apps, from a file; each call said.
  echo org.gimp.GIMP >"$SCRATCH/flatpak-user"
  echo org.kde.krita >"$SCRATCH/flatpak-system"
  stub flatpak 'echo "flatpak $* GL=${FLATPAK_GL_DRIVERS:-}" >>"$CALLS"
    case $1 in
      list) cat "$SCRATCH/flatpak-${2#--}" 2>/dev/null ;;
      update)
        # The language it would speak in.
        echo "${LC_ALL:-}" >>"$SCRATCH/flatpak-lc"
        # What it says as it fails, and what it leaves: the network gone.
        [[ ! -e $SCRATCH/flatpak-says ]] || cat "$SCRATCH/flatpak-says" >&2
        [[ ! -e $SCRATCH/flatpak-leaves ]] || cp "$SCRATCH/flatpak-leaves" "$SCRATCH/network"
        [[ ! -e $SCRATCH/flatpak-fails ]] ;;
    esac'
  stub nova-flatpak-gl 'echo nvidia-620-73-04'
  # Online, not metered, unless a test writes otherwise.
  stub busctl 'case $6 in State) echo "u $(cat "$SCRATCH/network" 2>/dev/null || echo 70)" ;; Metered) echo "u $(cat "$SCRATCH/metered" 2>/dev/null || echo 4)" ;; esac'
  stub systemctl '[[ -e $SCRATCH/service-active ]]'
  stub nova-session-pgrep '[[ -e $SCRATCH/terminal-update ]]'
  # polkit: every action of flatpak's allowed with no password, but those
  # named in $SCRATCH/denied.
  stub pkcheck 'action=$2; ! grep -qx "${action##*.}" "$SCRATCH/denied" 2>/dev/null'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

autoupdate() { "$REPO_ROOT/src/cli/bin/nova-apps-autoupdate" "$@"; }

@test "on unless turned off, for this account; on and off turn it so" {
  run autoupdate
  [ "$status" -eq 0 ]
  [ "$output" = on ]
  autoupdate off
  [ "$(cat "$XDG_CONFIG_HOME/nova/flathub-auto-update")" = off ]
  run autoupdate
  [ "$output" = off ]
  autoupdate on
  run autoupdate
  [ "$output" = on ]
  run autoupdate maybe
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-apps-autoupdate [on | off | --run]" ]
  run autoupdate on off
  [ "$status" -eq 2 ]
}

@test "a run updates both installations' apps with the drivers' GL, clears what is unused, and waits a day" {
  run autoupdate --run
  [ "$status" -eq 0 ]
  grep -qx 'flatpak update --user -y --noninteractive GL=nvidia-620-73-04' "$CALLS"
  grep -qx 'flatpak update --system -y --noninteractive GL=nvidia-620-73-04' "$CALLS"
  grep -qx 'flatpak uninstall --user -y --noninteractive --unused GL=nvidia-620-73-04' "$CALLS"
  grep -qx 'flatpak uninstall --system -y --noninteractive --unused GL=nvidia-620-73-04' "$CALLS"
  [[ $(cat "$XDG_STATE_HOME/nova/flathub-auto-updated") =~ ^[0-9]+$ ]]
  # The next run, the same day: nothing.
  : >"$CALLS"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
  # A day on.
  echo $(($(date +%s) - 72001)) >"$XDG_STATE_HOME/nova/flathub-auto-updated"
  run autoupdate --run
  grep -q '^flatpak update --user' "$CALLS"
  # An installation with no app is not asked to update.
  : >"$CALLS"; : >"$SCRATCH/flatpak-system"; rm "$XDG_STATE_HOME/nova/flathub-auto-updated"
  run autoupdate --run
  fails grep -q '^flatpak update --system' "$CALLS"
}

@test "a day kept with a time ahead of now holds no update off" {
  # Written while the clock was a day ahead, and put right since: it would
  # hold every update off until the clock came to it.
  mkdir -p "$XDG_STATE_HOME/nova"
  echo $(($(date +%s) + 86400)) >"$XDG_STATE_HOME/nova/flathub-auto-updated"
  run autoupdate --run
  [ "$status" -eq 0 ]
  grep -q '^flatpak update --user' "$CALLS"
  [ "$(cat "$XDG_STATE_HOME/nova/flathub-auto-updated")" -le "$(date +%s)" ]
}

@test "turned off, a run does nothing" {
  autoupdate off
  run autoupdate --run
  [ "$status" -eq 0 ]
  fails grep -q '^flatpak update' "$CALLS"
  [[ $output == *"off: Flathub's apps are updated in the App Center"* ]]
}

@test "not offline, not on a metered connection, not while Nova's update runs: a later run does it" {
  echo 20 >"$SCRATCH/network"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [[ $output == *"the computer is offline"* ]]
  rm "$SCRATCH/network"; echo 3 >"$SCRATCH/metered"
  run autoupdate --run
  [[ $output == *"the connection is metered"* ]]
  rm "$SCRATCH/metered"; touch "$SCRATCH/service-active"
  run autoupdate --run
  [[ $output == *"Nova is being updated"* ]]
  rm "$SCRATCH/service-active"; touch "$SCRATCH/terminal-update"
  run autoupdate --run
  [[ $output == *"Nova is being updated"* ]]
  rm "$SCRATCH/terminal-update"
  # The root step's lock, held: seen without taking it. Its holder lives on
  # while it holds it (flock -o, waiting on a FIFO): in a PID namespace of
  # its own, as the sealed checks run, /proc/locks leaves out a lock whose
  # owner has exited.
  local holder ino
  mkfifo "$SCRATCH/release"
  flock -o "$NOVA_UPDATE_LOCK" cat "$SCRATCH/release" >/dev/null 2>&1 3>&- &
  holder=$!
  ino=$(stat -c %i "$NOVA_UPDATE_LOCK" 2>/dev/null || echo none)
  for _ in $(seq 100); do
    grep -q ":$ino " /proc/locks && break
    sleep 0.05
    ino=$(stat -c %i "$NOVA_UPDATE_LOCK" 2>/dev/null || echo none)
  done
  run autoupdate --run
  echo >"$SCRATCH/release"
  wait "$holder"
  [[ $output == *"Nova is being updated"* ]]
  fails grep -q '^flatpak update' "$CALLS"
  [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
  # Free again, with no NetworkManager to ask: it goes.
  stub busctl 'exit 1'
  run autoupdate --run
  grep -q '^flatpak update --user' "$CALLS"
}

@test "the system's apps wait where polkit would ask for a password, and so does their clean-up" {
  printf '%s\n' app-uninstall runtime-uninstall >"$SCRATCH/denied"
  run autoupdate --run
  [ "$status" -eq 0 ]
  grep -q '^flatpak update --system' "$CALLS"
  fails grep -q '^flatpak uninstall --system' "$CALLS"
  grep -q '^flatpak uninstall --user' "$CALLS"
  : >"$CALLS"; rm "$XDG_STATE_HOME/nova/flathub-auto-updated"
  echo runtime-update >"$SCRATCH/denied"
  run autoupdate --run
  [ "$status" -eq 0 ]
  fails grep -qE '^flatpak (update|uninstall) --system' "$CALLS"
  grep -q '^flatpak update --user' "$CALLS"
  [[ $output == *"the system's Flathub apps need a password to update"* ]]
}

# flatpak's update fails, saying <line>... on stderr, as flatpak 1.16 and
# 1.18 word them (app/flatpak-quiet-transaction.c for --noninteractive,
# common/flatpak-utils-http.c, OSTree's ostree-fetcher-curl.c for a
# download), with curl's own words after its code; what flatpak logs comes
# after "F: " (app/flatpak-main.c).
flatpak_says() { # line...
  touch "$SCRATCH/flatpak-fails"
  printf '%s\n' "$@" >"$SCRATCH/flatpak-says"
}

# Where a download of Flathub's broke off.
OBJECT=https://dl.flathub.org/repo/objects/1f/2e3d4c.filez

@test "a run that fails says so, and the next tries again" {
  flatpak_says "Error: Failed to update org.kde.krita: Writing content object: fallocate: No space left on device"
  run autoupdate --run
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-autoupdate: Flathub's apps could not all be updated: a later run tries again"* ]]
  [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
  # The first run since the last that updated them all, kept.
  [[ $(cat "$XDG_STATE_HOME/nova/flathub-auto-failing") =~ ^[0-9]+$ ]]
}

# Its unit failed would say so in a notification (nova-doctor-services),
# for what passes by itself.
@test "a run the next gets past fails no unit: the network gone meanwhile, or the network's or Flathub's error" {
  touch "$SCRATCH/flatpak-fails"
  echo 20 >"$SCRATCH/flatpak-leaves"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [[ $output == *"nova-apps-autoupdate: the computer is offline: Flathub's apps were not all updated, and a later run tries again"* ]]
  [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
  rm "$SCRATCH/flatpak-leaves" "$SCRATCH/network"
  local -a said=(
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [6] Could not resolve hostname"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [7] Could not connect to server"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [16] Error in the HTTP2 framing layer"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [18] Transferred a partial file"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [28] Timeout was reached"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [35] SSL connect error"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [52] Server returned nothing (no headers, no data)"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [55] Failed sending data to the peer"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [56] Failure when receiving data from the peer"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: [92] Stream error in the HTTP/2 framing layer"
    "error: Unable to load summary from remote flathub: Server returned status 503"
    "Error: Failed to update org.kde.krita: While fetching $OBJECT: Server returned HTTP 502"
    "error: Error resolving “dl.flathub.org”: Temporary failure in name resolution"
    "Warning: Failed to install org.freedesktop.Platform.GL.nvidia-620-73-04: While fetching $OBJECT: [56] Failure when receiving data from the peer"
  )
  local line
  for line in "${said[@]}"; do
    flatpak_says "Updating app/org.gimp.GIMP/x86_64/stable" "$line"
    run autoupdate --run
    [ "$status" -eq 0 ] || { echo "failed the unit: $line"; false; }
    [[ $output == *"nova-apps-autoupdate: Flathub could not be reached: Flathub's apps were not all updated, and a later run tries again"* ]]
    [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
  done
}

# What passes is read from flatpak's lines for a failure, each of them: a
# word of the network's anywhere else (a warning it went past, an app's
# name) is none.
@test "any failure that does not pass fails the unit, whatever else flatpak said" {
  local case
  for case in full-disk no-space lost-ref no-bus signature both certificate nothing; do
    case $case in
      # A remote's summary it could not fetch, and went past, beside a full disk.
      full-disk) flatpak_says \
        "F: Warning: Treating remote fetch error as non-fatal since app/com.example.Old/x86_64/stable is already installed: Unable to load summary from remote old: While fetching https://old.example.org/repo/summary.idx: [6] Could not resolve hostname" \
        "Error: Failed to update org.kde.krita: Writing content object: fallocate: No space left on device" ;;
      # Too little room, as flatpak finds before it pulls.
      no-space) flatpak_says "Error: Failed to update org.kde.krita: Not enough disk space to complete this operation" ;;
      # The local repository's ref gone (flatpak-dir.c, flatpak_dir_deploy).
      lost-ref) flatpak_says "Error: Failed to update org.kde.krita: While trying to resolve ref app/org.kde.krita/x86_64/stable: Refspec 'flathub:app/org.kde.krita/x86_64/stable' not found" ;;
      no-bus) flatpak_says "Error: Failed to update org.kde.krita: Unable to connect to system bus" ;;
      # A signature, beside an app whose name has a word of the network's.
      signature) flatpak_says "Updating app/io.github.example.Resolver/x86_64/stable" \
        "Error: Failed to update org.kde.krita: GPG verification enabled, but no signatures found (use gpg-verify=false in remote config to disable)" ;;
      # One that passes, one that does not: a write that failed (a full disk).
      both) flatpak_says \
        "Error: Failed to update org.gimp.GIMP: While fetching $OBJECT: [56] Failure when receiving data from the peer" \
        "Error: Failed to update org.kde.krita: While fetching $OBJECT: [23] Failed writing received data to disk/application" ;;
      certificate) flatpak_says "Error: Failed to update org.kde.krita: While fetching $OBJECT: [60] SSL peer certificate or SSH remote key was not OK" ;;
      # Failed, with no line for why.
      nothing) flatpak_says "Updating app/org.kde.krita/x86_64/stable" ;;
    esac
    run autoupdate --run
    [ "$status" -eq 1 ] || { echo "passed: $case"; false; }
    [[ $output == *"nova-apps-autoupdate: Flathub's apps could not all be updated: a later run tries again"* ]]
  done
}

# A server gone for good, or a remote of the account's that is, looks like
# a failure that passes every time: it is said once the apps have gone a
# week without a run that updated them all.
@test "a week without a run that updated them all, a failure that passes fails the unit; one that updates starts again" {
  local failing=$XDG_STATE_HOME/nova/flathub-auto-failing now
  now=$(date +%s)
  flatpak_says "Error: Failed to update com.example.App: While fetching https://gone.example.org/repo/summary.idx: [6] Could not resolve hostname"
  run autoupdate --run
  [ "$status" -eq 0 ]
  (( $(cat "$failing") >= now ))
  # Six days on, the same.
  echo $((now - 6 * 86400)) >"$failing"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [ "$(cat "$failing")" = $((now - 6 * 86400)) ]
  # A week on: said, for Flathub's error and for the network gone alike.
  echo $((now - 7 * 86400)) >"$failing"
  run autoupdate --run
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-autoupdate: Flathub could not be reached, and Flathub's apps have not all been updated for a week: a later run tries again"* ]]
  echo 20 >"$SCRATCH/flatpak-leaves"
  run autoupdate --run
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-autoupdate: the computer is offline, and Flathub's apps have not all been updated for a week"* ]]
  rm "$SCRATCH/flatpak-leaves" "$SCRATCH/network"
  # A run that updates them all starts the week again.
  rm "$SCRATCH/flatpak-fails"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [ ! -e "$failing" ]
  rm "$XDG_STATE_HOME/nova/flathub-auto-updated"
  touch "$SCRATCH/flatpak-fails"
  run autoupdate --run
  [ "$status" -eq 0 ]
  (( $(cat "$failing") >= now ))
}

# The clock was ahead when the first run failed, and has been set right
# since: the week counts from now, not from a time still to come.
@test "a first failure kept from a time still to come counts from now" {
  local failing=$XDG_STATE_HOME/nova/flathub-auto-failing now
  now=$(date +%s)
  mkdir -p "${failing%/*}"
  echo $((now + 30 * 86400)) >"$failing"
  flatpak_says "Error: Failed to update org.kde.krita: While fetching $OBJECT: [28] Timeout was reached"
  run autoupdate --run
  [ "$status" -eq 0 ]
  (( $(cat "$failing") >= now && $(cat "$failing") < now + 86400 ))
  # A week on from there, said.
  echo $((now - 7 * 86400)) >"$failing"
  run autoupdate --run
  [ "$status" -eq 1 ]
}

@test "a first failure kept as no time a clock gives counts from now" {
  local failing=$XDG_STATE_HOME/nova/flathub-auto-failing now kept
  now=$(date +%s)
  mkdir -p "${failing%/*}"
  flatpak_says "Error: Failed to update org.kde.krita: While fetching $OBJECT: [28] Timeout was reached"
  # 2^64, which bash's arithmetic takes for 0, a week gone at once; and no
  # number at all.
  for kept in 18446744073709551616 0000000000000000001700000000 -5 '' x1; do
    echo "$kept" >"$failing"
    run autoupdate --run
    [ "$status" -eq 0 ]
    (( $(cat "$failing") >= now && $(cat "$failing") < now + 86400 ))
  done
  # A time with a leading nought is a time, not octal.
  echo "0$((now - 3600))" >"$failing"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [ "$(cat "$failing")" = "0$((now - 3600))" ]
}

@test "flatpak speaks English to it, whatever the account's language, as its words are read" {
  LANG=de_DE.UTF-8 LANGUAGE=de LC_ALL=de_DE.UTF-8 run autoupdate --run
  [ "$status" -eq 0 ]
  [ "$(sort -u "$SCRATCH/flatpak-lc")" = C.UTF-8 ]
}

@test "the timer runs it, in every session, and never on battery" {
  local unit=$REPO_ROOT/data/systemd/user/nova-apps-autoupdate.service
  [ "$(sed -n 's/^ExecStart=//p' "$unit")" = "/usr/lib/nova/bin/nova-apps-autoupdate --run" ]
  # On battery systemd skips the run; the timer's next one tries again.
  [ "$(sed -n '/^\[Unit\]/,/^\[/s/^ConditionACPower=//p' "$unit")" = "true" ]
  grep -q 'nova-apps-autoupdate.timer $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/' "$REPO_ROOT/data/systemd/install.mk"
}
