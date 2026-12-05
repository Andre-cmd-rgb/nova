#!/usr/bin/env bats

# nova-doctor-services, with systemd and the notifications stubbed: which
# failed units it says, in what words, and that it says each failure once.
# What starts it, systemd's side, is in doctor-units.bats.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state"
  export NOVA_BOOT_ID="$SCRATCH/boot_id"
  echo 1111 >"$NOVA_BOOT_ID"
  mkdir -p "$SCRATCH/bin" "$HOME"
  # show answers for every unit of the scope (and not only Nova's: the
  # doctor picks those): the units of $SCRATCH/<scope>-failed, a line each as
  # systemctl list-units prints it (unit, load, active and sub state,
  # description), and those of $SCRATCH/states ("<unit> <state>"), which
  # sets a unit's state over its line's; then $SCRATCH/restarts ("<unit>
  # <NRestarts>"), $SCRATCH/entered ("<unit> <seconds since 1970>", when it
  # last became active), $SCRATCH/types ("<unit> <Type>", simple if none)
  # and $SCRATCH/transient (the transient units). A unit in $SCRATCH/late
  # fails just after the first show it is in would have been read: it is
  # added to that scope's list as the list is read.
  stub systemctl 'scope=$1; shift
    list=$SCRATCH/${scope#--}-failed
    of() { awk -v u="$2" -v col="${3:-2}" '"'"'$1 == u { v = $col } END { print v }'"'"' "$1" 2>/dev/null; }
    [[ $1 == show ]] || exit 0
    for unit in $({ awk '"'"'{ print $1 }'"'"' "$list" "$SCRATCH/states"; } 2>/dev/null | sort -u); do
      state=$(of "$SCRATCH/states" "$unit")
      [[ -n $state ]] || state=$(of "$list" "$unit" 3)
      restarts=$(of "$SCRATCH/restarts" "$unit")
      entered=$(of "$SCRATCH/entered" "$unit")
      type=$(of "$SCRATCH/types" "$unit")
      transient=no
      if grep -qx -- "$unit" "$SCRATCH/transient" 2>/dev/null; then transient=yes; fi
      printf "Id=%s\nLoadState=loaded\nActiveState=%s\nType=%s\nNRestarts=%s\nActiveEnterTimestamp=%s\nTransient=%s\n\n" \
        "$unit" "${state:-inactive}" "${type:-simple}" "${restarts:-0}" "${entered:+@$entered}" "$transient"
    done
    if [[ -f $SCRATCH/late ]]; then cat "$SCRATCH/late" >>"$list"; rm "$SCRATCH/late"; fi'
  stub nova-notification-send
  # The journal's err lines of limine-snapper-sync after the cursor file it is
  # given: $SCRATCH/snapshot-errors, a line each, and the cursor written as
  # journalctl writes it, at the end of what it showed. Asked for a unit's
  # run that went well, the lines of $SCRATCH/succeeded ("<seconds since
  # 1970> <MESSAGE_ID> <UNIT= or USER_UNIT=>") from --since on that match.
  stub journalctl 'since=0 cursor=""
    for arg; do
      case $arg in
        --cursor-file=*) cursor=${arg#*=} ;;
        --since=@*) since=${arg#--since=@} ;;
        MESSAGE_ID=*) id=${arg#*=} ;;
        UNIT=* | USER_UNIT=*) unit=$arg ;;
      esac
    done
    if [[ -z $cursor ]]; then
      awk -v since="$since" -v id="$id" -v unit="$unit" '"'"'$1 >= since && $2 == id && $3 == unit { print unit ": done" }'"'"' "$SCRATCH/succeeded" 2>/dev/null
      exit 0
    fi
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

recovered() { # scope unit [state [seconds active]]: no longer in the failed list, and in the state given
  sed -i "/^$2 /d" "$SCRATCH/$1-failed"
  echo "$2 ${3:-inactive}" >>"$SCRATCH/states"
  [[ -z ${4:-} ]] || echo "$2 $(($(date +%s) - $4))" >>"$SCRATCH/entered"
}

# scope unit restarts [state [seconds active]]: started again by systemd
# (Restart=) <restarts> times, and now waiting for the next try, or in the
# state given (running a second or so, as a daemon that crashes after that)
looping() {
  sed -i "/^$2 /d" "$SCRATCH/$1-failed" "$SCRATCH/restarts" "$SCRATCH/entered" 2>/dev/null || true
  : >"$SCRATCH/states"
  if [[ ${4:-activating} == activating ]]; then
    printf '%s loaded activating auto-restart A unit\n' "$2" >>"$SCRATCH/$1-failed"
  else
    printf '%s loaded %s running A unit\n' "$2" "$4" >>"$SCRATCH/$1-failed"
    echo "$2 $(($(date +%s) - ${5:-1}))" >>"$SCRATCH/entered"
  fi
  echo "$2 $3" >>"$SCRATCH/restarts"
}

