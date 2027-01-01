#!/usr/bin/env bats

# nova time: the time zone, network time and the clock, through a timedatectl
# of the test's own that keeps its answers in a file, and a tzdata of its
# own. Nothing here reaches timedated, or this computer's clock or zone.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/share" NOVA_ZONEINFO="$SCRATCH/zoneinfo"
  export CALLS="$SCRATCH/calls" SHOW="$SCRATCH/show"
  mkdir -p "$HOME" "$NOVA_PATH/default" "$NOVA_ZONEINFO/America" "$NOVA_ZONEINFO/Europe" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  printf '# a comment\nIT\tItaly\nPT\tPortugal\nUS\tUnited States\n' >"$NOVA_ZONEINFO/iso3166.tab"
  printf '# a comment\nIT\t+4154+01229\tEurope/Rome\nPT\t+3843-00908\tEurope/Lisbon\nUS\t+404251-0740023\tAmerica/New_York\n' \
    >"$NOVA_ZONEINFO/zone.tab"
  touch "$NOVA_ZONEINFO"/{America/New_York,Europe/Lisbon,Europe/Rome,Europe/Vatican,UTC}
  printf 'Timezone=Europe/Rome\nLocalRTC=no\nCanNTP=yes\nNTP=yes\nNTPSynchronized=yes\n' >"$SHOW"
  cat >"$SCRATCH/bin/timedatectl" <<'STUB'
#!/bin/bash
echo "timedatectl $*" >>"$CALLS"
case $1 in
  show) cat "$SHOW" ;;
  set-ntp) sed -i "s|^NTP=.*|NTP=$([[ $2 == true ]] && echo yes || echo no)|" "$SHOW" ;;
  set-time) ;;
  *) exit 1 ;;
esac
STUB
  # The root half: what it would have timedated do.
  cat >"$SCRATCH/bin/nova-as-root" <<'STUB'
