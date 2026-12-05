#!/usr/bin/env bats

# nova time: the time zone, network time and the clock, through a timedatectl
# of the test's own that keeps its answers in a file and logs what it is
# asked. Nothing here reaches timedated, or this computer's clock or zone.
# The zones are a tzdata of the test's own; its timedatectl cannot list
# them, as one with no system bus cannot.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/share" NOVA_ZONEINFO="$SCRATCH/zoneinfo"
  export CALLS="$SCRATCH/calls" SHOW="$SCRATCH/show"
  mkdir -p "$HOME" "$NOVA_PATH/default" "$NOVA_ZONEINFO" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  printf 'IT\tItaly\nPT\tPortugal\nUS\tUnited States\n' >"$NOVA_ZONEINFO/iso3166.tab"
  printf '# a comment\nIT\t+4154+01229\tEurope/Rome\nPT\t+3843-00908\tEurope/Lisbon\nUS\t+404251-0740023\tAmerica/New_York\n' \
    >"$NOVA_ZONEINFO/zone.tab"
  # tzdata's zones (Z) and links (L), among its rules (R) and a zone's
  # further lines; Europe/Atlantis has no file, as timedated would refuse it.
  cat >"$NOVA_ZONEINFO/tzdata.zi" <<'ZI'
# version test
R d 1916 o - Jun 14 23s 1 S
Z America/New_York -4:56:2 - LMT 1883 N 18 17u
-5 u E%sT
Z Etc/GMT+5 -5 - -05
Z Europe/Lisbon -0:36:45 - LMT 1884
0 E WE%sT
Z Europe/Rome 0:49:56 - LMT 1866 D 12
1 c CE%sT
L Europe/Rome Europe/Vatican
Z Europe/Atlantis 1 - CET
ZI
  mkdir -p "$NOVA_ZONEINFO/America" "$NOVA_ZONEINFO/Etc" "$NOVA_ZONEINFO/Europe"
  touch "$NOVA_ZONEINFO"/{America/New_York,Etc/GMT+5,Europe/Lisbon,Europe/Rome,Europe/Vatican,UTC}
  printf 'Timezone=Europe/Rome\nLocalRTC=no\nCanNTP=yes\nNTP=yes\nNTPSynchronized=yes\n' >"$SHOW"
  cat >"$SCRATCH/bin/timedatectl" <<'STUB'
#!/bin/bash
echo "timedatectl $*" >>"$CALLS"
[[ $1 != --no-ask-password ]] || shift
case $1 in
  show) cat "$SHOW" ;;
  list-timezones) echo "Failed to connect to system scope bus via local transport: No such file or directory" >&2; exit 1 ;;
  set-timezone) [[ -z ${TIMEDATE_REFUSES:-} ]] && sed -i "s|^Timezone=.*|Timezone=$2|" "$SHOW" ;;
  set-ntp) sed -i "s|^NTP=.*|NTP=$([[ $2 == true ]] && echo yes || echo no)|" "$SHOW" ;;
  set-time) ;;
  *) exit 1 ;;
esac
STUB
  printf '#!/bin/bash\necho "nova-shell $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-shell"
  printf '#!/bin/bash\necho "notify $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-notification-send"
  # polkit's answer for setting the zone with no password: yes (0), or a
  # password wanted (2) where PKCHECK_STATUS says so.
  printf '#!/bin/bash\necho "pkcheck $*" >>"$CALLS"\nexit "${PKCHECK_STATUS:-0}"\n' >"$SCRATCH/bin/pkcheck"
  # The account's name and its groups, as the user database has them: an
  # administrator's, unless ID_GROUPS says not. The process's own groups
  # (`id -nG` alone) are none, as those of a login from before the account
  # was put in wheel or taken out. Anything else asked, the real id's
  # answer (by its path, never its name).
  cat >"$SCRATCH/bin/id" <<'STUB'
#!/bin/bash
case $* in
  -un) echo someone ;;
  "-nG -- someone") echo "${ID_GROUPS-someone wheel}" ;;
  -nG) echo someone ;;
  *) exec /usr/bin/id "$@" ;;