told() { grep -c '^nova-notification-send' "$CALLS" 2>/dev/null || true; }

# How many notifications have named it.
said_of() { grep -c "^nova-notification-send.*$1" "$CALLS" 2>/dev/null || true; }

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

# Restart= starts it again a few seconds after each failure: never failed
# between tries, it is on its way to another (activating, auto-restart), or
# running for the second or two before it fails again.
@test "a unit that systemd starts again three times is said, running or not when it looks" {
  looping user nova-sessiond.service 0 active 30
  services
  looping user nova-sessiond.service 1 active 1
  services
  looping user nova-sessiond.service 2
  services
  [ "$(told)" = 0 ]
  looping user nova-sessiond.service 3 active 1
  services
  [ "$(told)" = 1 ]
  grep -q "Nova's session helper stopped" "$CALLS"
  # While it goes on, not again.
  looping user nova-sessiond.service 8 active 1
  services
  looping user nova-sessiond.service 9
  services
  [ "$(told)" = 1 ]
  # First seen, its restarts so far count, unless it has been up five
  # minutes: the system's memory-pressure watcher, started again five times
  # and up since, is not said; its power manager, waiting for a fourth try,
  # is.
  looping system nova-memory-pressure.service 5 active 400
  looping system nova-powerd.service 3
  services
  [ "$(told)" = 2 ]
  looping system nova-powerd.service 6 active 1
  services
  [ "$(told)" = 2 ]
  [ "$(said_of "power manager")" = 1 ]
  [ "$(said_of "memory")" = 0 ]
}

# Two daemons crashing at once, each running a second or two between tries:
# a look always finds one of them running.
@test "a unit is well again only once it has stayed up five minutes, or was started again by hand" {
  local n
  for n in 0 1 2 3 4 5 6; do
    looping user nova-sessiond.service "$n" active 1
    looping system nova-powerd.service "$n"
    services
    looping system nova-powerd.service "$n" active 2
    services
  done
  [ "$(said_of "session helper")" = 1 ]
  [ "$(said_of "power manager")" = 1 ]
  # Up a minute, then crashing again: the same failure.
  looping user nova-sessiond.service 6 active 60
  services
  looping user nova-sessiond.service 9 active 1
  services
  [ "$(said_of "session helper")" = 1 ]
  # Up five minutes: well. One more crash is no loop; three are a new one.
  looping user nova-sessiond.service 9 active 400
  services
  looping user nova-sessiond.service 10 active 1
  services
  [ "$(said_of "session helper")" = 1 ]
  looping user nova-sessiond.service 12 active 1
  services
  [ "$(said_of "session helper")" = 2 ]
  # Started again by hand, its count from 0: well, and three more are new.
  looping system nova-powerd.service 0 active 1
  services
  [ "$(said_of "power manager")" = 1 ]
  looping system nova-powerd.service 3 active 1
  services
  [ "$(said_of "power manager")" = 2 ]
  # Up five minutes before it crashed, with no look meanwhile: well until
  # then, so the crash alone is not a loop.
  looping system nova-powerd.service 3 active 400
  services
  : >"$CALLS"
  export NOVA_DOCTOR_NOW=$(($(date +%s) + 3600))
  looping system nova-powerd.service 4
  services
  looping system nova-powerd.service 5 active 1
  services
  [ "$(told)" = 0 ]
}

# A unit seen waiting for its next try is on its way up from then. One that
# came up and ran an hour, with no look meanwhile, before it crashed again
# was well until then: that crash is one, not the third of a loop.
@test "a unit seen waiting for a try that then ran an hour unseen is well, and its next crash starts a count" {
  export NOVA_DOCTOR_NOW=1000
  looping system nova-memory-pressure.service 1 active
  echo "nova-memory-pressure.service 998" >"$SCRATCH/entered"
  services
  export NOVA_DOCTOR_NOW=1040
  looping system nova-memory-pressure.service 2
  services
  # Up at about 1070, crashed at 8000, and waiting for a try again.
  export NOVA_DOCTOR_NOW=8003
  looping system nova-memory-pressure.service 3
  services
  [ "$(told)" = 0 ]
  # Two more tries that fail at once: three since it was well.
  export NOVA_DOCTOR_NOW=8010
  looping system nova-memory-pressure.service 4 active
  echo "nova-memory-pressure.service 8008" >"$SCRATCH/entered"
  services
  [ "$(told)" = 0 ]
  export NOVA_DOCTOR_NOW=8020
  looping system nova-memory-pressure.service 5
  services
  [ "$(told)" = 1 ]
}