#!/bin/bash
echo "nova-as-root $*" >>"$CALLS"
[[ -z ${REFUSED:-} ]] && sed -i "s|^Timezone=.*|Timezone=$2|" "$SHOW"
STUB
  printf '#!/bin/bash\necho "nova-shell $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-shell"
  printf '#!/bin/bash\necho "notify $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-notification-send"
  printf '#!/bin/bash\nexit "${PKCHECK_STATUS:-0}"\n' >"$SCRATCH/bin/pkcheck"
  chmod +x "$SCRATCH"/bin/*
  ln -s "$REPO_ROOT/src/cli/bin/nova-shell-config" "$SCRATCH/bin/nova-shell-config"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

time_() { "$REPO_ROOT/src/cli/bin/nova-time" "$@"; }

@test "the zone, its city and country, and network time, as Settings reads them" {
  run time_ --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"zone":"Europe/Rome","city":"Rome","country":"Italy","ntp":true,"canNtp":true,"synced":true,"automaticZone":false}' ]
  run time_
  [ "${lines[0]}" = "Time zone: Rome, Italy (Europe/Rome)" ]
  [ "${lines[1]}" = "Network time: on" ]
  # A zone zone.tab leaves out, such as another name of one it has.
  sed -i 's|^Timezone=.*|Timezone=Europe/Vatican|' "$SHOW"
  [ "$(time_ --json | jq -c '[.zone, .city, .country]')" = '["Europe/Vatican","Vatican",""]' ]
}

@test "timedated that does not answer is said, and no zone is made up" {
  rm "$SHOW"
  run time_ --json
  [ "$status" -eq 1 ]
  [ "$output" = "nova-time: the clock service (systemd-timedated) does not answer; restart the computer" ]
}

@test "the zones to choose from: each country's, and UTC, by city" {
  run time_ zones --json
  [ "$status" -eq 0 ]
  [ "$output" = '[{"zone":"Europe/Lisbon","city":"Lisbon","country":"Portugal"},{"zone":"America/New_York","city":"New York","country":"United States"},{"zone":"Europe/Rome","city":"Rome","country":"Italy"},{"zone":"UTC","city":"UTC","country":""}]' ]
  run time_ zones
  [ "$output" = "$(printf '%s\n' America/New_York Europe/Lisbon Europe/Rome UTC)" ]
}

@test "a zone is set by the root half, the clock told, and one picked by hand ends the automatic one" {
  time_ zone automatic on
  [ "$(time_ zone automatic)" = on ]
  run time_ zone Europe/Lisbon
  [ "$status" -eq 0 ]
  [ "$output" = "The time zone is Lisbon, Portugal (Europe/Lisbon)." ]
  grep -qx 'nova-as-root /usr/lib/nova/nova-time-zone-apply Europe/Lisbon' "$CALLS"
  grep -qx 'nova-shell -q nova.clock refresh' "$CALLS"
  [ "$(time_ zone)" = Europe/Lisbon ]
  [ "$(time_ zone automatic)" = off ]
  REFUSED=1 run time_ zone Europe/Rome
  [ "$status" -eq 1 ]
  [[ $output == *"could not set the time zone"* ]]
}

@test "what is no zone is refused before anyone is asked, by both halves" {
  local zone
  for zone in Europe/Atlantis ../../etc/passwd 'Europe/Rome;reboot' -h Europe//Rome /etc/passwd; do
    run time_ zone "$zone"
    [ "$status" -ne 0 ]
  done
  fails grep -q nova-as-root "$CALLS"
  for zone in ../../etc/passwd -h 'Europe/Rome x' ''; do
    run "$REPO_ROOT/data/time/nova-time-zone-apply" "$zone"
    [ "$status" -eq 2 ]
  done
}

@test "the weather's zone counts only while the zone follows it, and waits while another session is in front" {
  time_ zone --automatic Europe/Lisbon
  [ "$(time_ zone)" = Europe/Rome ]
  time_ zone automatic on
  time_ zone --automatic Europe/Rome
  fails grep -q nova-as-root "$CALLS"
  # polkit would ask for a password, and nobody is there to type it.
  PKCHECK_STATUS=2 run time_ zone --automatic Europe/Lisbon
  [ "$status" -eq 75 ]
  fails grep -q 'nova-as-root\|notify' "$CALLS"
  time_ zone --automatic Europe/Lisbon
  grep -q '^notify Time zone changed to Lisbon, Portugal' "$CALLS"
  [ "$(time_ zone automatic)" = on ]
  run time_ zone --automatic Mars/Olympus
  [ "$status" -eq 1 ]
}

@test "network time on and off" {
  run time_ network off
  [ "$output" = "Network time is off." ]
  [ "$(time_ network)" = off ]
  time_ network on
  grep -qx 'timedatectl set-ntp true' "$CALLS"
  run time_ network maybe
  [ "$status" -eq 1 ]
  sed -i 's/^CanNTP=.*/CanNTP=no/' "$SHOW"
  run time_ network on
  [ "$status" -eq 1 ]
}

@test "the clock is set by hand only with network time off, and only to a day and a time that are" {
  run time_ set 2026-12-03 22:40
  [ "$status" -eq 1 ]
  [[ $output == *"turn it off first"* ]]
  time_ network off
  for bad in "2026-13-01 10:00" "2026-02-30 10:00" "2026-12-03 24:00" "2026-12-03 9:5" "03/12/2026 22:40" "2026-12-03 22:40;reboot"; do
    run time_ set "${bad% *}" "${bad#* }"
    [ "$status" -eq 1 ]
  done
  fails grep -q set-time "$CALLS"
  time_ set 2026-12-03 22:40
  grep -qx 'timedatectl set-time 2026-12-03 22:40:00' "$CALLS"
}

@test "words it does not take say how it is run, and exit 2" {
  local words
  for words in "zone Europe/Rome Europe/Lisbon" "set 2026-12-03" "zones --all" travel; do
    # shellcheck disable=SC2086 # the words
    run time_ $words
    [ "$status" -eq 2 ]
    [[ $output == *"nova time --help" ]]
  done
  run time_ --help
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Usage: nova time "* ]]
}
