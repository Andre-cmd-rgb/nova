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
        # What it says as it fails, and what it leaves: the network gone.
        [[ ! -e $SCRATCH/flatpak-says ]] || cat "$SCRATCH/flatpak-says" >&2
        [[ ! -e $SCRATCH/flatpak-leaves ]] || cp "$SCRATCH/flatpak-leaves" "$SCRATCH/state"
        [[ ! -e $SCRATCH/flatpak-fails ]] ;;
    esac'
  stub nova-flatpak-gl 'echo nvidia-620-73-04'
  # Online, not metered, unless a test writes otherwise.
  stub busctl 'case $6 in State) echo "u $(cat "$SCRATCH/state" 2>/dev/null || echo 70)" ;; Metered) echo "u $(cat "$SCRATCH/metered" 2>/dev/null || echo 4)" ;; esac'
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

@test "turned off, a run does nothing" {
  autoupdate off
  run autoupdate --run
  [ "$status" -eq 0 ]
  fails grep -q '^flatpak update' "$CALLS"
  [[ $output == *"off: Flathub's apps are updated in the App Center"* ]]
}

@test "not offline, not on a metered connection, not while Nova's update runs: a later run does it" {
  echo 20 >"$SCRATCH/state"
  run autoupdate --run
  [ "$status" -eq 0 ]
  [[ $output == *"the computer is offline"* ]]
  rm "$SCRATCH/state"; echo 3 >"$SCRATCH/metered"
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

@test "a run that fails says so, and the next tries again" {
  touch "$SCRATCH/flatpak-fails"
  echo "error: Failed to install org.kde.krita: No space left on device" >"$SCRATCH/flatpak-says"
  run autoupdate --run
  [ "$status" -eq 1 ]
  [[ $output == *"nova-apps-autoupdate: Flathub's apps could not all be updated: a later run tries again"* ]]
  [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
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
  rm "$SCRATCH/flatpak-leaves" "$SCRATCH/state"
  local error
  for error in "error: While pulling runtime/org.kde.Platform/x86_64/6.8 from remote flathub: Could not resolve host: dl.flathub.org" \
    "error: While pulling app/org.kde.krita/x86_64/stable from remote flathub: Server returned status 503: Service Unavailable" \
    "error: While fetching https://dl.flathub.org/repo/summary.idx: Timeout was reached"; do
    echo "$error" >"$SCRATCH/flatpak-says"
    run autoupdate --run
    [ "$status" -eq 0 ]
    [[ $output == *"nova-apps-autoupdate: Flathub could not be reached: Flathub's apps were not all updated, and a later run tries again"* ]]
    [ ! -e "$XDG_STATE_HOME/nova/flathub-auto-updated" ]
  done
}

@test "the timer runs it, in every session, and never on battery" {
  local unit=$REPO_ROOT/data/systemd/user/nova-apps-autoupdate.service
  [ "$(sed -n 's/^ExecStart=//p' "$unit")" = "/usr/lib/nova/bin/nova-apps-autoupdate --run" ]
  # On battery systemd skips the run; the timer's next one tries again.
  [ "$(sed -n '/^\[Unit\]/,/^\[/s/^ConditionACPower=//p' "$unit")" = "true" ]
  grep -q 'nova-apps-autoupdate.timer $(DESTDIR)$(SYSTEMD_USER)/graphical-session.target.wants/' "$REPO_ROOT/data/systemd/install.mk"
}
