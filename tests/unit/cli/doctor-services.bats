#!/usr/bin/env bats

# nova-doctor-services, with systemd and the notifications stubbed: which
# failed units it says, in what words, and that it says each failure once;
# and, from the units as the repository has them, that every failure of
# Nova's starts it.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state"
  export NOVA_BOOT_ID="$SCRATCH/boot_id"
  echo 1111 >"$NOVA_BOOT_ID"
  mkdir -p "$SCRATCH/bin" "$HOME"
  # list-units answers from $SCRATCH/<scope>-failed, a unit a line; show
  # from $SCRATCH/transient (the transient units) and, for a unit's state,
  # $SCRATCH/states ("<unit> <state>"), then whether it is in the failed list.
  # A unit in $SCRATCH/late fails just after the first list it is in would
  # have been read: it is added to that scope's list as the list is read.
  stub systemctl 'scope=$1; shift
    case $1 in
      list-units)
        cat "$SCRATCH/${scope#--}-failed" 2>/dev/null
        if [[ -f $SCRATCH/late ]]; then cat "$SCRATCH/late" >>"$SCRATCH/${scope#--}-failed"; rm "$SCRATCH/late"; fi ;;
      show)
        case $2 in
          --property=Transient) if grep -qx -- "${!#}" "$SCRATCH/transient" 2>/dev/null; then echo yes; else echo no; fi ;;
          --property=ActiveState)
            state=$(awk -v u="${!#}" '"'"'$1 == u { print $2 }'"'"' "$SCRATCH/states" 2>/dev/null)
            if [[ -z $state ]] && grep -q "^${!#} " "$SCRATCH/${scope#--}-failed" 2>/dev/null; then state=failed; fi
            echo "${state:-inactive}" ;;
        esac ;;
    esac'
  stub nova-notification-send
  # The journal's err lines of limine-snapper-sync after the cursor file it is
  # given: $SCRATCH/snapshot-errors, a line each, and the cursor written as
  # journalctl writes it, at the end of what it showed.
  stub journalctl 'for arg; do [[ $arg == --cursor-file=* ]] && cursor=${arg#*=}; done
    [[ -s $SCRATCH/snapshot-errors ]] || exit 0
    seen=$(cat "$cursor" 2>/dev/null || echo 0)
    tail -n +$((seen + 1)) "$SCRATCH/snapshot-errors"
    wc -l <"$SCRATCH/snapshot-errors" >"$cursor"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

failing() { # scope unit...: those units failed
  local scope=$1 unit
  shift
  for unit; do
    printf '%s loaded failed failed A unit\n' "$unit" >>"$SCRATCH/$scope-failed"
  done
}

recovered() { # scope unit: no longer in the failed list, and in the state given
  sed -i "/^$2 /d" "$SCRATCH/$1-failed"
  echo "$2 ${3:-inactive}" >>"$SCRATCH/states"
}

told() { grep -c '^nova-notification-send' "$CALLS" 2>/dev/null || true; }

services() { "$REPO_ROOT/src/cli/bin/nova-doctor-services"; }

@test "nothing failed: nothing said" {
  run services
  [ "$status" -eq 0 ]
  [ "$(told)" = 0 ]
}

@test "a Nova service that failed is said in plain words, with where to look" {
  failing system nova-powerd.service
  run services
  [ "$status" -eq 0 ]
  grep -qx "nova-notification-send -u normal -g 󰀦 -- Nova's power manager stopped Settings → Software Update → Check for problems has more. --exec nova-shell shell summon nova.settings {\"page\":\"updates\"}" "$CALLS"
}

@test "the same failure is said once, at every run and every login of the boot" {
  failing system nova-powerd.service
  services
  services
  services
  [ "$(told)" = 1 ]
}

@test "the next boot says what still fails, and a unit that fails again after it worked is said again" {
  failing system nova-undervolt.service
  services
  echo 2222 >"$NOVA_BOOT_ID"
  services
  [ "$(told)" = 2 ]
  # Started again, worked, and failed again later.
  recovered system nova-undervolt.service
  services
  [ "$(told)" = 2 ]
  : >"$SCRATCH/states"
  failing system nova-undervolt.service
  services
  [ "$(told)" = 3 ]
}