# A unit said, then started again and run well with no look meanwhile (a
# success starts nothing), then failed again: the journal has the run.
@test "a unit said before that ran well since, as the journal has it, and failed again, is said again" {
  failing system nova-undervolt.service nova-power.service
  failing user nova-browser-theme.service nova-sessiond.service
  printf '%s oneshot\n' nova-browser-theme.service >"$SCRATCH/types"
  export NOVA_DOCTOR_NOW=1000
  services
  [ "$(told)" = 1 ]
  # No run that went well since: nothing.
  export NOVA_DOCTOR_NOW=1020
  services
  [ "$(told)" = 1 ]
  # The system's "Deactivated successfully" after the notice, and one
  # before it; the user's oneshot "Finished"; a user daemon has neither
  # logged (the user's manager keeps that message at debug level).
  {
    echo "1010 7ad2d189f7e94e70a38c781354912448 UNIT=nova-undervolt.service"
    echo "990 7ad2d189f7e94e70a38c781354912448 UNIT=nova-power.service"
    echo "1015 39f53479d3a045ac8e11786248231fbf USER_UNIT=nova-browser-theme.service"
    echo "1015 7ad2d189f7e94e70a38c781354912448 USER_UNIT=nova-sessiond.service"
  } >"$SCRATCH/succeeded"
  : >"$CALLS"
  export NOVA_DOCTOR_NOW=1030
  services
  [ "$(told)" = 1 ]
  grep -q "The CPU's undervolt and Chrome's theme color stopped" "$CALLS"
  # Asked of the managers themselves: the system's (pid 1), and this user's.
  grep -q "^journalctl .*--since=@1000 _PID=1 UNIT=nova-undervolt.service MESSAGE_ID=7ad2d189f7e94e70a38c781354912448" "$CALLS"
  grep -q "^journalctl .*--since=@1000 _UID=$UID USER_UNIT=nova-browser-theme.service MESSAGE_ID=39f53479d3a045ac8e11786248231fbf JOB_RESULT=done" "$CALLS"
  # Said again from 1030 on: those runs are behind it.
  : >"$CALLS"
  export NOVA_DOCTOR_NOW=1040
  services
  [ "$(told)" = 0 ]
}

# A daemon of Nova's that systemd does not start again (no Restart=:
# nova-dictationd, which its socket starts at each dictation, nova-xsettings,
# nova-undervolt) said, then started again, ended well, and failed later,
# with no look meanwhile. The user's manager logs no "Deactivated
# successfully", so the journal has nothing; it came up after the notice.
@test "a daemon said before that has come up since, and failed again, is said again" {
  failing user nova-dictationd.service
  printf '%s exec\n' nova-dictationd.service >"$SCRATCH/types"
  echo "nova-dictationd.service 900" >"$SCRATCH/entered"
  export NOVA_DOCTOR_NOW=1000
  services
  [ "$(told)" = 1 ]
  # Up at 900, before the notice: the failure said.
  export NOVA_DOCTOR_NOW=1020
  services
  [ "$(told)" = 1 ]
  # Its socket started it at 1500 for the next dictation, and a later
  # dictation failed.
  echo "nova-dictationd.service 1500" >"$SCRATCH/entered"
  export NOVA_DOCTOR_NOW=2000
  services
  [ "$(told)" = 2 ]
  [ "$(said_of "Dictation stopped")" = 2 ]
  export NOVA_DOCTOR_NOW=2010
  services
  [ "$(told)" = 2 ]
}

@test "a system daemon said before, started again by hand, that fails an hour later is said again" {
  failing system nova-undervolt.service
  export NOVA_DOCTOR_NOW=1000
  services
  [ "$(told)" = 1 ]
  echo "nova-undervolt.service 1100" >"$SCRATCH/entered"
  export NOVA_DOCTOR_NOW=4700
  services
  [ "$(told)" = 2 ]
  [ "$(said_of undervolt)" = 2 ]
}