esac
STUB
  chmod +x "$SCRATCH"/bin/*
  ln -s "$REPO_ROOT/src/cli/bin/nova-shell-config" "$SCRATCH/bin/nova-shell-config"
  ln -s "$REPO_ROOT/src/cli/bin/nova-zones" "$SCRATCH/bin/nova-zones"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

time_() { "$REPO_ROOT/src/cli/bin/nova-time" "$@"; }

@test "the zone, its city and country, and network time, as Settings reads them" {
  run time_ --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"zone":"Europe/Rome","city":"Rome","country":"Italy","ntp":true,"canNtp":true,"synced":true,"automaticZone":false,"canAutomaticZone":true}' ]
  run time_
  [ "${lines[0]}" = "Time zone: Rome, Italy (Europe/Rome)" ]
  [ "${lines[1]}" = "Network time: on, synchronised" ]
}

@test "the zones to choose from: a country's, and UTC, by city; every name as text" {
  run time_ zones --json
  [ "$status" -eq 0 ]
  [ "$output" = '[{"zone":"Europe/Lisbon","city":"Lisbon","country":"Portugal"},{"zone":"America/New_York","city":"New York","country":"United States"},{"zone":"Europe/Rome","city":"Rome","country":"Italy"},{"zone":"UTC","city":"UTC","country":""}]' ]
  run time_ zones
  [ "$output" = "$(printf '%s\n' America/New_York Etc/GMT+5 Europe/Lisbon Europe/Rome Europe/Vatican UTC)" ]
}

@test "a zone is checked against tzdata here, not through the system bus timedatectl list-timezones needs" {
  # The weather's zone counted as one that will never be set when the bus
  # did not answer: a zone tzdata has, a link's name too, is one.
  time_ zone automatic on
  run time_ zone --automatic Europe/Vatican
  [ "$status" -eq 0 ]
  grep -qx 'timedatectl --no-ask-password set-timezone Europe/Vatican' "$CALLS"
  # timedated not setting it either, for now (75), for the weather to try
  # again; not the 1 of a zone that is none.
  TIMEDATE_REFUSES=1 run time_ zone --automatic Europe/Lisbon
  [ "$status" -eq 75 ]
  # A name tzdata gives without its file, and one it does not give, are none.
  run time_ zone --automatic Europe/Atlantis
  [ "$status" -eq 1 ]
  run time_ zone --automatic Europe/Paris
  [ "$status" -eq 1 ]
  fails grep -q 'set-timezone Europe/\(Atlantis\|Paris\)' "$CALLS"
}

@test "UTC is a zone with no file, and without tzdata.zi the zones are zone1970.tab's, as timedated has them" {
  # timedated sets UTC whether its file is there or not, and reads
  # zone1970.tab where a tzdata has no tzdata.zi.
  rm "$NOVA_ZONEINFO/UTC"
  run time_ zones
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' America/New_York Etc/GMT+5 Europe/Lisbon Europe/Rome Europe/Vatican UTC)" ]
  run time_ zone UTC
  [ "$status" -eq 0 ]
  grep -qx 'timedatectl set-timezone UTC' "$CALLS"
  # zone1970.tab's third field, where the first is no comment; a zone with
  # no file is none there too.
  rm "$NOVA_ZONEINFO/tzdata.zi"
  printf '#codes\tcoordinates\tTZ\tcomments\nIT,SM,VA\t+4154+01229\tEurope/Rome\nPT\t+3843-00908\tEurope/Lisbon\tPortugal (mainland)\n# US\t+404251-0740023\tAmerica/New_York\nAQ\t-7824+10654\tAntarctica/Vostok\tVostok\n' \
    >"$NOVA_ZONEINFO/zone1970.tab"
  run time_ zones
  [ "$output" = "$(printf '%s\n' Europe/Lisbon Europe/Rome UTC)" ]
  run time_ zone Europe/Vatican
  [ "$status" -eq 1 ]
  # And with neither, UTC alone.
  rm "$NOVA_ZONEINFO/zone1970.tab"
  run time_ zones
  [ "$output" = UTC ]
}

@test "a zone is set through timedated, the clock told, and a zone by hand turns the automatic one off" {
  time_ zone automatic on
  [ "$(time_ zone automatic)" = on ]
  run time_ zone Europe/Lisbon
  [ "$status" -eq 0 ]
  [ "$output" = "The time zone is Lisbon, Portugal (Europe/Lisbon)." ]
  grep -qx 'timedatectl set-timezone Europe/Lisbon' "$CALLS"
  grep -qx 'nova-shell -q nova.clock refresh' "$CALLS"
  [ "$(time_ zone)" = Europe/Lisbon ]
  [ "$(time_ zone automatic)" = off ]
  [ "$(jq -c .timeZone "$HOME/.config/nova/shell.json")" = '{"automatic":false}' ]
}

@test "a zone that is not one is refused before timedated is asked" {
  local zone
  for zone in Europe/Atlantis '../../etc/passwd' 'Europe/Rome;reboot' '-h' 'Europe//Rome' ''; do
    run time_ zone "$zone" x
    [ "$status" -ne 0 ]
  done
  run time_ zone Europe/Atlantis
  [ "$status" -eq 1 ]
  [[ $output == *"no time zone 'Europe/Atlantis'"* ]]
  fails grep -q "timedatectl.* set-timezone" "$CALLS"
}

@test "the weather's zone counts only while the zone follows it, asks nothing, and says what it did" {
  time_ zone --automatic Europe/Lisbon
  fails grep -q "timedatectl.* set-timezone" "$CALLS"
  time_ zone automatic on
  time_ zone --automatic Europe/Rome
  fails grep -q "timedatectl.* set-timezone" "$CALLS"
  time_ zone --automatic Europe/Lisbon
  grep -qx 'timedatectl --no-ask-password set-timezone Europe/Lisbon' "$CALLS"
  grep -q '^notify Time zone changed to Lisbon, Portugal' "$CALLS"
  [ "$(time_ zone automatic)" = on ]
  run time_ zone --automatic 'Mars/Olympus'
  [ "$status" -eq 1 ]
}

@test "an account that may not set the zone with no password cannot have it follow the weather, and is told why" {
  export PKCHECK_STATUS=2 ID_GROUPS=someone
  [ "$(time_ --json | jq .canAutomaticZone)" = false ]
  grep -qx "pkcheck --action-id org.freedesktop.timedate1.set-timezone --process [0-9]*" "$CALLS"
  run time_ zone automatic on
  [ "$status" -eq 1 ]
  [[ $output == *"only an administrator's account can have the time zone set automatically"* ]]
  [ "$(time_ zone automatic)" = off ]
  # An administrator away from the computer (over SSH) is told that.
  ID_GROUPS="someone wheel" run time_ zone automatic on
  [ "$status" -eq 1 ]
  [[ $output == *"only an administrator at the computer can have the time zone set automatically"* ]]
  # On from before (the account since taken out of wheel): refused by
  # timedated, it turns itself off, and says so once.
  PKCHECK_STATUS=0 time_ zone automatic on
  TIMEDATE_REFUSES=1 run time_ zone --automatic Europe/Lisbon
  [ "$status" -eq 1 ]
  [ "$(time_ zone automatic)" = off ]
  [ "$(grep -c '^notify Time zone not changed Only an administrator' "$CALLS")" -eq 1 ]
}

@test "an administrator's automatic zone refused while another session is in front stays on, for the next change" {
  # A switch to another console, or another person's login in front:
  # timedated refuses, and polkit says a password would be wanted.
  time_ zone automatic on
  PKCHECK_STATUS=2 TIMEDATE_REFUSES=1 run time_ zone --automatic Europe/Lisbon
  # 75, for the weather to try again; not the 1 of a zone that is none.
  [ "$status" -eq 75 ]
  [ "$(time_ zone automatic)" = on ]
  fails grep -q '^notify' "$CALLS"
  run time_ zone --automatic Mars/Olympus
  [ "$status" -eq 1 ]
  # Back in front, the next one goes through.
  time_ zone --automatic Europe/Lisbon
  [ "$(time_ zone)" = Europe/Lisbon ]
}

@test "words it does not take say how it is run, and exit 2; --help is its header's, with nothing else on PATH" {
  run time_ zone Europe/Rome Europe/Lisbon
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-time zone <Area/City>" ]
  run time_ set 2026-12-03
  [ "$status" -eq 2 ]
  run time_ zones --all
  [ "$status" -eq 2 ]
  run time_ travel
  [ "$status" -eq 2 ]
  [ "$output" = "nova-time: no command 'travel'; try nova time --help" ]
  PATH=/usr/bin:/bin run "$REPO_ROOT/src/cli/bin/nova-time" --help
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Usage: nova-time [--json | zones [--json] | zone [<Area/City> | automatic [on|off]] | network [on|off] | set <YYYY-MM-DD> <HH:MM>]" ]
  fails grep -q 'set-' "$CALLS"
}

@test "network time on and off" {
  run time_ network off
  [ "$output" = "Network time is off." ]
  grep -qx 'timedatectl set-ntp false' "$CALLS"
  [ "$(time_ network)" = off ]
  time_ network on
  [ "$(time_ network)" = on ]
  run time_ network maybe
  [ "$status" -eq 1 ]
  sed -i 's/^CanNTP=.*/CanNTP=no/' "$SHOW"
  run time_ network on
  [ "$status" -eq 1 ]
  [[ $output == *systemd-timesyncd* ]]
}