@test "a unit that tries again by itself and fails each time, as the GPU's retry does, is said once" {
  failing system nova-power-gpu.service
  services
  [ "$(told)" = 1 ]
  # A look as the next try runs: on its way to failing again, not recovered.
  recovered system nova-power-gpu.service activating
  services
  : >"$SCRATCH/states"
  failing system nova-power-gpu.service
  services
  services
  [ "$(told)" = 1 ]
  # And once a try has worked, the next failure is new.
  recovered system nova-power-gpu.service
  services
  : >"$SCRATCH/states"
  failing system nova-power-gpu.service
  services
  [ "$(told)" = 2 ]
  [ "$(grep -c "The graphics card's power setting stopped" "$CALLS")" = 2 ]
}

@test "the system's unit and the user's of one name are two" {
  failing system nova-twin.service
  services
  failing user nova-twin.service
  services
  [ "$(told)" = 2 ]
}

@test "two at once, the system's and yours, are one notification" {
  failing system nova-powerd.service
  failing user nova-sessiond.service
  services
  [ "$(told)" = 1 ]
  grep -q "Nova's power manager and Nova's session helper stopped" "$CALLS"
}

@test "only Nova's own units, and not those that say how they went themselves" {
  failing system NetworkManager-wait-online.service
  failing user nova-update.service nova-caffeine-inhibit.service
  printf '%s\n' nova-update.service nova-caffeine-inhibit.service >"$SCRATCH/transient"
  services
  [ "$(told)" = 0 ]
}

@test "the boot menu's snapshots failing is said, as Nova's own are" {
  failing system limine-snapper-sync.service
  services
  [ "$(told)" = 1 ]
  grep -q "The boot menu's snapshots stopped" "$CALLS"
}

@test "a snapshot the boot menu could not take is said once, the newest error in words" {
  printf '%s\n' "metadata file not found: /.snapshots/7/info.xml" "the ESP is full" >"$SCRATCH/snapshot-errors"
  services
  [ "$(told)" = 1 ]
  grep -q "The boot menu's snapshots could not be updated the ESP is full" "$CALLS"
  services
  [ "$(told)" = 1 ]
  echo "the ESP is full again" >>"$SCRATCH/snapshot-errors"
  services
  [ "$(told)" = 2 ]
}

@test "a snapshot error whose notification could not be sent is said at the next run" {
  echo "the ESP is full" >"$SCRATCH/snapshot-errors"
  stub nova-notification-send 'exit 1'
  run services
  [ "$status" -eq 75 ]
  stub nova-notification-send
  services
  [ "$(grep -c "^nova-notification-send.*snapshots could not" "$CALLS")" = 2 ]
  services
  [ "$(grep -c "^nova-notification-send.*snapshots could not" "$CALLS")" = 2 ]
}

# Its unit runs it again for a 75 (RestartForceExitStatus=).
@test "a notification that could not be sent is said at the next run" {
  failing system nova-battery-limit.service
  stub nova-notification-send 'exit 1'
  run services
  [ "$status" -eq 75 ]
  [ "$(told)" = 1 ]
  stub nova-notification-send
  services
  [ "$(told)" = 2 ]
  grep -q "The battery's charge limit stopped" "$CALLS"
  services
  [ "$(told)" = 2 ]
}

@test "Flathub's automatic update is said in plain words, and opens the App Center's Updates" {
  failing user nova-apps-autoupdate.service
  failing system nova-powerd.service
  services
  grep -qx "nova-notification-send -u normal -g 󰀦 -- Flathub's apps could not be updated automatically Update All, in the App Center's Updates, tries again. --exec nova-shell shell summon nova.store {\"page\":\"updates\"}" "$CALLS"
  # The other unit, in the notice that opens Settings, alone.
  grep -qx "nova-notification-send -u normal -g 󰀦 -- Nova's power manager stopped Settings → Software Update → Check for problems has more. --exec nova-shell shell summon nova.settings {\"page\":\"updates\"}" "$CALLS"
  [ "$(grep -c '^nova-notification-send' "$CALLS")" -eq 2 ]
  fails grep -q "^nova-notification-send.*nova-apps-autoupdate" "$CALLS"
  # Said once, as any unit is.
  : >"$CALLS"
  services
  fails grep -q '^nova-notification-send' "$CALLS"
}

# A run between two failures that ends its unit well, but did not update
# the apps (offline, a failure that passes, off): the same failure, said
# once. nova-apps-autoupdate keeps flathub-auto-failing all that time, and
# takes it away once a run has updated them all.
@test "Flathub's automatic update failing again after a run that updated nothing is said once" {
  mkdir -p "$XDG_STATE_HOME/nova"
  failing user nova-apps-autoupdate.service
  touch "$XDG_STATE_HOME/nova/flathub-auto-failing"
  services
  [ "$(told)" = 1 ]
  # A run that could not, and passed: the unit ended well.
  recovered user nova-apps-autoupdate.service
  services
  : >"$SCRATCH/states"
  failing user nova-apps-autoupdate.service
  services
  [ "$(told)" = 1 ]
  # A run that updated them all, then another failure: new, and said.
  recovered user nova-apps-autoupdate.service
  rm "$XDG_STATE_HOME/nova/flathub-auto-failing"
  services
  : >"$SCRATCH/states"
  failing user nova-apps-autoupdate.service
  touch "$XDG_STATE_HOME/nova/flathub-auto-failing"
  services
  [ "$(told)" = 2 ]
  # The file is the user's: a system unit of the same name is not held by it.
  failing system nova-apps-autoupdate.service
  services
  [ "$(told)" = 3 ]
  recovered system nova-apps-autoupdate.service
  services
  : >"$SCRATCH/states"
  failing system nova-apps-autoupdate.service
  services
  [ "$(told)" = 4 ]
  # Nor another unit of the user's: failing again after it ended well, it
  # is said again, the file there or not.
  [ -e "$XDG_STATE_HOME/nova/flathub-auto-failing" ]
  failing user nova-something-new.service
  services
  [ "$(told)" = 5 ]
  recovered user nova-something-new.service
  services
  : >"$SCRATCH/states"
  failing user nova-something-new.service
  services
  [ "$(told)" = 6 ]
}

@test "of two notices, the one sent is not sent again with the one that could not be" {
  failing user nova-apps-autoupdate.service
  failing system nova-powerd.service
  # The App Center's notice could not be sent; Settings' could. Its unit
  # runs it again for the 75.
  stub nova-notification-send '[[ $* != *nova.store* ]]'
  run services
  [ "$status" -eq 75 ]
  [ "$(told)" = 2 ]
  : >"$CALLS"
  stub nova-notification-send
  services
  # The next run: the one not sent, alone.
  [ "$(told)" = 1 ]
  grep -q "^nova-notification-send .*Flathub's apps could not be updated automatically" "$CALLS"
  : >"$CALLS"
  services
  [ "$(told)" = 0 ]
}

@test "a unit Nova has no words for yet is still said" {
  failing user nova-something-new.service
  services
  grep -q "Nova's service nova-something-new stopped" "$CALLS"
}

# A failure while it looks starts no run of its own (systemd merges that start
# into the run under way), so the run looks again.
@test "a unit that fails while it looks is said by the same run" {
  failing system nova-powerd.service
  printf '%s loaded failed failed A unit\n' nova-undervolt.service >"$SCRATCH/late"
  run services
  [ "$status" -eq 0 ]
  [ "$(told)" = 2 ]
  grep -q "Nova's power manager stopped" "$CALLS"
  grep -q "The CPU's undervolt stopped" "$CALLS"
  services
  [ "$(told)" = 2 ]
}

# What starts it, as the repository has the units: every nova-*.service, the
# system's and the user's, by a drop-in for the prefix, and limine-snapper's
# runs; the system's by a file the user's path unit watches. Its own units
# replace the prefix's drop-in with one of the same name, or a failure of its
# own would start it again.
@test "every failure of Nova's starts it, and its own do not" {
  local systemd=$REPO_ROOT/data/systemd scope
  for scope in system user; do
    grep -qx 'OnFailure=nova-doctor-services.service' "$systemd/$scope/nova-.service.d/10-nova-doctor.conf"
    grep -qx 'OnFailure=' "$systemd/$scope/nova-doctor-services.service.d/10-nova-doctor.conf"
  done
  grep -qx 'OnFailure=nova-doctor-services.service' "$systemd/system/limine-snapper-.service.d/10-nova-doctor.conf"
  grep -qx 'OnSuccess=nova-doctor-services.service' "$systemd/system/limine-snapper-.service.d/10-nova-doctor.conf"
  # The system's says so in the file the user's watches, which is there from
  # the boot on, and snapper's plugin too.
  grep -qx 'ExecStart=/usr/bin/touch /run/nova-doctor-services.look' "$systemd/system/nova-doctor-services.service"
  grep -qx 'PathChanged=/run/nova-doctor-services.look' "$systemd/user/nova-doctor-services.path"
  grep -qx 'f /run/nova-doctor-services.look 0644 root root -' "$systemd/tmpfiles.d/nova.conf"
  grep -q 'touch /run/nova-doctor-services.look' "$REPO_ROOT/data/boot/snapper/plugins/90-nova-doctor"
  # The user's at login, and again for a notification it could not send.
  grep -qx 'RestartForceExitStatus=75' "$systemd/user/nova-doctor-services.service"
  grep -q 'graphical-session.target.wants/nova-doctor-services.service$' "$systemd/install.mk"
  grep -q 'graphical-session.target.wants/nova-doctor-services.path$' "$systemd/install.mk"
  # No timer: it looks when told to.
  [ ! -e "$systemd/user/nova-doctor-services.timer" ]
  fails grep -q 'nova-doctor-services.timer' "$systemd/install.mk"
}