# A daemon that systemd starts again: up after the notice is one of its
# tries, so the loop said once stays said.
@test "a daemon said for its restarts that came up again since and then fails for good is not said again" {
  export NOVA_DOCTOR_NOW=1000
  looping system nova-powerd.service 3
  services
  [ "$(told)" = 1 ]
  # Its fourth try, up at 1008, crashed, and systemd tried no more.
  export NOVA_DOCTOR_NOW=1010
  looping system nova-powerd.service 4 active
  echo "nova-powerd.service 1008" >"$SCRATCH/entered"
  services
  sed -i '/^nova-powerd.service /d' "$SCRATCH/system-failed"
  failing system nova-powerd.service
  export NOVA_DOCTOR_NOW=1020
  services
  [ "$(told)" = 1 ]
  # Said for failing, then a try of systemd's, up after the notice, that
  # failed too: the same failure. One at 1500 started by hand, from a count
  # of 0, and failed: a new one.
  : >"$SCRATCH/system-failed"
  failing user nova-sessiond.service
  echo "nova-sessiond.service 900" >"$SCRATCH/entered"
  export NOVA_DOCTOR_NOW=1030
  services
  [ "$(said_of "session helper")" = 1 ]
  echo "nova-sessiond.service 1040" >"$SCRATCH/entered"
  echo "nova-sessiond.service 1" >"$SCRATCH/restarts"
  export NOVA_DOCTOR_NOW=1050
  services
  [ "$(said_of "session helper")" = 1 ]
  echo "nova-sessiond.service 1500" >"$SCRATCH/entered"
  echo "nova-sessiond.service 0" >"$SCRATCH/restarts"
  export NOVA_DOCTOR_NOW=1510
  services
  [ "$(said_of "session helper")" = 2 ]
}

# A manager that did not answer a look (systemctl show failed, or stopped
# partway: PID 1 re-executing in an update, a timeout) says nothing of its
# units, which are not gone for that.
@test "a look a manager did not answer leaves what was said of its units, so none is said again" {
  failing system nova-powerd.service
  failing user nova-sessiond.service
  services
  [ "$(told)" = 1 ]
  mv "$SCRATCH/bin/systemctl" "$SCRATCH/bin/systemctl.real"
  printf '#!/bin/bash\n[[ ! -f $SCRATCH/unanswered${1#-} ]] || exit 1\nexec %q "$@"\n' "$SCRATCH/bin/systemctl.real" >"$SCRATCH/bin/systemctl"
  chmod +x "$SCRATCH/bin/systemctl"
  touch "$SCRATCH/unanswered-system"
  services
  grep -q '^--system nova-powerd.service 1 ' "$XDG_STATE_HOME/nova/services-told"
  rm "$SCRATCH/unanswered-system"
  services
  touch "$SCRATCH/unanswered-user"
  services
  grep -q '^--user nova-sessiond.service 1 ' "$XDG_STATE_HOME/nova/services-told"
  rm "$SCRATCH/unanswered-user"
  services
  [ "$(told)" = 1 ]
}

# Its file then had a line for each unit said, "<scope> <unit>" alone.
@test "the units a doctor from before said stay said" {
  failing system nova-powerd.service
  mkdir -p "$XDG_STATE_HOME/nova"
  printf 'boot 1111\n--system nova-powerd.service\n' >"$XDG_STATE_HOME/nova/services-told"
  services
  [ "$(told)" = 0 ]
  grep -q '^--system nova-powerd.service 1 ' "$XDG_STATE_HOME/nova/services-told"
}

@test "a timer, socket or path unit is said by what it is for" {
  failing system nova-power-gpu.timer
  failing user nova-dictationd.socket
  services
  grep -q "The graphics card's power setting and dictation stopped" "$CALLS"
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

# A snapshot's error that comes while it looks: snapper's plugin touches the
# file the session watches, and systemd takes that start for the run under
# way, so the run looks again.
@test "a snapshot error that comes while it looks is said by the same run" {
  export NOVA_DOCTOR_LOOK=$SCRATCH/look
  : >"$NOVA_DOCTOR_LOOK"
  echo "the ESP is full" >"$SCRATCH/snapshot-errors"
  # The next error, and its touch, as the journal is read the first time.
  echo "metadata file not found: /.snapshots/12/info.xml" >"$SCRATCH/next-error"
  stub journalctl 'for arg; do [[ $arg == --cursor-file=* ]] && cursor=${arg#*=}; done
    seen=$(cat "$cursor" 2>/dev/null || echo 0)
    tail -n +$((seen + 1)) "$SCRATCH/snapshot-errors"
    wc -l <"$SCRATCH/snapshot-errors" >"$cursor"
    if [[ -f $SCRATCH/next-error ]]; then
      cat "$SCRATCH/next-error" >>"$SCRATCH/snapshot-errors"
      rm "$SCRATCH/next-error"
      touch -d "1 minute" "$NOVA_DOCTOR_LOOK"
    fi'
  run services
  [ "$status" -eq 0 ]
  grep -q "snapshots could not be updated the ESP is full" "$CALLS"
  grep -q "snapshots could not be updated metadata file not found" "$CALLS"
  # Nothing new, no touch: one look.
  : >"$CALLS"
  services
  [ "$(grep -c '^journalctl' "$CALLS")" = 1 ]
  [ "$(told)" = 0 ]
}