@test "the clock is set by hand only with network time off, and only to a day and a time that are" {
  run time_ set 2026-12-03 22:40
  [ "$status" -eq 1 ]
  [[ $output == *"turn it off first"* ]]
  time_ network off
  for bad in "2026-13-01 10:00" "2026-02-30 10:00" "2026-12-03 24:00" "2026-12-03 9:5" "03/12/2026 22:40" "2026-12-03 22:40;reboot"; do
    run time_ set ${bad% *} "${bad#* }"
    [ "$status" -eq 1 ]
  done
  fails grep -q set-time "$CALLS"
  run time_ set 2026-12-03 22:40
  [ "$status" -eq 0 ]
  grep -qx 'timedatectl set-time 2026-12-03 22:40:00' "$CALLS"
}

@test "the menu's time zone picker sets through nova time" {
  ln -s "$REPO_ROOT/src/cli/bin/nova-time" "$SCRATCH/bin/nova-time"
  printf '#!/bin/bash\ncat >"$SCRATCH/offered"\necho Europe/Lisbon\n' >"$SCRATCH/bin/nova-menu-select"
  chmod +x "$SCRATCH/bin/nova-menu-select"
  run "$REPO_ROOT/src/cli/bin/nova-menu-timezone"
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$SCRATCH/offered")" -eq 6 ]
  grep -qx 'timedatectl set-timezone Europe/Lisbon' "$CALLS"
  grep -qx 'notify The time zone is Lisbon, Portugal (Europe/Lisbon).' "$CALLS"
}
