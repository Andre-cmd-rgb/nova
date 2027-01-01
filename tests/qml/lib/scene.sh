# shellcheck shell=bash
# The made-up computer and person that tools/qml-smoke and tools/shell-smoke
# take their pictures of. Sourced with $repo (the sources) and $root (an
# installed tree) set; `set -e` is the caller's.
#
#   scene_bin <dir>      stand-ins for what reaches the hardware, the network
#                        or the session; put it first on PATH
#   scene_home <home>    a person's files: a calendar, copied things, pictures
#   scene_env <home> <runtime dir> <bin>
#                        sets the array `scene`, NAME=value, for env -i
#   scene_start <output> <width> <height> <scale>
#                        in that environment, on a session bus: the system bus,
#                        the computer (stubs/computer) and sound, all ended
#                        with the caller's other jobs
#   scene_theme <theme>  in that environment: what Nova's theme engine makes
#
# Themes are a palette's name, or adaptive-dark and adaptive-light.

stubs=$repo/tests/qml/stubs

scene_bin() {
  local bin=$1 name
  mkdir -p "$bin"
  for name in systemctl systemd-run dbus-update-activation-environment loginctl powerprofilesctl pkexec sudo \
    systemd-inhibit nmcli bluetoothctl rfkill ddcutil uwsm nova-launch lspci flatpak fwupdmgr fprintd-list \
    nova-theme-apply nova-update-run; do
    printf '#!/bin/sh\nexit 0\n' >"$bin/$name"
  done
  # The decoders run as they are: CI's container cannot make the sandbox, and
  # every picture here is made here.
  printf '#!/bin/sh\nshift 2\nexec "$@"\n' >"$bin/nova-sandboxed"
  # Nothing is copied; the clipboard's history waits for it.
  printf '#!/bin/sh\ncase "$*" in *--watch*) exec sleep infinity ;; esac\nexit 1\n' >"$bin/wl-paste"
  cat >"$bin/brightnessctl" <<'EOF'
#!/bin/sh
case "$*" in
  *-m*) echo "intel_backlight,backlight,288,60%,480" ;;
  *max*) echo 480 ;;
  *get*) echo 288 ;;
esac
EOF
  cat >"$bin/curl" <<'EOF'
#!/bin/sh
case "$*" in
  *api.open-meteo.com*)
    day() { date -d "today +$1 day" +%F; }
    printf '{"timezone":"Europe/Zurich","current":{"temperature_2m":17.0,"apparent_temperature":16.0,"relative_humidity_2m":54,"wind_speed_10m":11.0,"weather_code":2,"is_day":1},"daily":{"time":["%s","%s","%s","%s"],"weather_code":[2,1,61,0],"temperature_2m_max":[18,20,16,19],"temperature_2m_min":[9,10,8,11]}}\n' \
      "$(day 0)" "$(day 1)" "$(day 2)" "$(day 3)" ;;
  *) exit 6 ;;
esac
EOF
  cat >"$bin/nova-input" <<'EOF'
#!/bin/sh
[ "$1" = --json ] || exit 0
echo '{"layouts":["us","de:nodeadkeys"],"switch":"alts","caps":"caps-lock","repeat":{"delay":250,"rate":40},"mouse":{"speed":0,"acceleration":true,"natural":false,"leftHanded":false},"touchpad":{"speed":0,"natural":true,"tap":true,"corner":false,"swipe":3},"nonLatin":[]}'
EOF
  printf '#!/bin/sh\necho '\''{"kind":"threshold","limit":80,"on":true,"start":75,"lowest":50,"highest":99}'\''\n' >"$bin/nova-battery-limit"
  # A computer with one thing wrong, not what is wrong with CI's.
  printf '#!/bin/sh\necho '\''%s'\''\n' \
    '{"problems":[{"id":"restart","title":"The computer needs a restart","detail":"A new kernel is installed, and the old one still runs.","fix":["nova-system-reboot"]}]}' >"$bin/nova-doctor"
  for name in catalog installed refresh shots facts aur job autoupdate open; do install -m 755 "$stubs/apps" "$bin/nova-apps-$name"; done
  for name in nova-privacy nova-calendar-sync nova-shortcuts nova-time nova-locale nova-printers; do
    install -m 755 "$stubs/$name" "$bin/$name"
  done
  chmod 755 "$bin"/*
}

# A day <n> from today, as a calendar file writes it.
scene_day() { date -d "today $1 day" +%Y%m%d; }

scene_home() {
  local home=$1 calendar=$1/.local/share/nova/calendar state=$1/.local/state/nova picture name
  # The days and hours are the session's.
  local -x TZ=Europe/Zurich
  mkdir -p "$home/.config/nova" "$calendar" "$state/settings" "$home/Pictures/Wallpapers" "$home/Projects" "$home/Downloads" "$home/Documents"
  printf '{"name":"Zurich","latitude":47.3769,"longitude":8.5417}\n' >"$state/settings/weather.json"
  picture=$(find "$root/usr/share/nova/wallpapers" -name '*.jpg' 2>/dev/null | LC_ALL=C sort | sed -n 1p)
  if [[ -n $picture ]]; then
    cp "$picture" "$home/Pictures/lake.jpg"
    vips thumbnail "$picture" "$home/cover.png" 300 --height 300 --crop centre 2>/dev/null || true
  fi
  cp "$repo/LICENSE" "$home/Documents/Contract.txt"
  cp "$repo/README.md" "$home/Documents/Notes.md"
  mkdir -p "$home/Documents/Invoices" "$home/Documents/Trip to Lisbon"
  head -c 18400 /dev/zero >"$home/Documents/Budget 2026.ods"
  head -c 2310000 /dev/zero >"$home/Documents/Floor plan.pdf"
  touch -d '9 days ago' "$home/Documents/Invoices" "$home/Documents/Budget 2026.ods"
  cp "$repo/src/shell/shell.qml" "$home/Projects/shell.qml"
  cat >"$home/privacy-list" <<'EOF'
{"store":true,"apps":[
 {"id":"com.discordapp.Discord","flatpak":true,"direct":{"network":true,"files":false,"devices":true,"sound":true},"permissions":{"notifications":"yes","background":"yes"}},
 {"id":"org.gnome.Maps","flatpak":true,"direct":{"network":true},"permissions":{"location":"yes"}},
 {"id":"org.gnome.Snapshot","flatpak":true,"direct":{},"permissions":{"camera":"yes","microphone":"no"}}
 ],"location":{"service":false,"weather":"","nightlight":"Rome"}}
EOF
  jq -nc --arg picture "$home/Pictures/lake.jpg" --argjson now "$(date +%s)" '[
    {type: "text", text: "https://cachyos.org/download/", at: ($now - 120)},
    {type: "text", text: "Lunch on Thursday at 12:30? The corner café has a table for us.", at: ($now - 900)},
    {type: "image", path: $picture, at: ($now - 1500)},
    {type: "text", text: "git switch -c fix/battery-icon", at: ($now - 4000)},
    {type: "text", text: "Bahnhofstrasse 12\n8001 Zürich", at: ($now - 90000)},
    {type: "text", text: "#7aa2f7", at: ($now - 200000)}]' >"$state/clipboard-history.json"
  # Updates wait, found just now: nova-update-check asks nobody again.
  jq -n --argjson now "$(date +%s)" '[
    {name: "nova", old: "2.0.1-1", new: "2.0.2-1", size: 9400000, repo: "nova", kind: "nova"},
    {name: "firefox", old: "151.0-1", new: "151.0.2-1", size: 74000000, repo: "extra", kind: "app"},
    {name: "linux-cachyos", old: "6.19.3-2", new: "6.19.4-1", size: 148000000, repo: "cachyos", kind: "system"},
    {name: "mesa", old: "1:26.3.1-1", new: "1:26.3.2-1", size: 31000000, repo: "cachyos", kind: "system"},
    {name: "Flatseal", old: "2.3.1", new: "2.4.0", size: 5200000, repo: "flathub", kind: "flatpak"}] |
    {checked: $now, updates: ., download: (map(.size) | add), restart: true, news: [], error: null}' >"$state/updates.json"
  event() { # calendar file, id, lines...
    local file=$1 id=$2
    shift 2
    { printf 'BEGIN:VEVENT\r\nUID:%s@smoke\r\nDTSTAMP:20261001T000000Z\r\n' "$id"; printf '%s\r\n' "$@"; printf 'END:VEVENT\r\n'; } >>"$file"
  }
  task() { printf 'BEGIN:VTODO\r\nUID:%s@smoke\r\nSUMMARY:%s\r\n%sEND:VTODO\r\n' "$1" "$2" "${3:+DUE;VALUE=DATE:$3$'\r\n'}" >>"$calendar/calendar.ics"; }
  local file
  for file in calendar c0ffee01 c0ffee03; do printf 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Nova//Smoke//EN\r\n' >"$calendar/$file.ics"; done
  # This week: events side by side, one every week, a day off, and tasks for
  # a day, for no day and from days gone by.
  event "$calendar/calendar.ics" standup "DTSTART:$(scene_day 0)T091500" "DTEND:$(scene_day 0)T100000" "RRULE:FREQ=WEEKLY" "SUMMARY:Standup"
  event "$calendar/calendar.ics" lunch "DTSTART:$(scene_day 0)T123000" "DTEND:$(scene_day 0)T133000" "SUMMARY:Lunch with Sam" "LOCATION:Corner café"
  event "$calendar/calendar.ics" call "DTSTART:$(scene_day 0)T120000" "DTEND:$(scene_day 0)T130000" "SUMMARY:Call the bank"
  event "$calendar/calendar.ics" dentist "DTSTART:$(scene_day 1)T150000" "DTEND:$(scene_day 1)T163000" "SUMMARY:Dentist"
  event "$calendar/calendar.ics" gym "DTSTART:$(scene_day 2)T180000" "DTEND:$(scene_day 2)T200000" "SUMMARY:Gym"
  event "$calendar/calendar.ics" off "DTSTART;VALUE=DATE:$(scene_day -1)" "DTEND;VALUE=DATE:$(scene_day 1)" "SUMMARY:Day off"
  event "$calendar/c0ffee01.ics" review "DTSTART:$(scene_day 1)T100000" "DTEND:$(scene_day 1)T113000" "SUMMARY:Design review"
  event "$calendar/c0ffee03.ics" holiday "DTSTART;VALUE=DATE:$(scene_day 2)" "DTEND;VALUE=DATE:$(scene_day 3)" "SUMMARY:Holiday"
  task rent "Pay rent" "$(scene_day 0)"
  task milk "Buy milk"
  task passport "Renew the passport" "$(scene_day -3)"
  for file in calendar c0ffee01 c0ffee03; do printf 'END:VCALENDAR\r\n' >>"$calendar/$file.ics"; done
  # An account's calendars, one hidden, and a subscription, each in its colour.
  cat >"$home/.config/nova/calendars.json" <<'EOF'
{"version": 1,
 "accounts": [{"id": "a1", "type": "caldav", "name": "Work", "user": "sam", "url": "http://127.0.0.1:5232/"}],
 "calendars": [
  {"id": "local", "kind": "local", "name": "Calendar", "color": "accent", "shown": true, "file": "calendar.ics"},
  {"id": "c0ffee01", "account": "a1", "kind": "caldav", "name": "Team", "color": "green", "shown": true, "events": true, "tasks": true, "file": "c0ffee01.ics"},
  {"id": "c0ffee02", "account": "a1", "kind": "caldav", "name": "On call", "color": "orange", "shown": false, "file": "c0ffee02.ics"},
  {"id": "c0ffee03", "kind": "subscription", "name": "Holidays", "color": "red", "shown": true, "readOnly": true, "tasks": false, "host": "example.org", "file": "c0ffee03.ics"}]}
EOF
  # What the kernel says of it: its radios, and its name.
  mkdir -p "$home/sys/rfkill/rfkill0" "$home/sys/rfkill/rfkill1" "$home/sys/dmi"
  printf 'wlan\n' >"$home/sys/rfkill/rfkill0/type"
  printf 'bluetooth\n' >"$home/sys/rfkill/rfkill1/type"
  printf 'LENOVO\n' >"$home/sys/dmi/sys_vendor"
  printf '21J3CTO1WW\n' >"$home/sys/dmi/product_name"
  printf 'ThinkPad X13 Gen 4\n' >"$home/sys/dmi/product_version"
  # The battery, as the kernel gives it, and its last six hours: a run, a
  # charge, and the run now.
  local supply=$home/power/BAT0 full=52500000 now ts step energy
  mkdir -p "$supply" "$state/batterylife"
  now=$(date +%s)
  for step in type:Battery present:1 status:Discharging capacity:84 energy_now:44100000 energy_full:$full \
    energy_full_design:57000000 power_now:6800000 voltage_now:15900000 cycle_count:142; do
    printf '%s\n' "${step#*:}" >"$supply/${step%%:*}"
  done
  for ((step = 180; step >= 1; step--)); do
    ts=$((now - step * 120))
    if ((step > 120)); then energy=$((full - (180 - step) * 210000)); elif ((step > 36)); then energy=$((full - (step - 36) * 150000)); else energy=$((44100000 + step * 230000)); fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t120\n' "$ts" "$( ((step > 120 || step <= 36)) && echo D || echo C)" $((energy * 100 / full)) "$energy" "$full" \
      $((6400000 + step % 6 * 380000)) >>"$state/batterylife/$(date -d "@$ts" +%F).tsv"
  done
  # And what used the processor in those hours, in microseconds.
  for ((step = 5; step >= 0; step--)); do
    ts=$((now - step * 3600))
    for name in '.all 900' '.desktop 150' 'firefox 420' 'foot 90'; do
      printf '%s\t%s\t%s000000\n' "$(date -d "@$ts" +%-H)" "${name% *}" "${name#* }" >>"$state/batterylife/$(date -d "@$ts" +%F).apps"
    done
  done
}

scene_env() {
  local home=$1 run=$2 bin=$3
  mkdir -p "$run"
  chmod 700 "$run"
  # shellcheck disable=SC2034 # the caller's
  scene=(
    HOME="$home" XDG_RUNTIME_DIR="$run" LANG=C.UTF-8 TZ=Europe/Zurich
    PATH="$bin:$root/usr/lib/nova/bin:$root/usr/bin:/usr/bin"
    NOVA_PATH="$root/usr/share/nova" NOVA_BIN="$root/usr/lib/nova/bin" NOVA_LIB="$root/usr/lib/nova" NOVA_SANDBOXED="$bin/nova-sandboxed"
    NOVA_POWER_SOURCE="$run/no-power-source" NOVA_POWER_SUPPLY="$home/power"
    NOVA_RFKILL_PATH="$home/sys/rfkill" NOVA_DMI_PATH="$home/sys/dmi"
    DBUS_SYSTEM_BUS_ADDRESS="unix:path=$run/system-bus" HYPRLAND_INSTANCE_SIGNATURE=nova
    LIBGL_ALWAYS_SOFTWARE=1 QS_DISABLE_FILE_WATCHER=1 QS_NO_RELOAD_POPUP=1 QS_DISABLE_CRASH_HANDLER=1
  )
}

scene_theme() {
  local name=${1%-dark}
  name=${name%-light}
  nova-theme set "$name" >/dev/null
  case $1 in adaptive-*) nova-theme adaptive "${1#adaptive-}" >/dev/null ;; esac
}

# Waits for a file to be there, five seconds at most.
scene_wait() {
  local i
  for ((i = 0; i < 100; i++)); do [[ ! -e $1 ]] || return 0; sleep 0.05; done
  echo "scene: no $1" >&2
  return 1
}

scene_start() {
  local run=$XDG_RUNTIME_DIR
  cat >"$run/system-bus.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <listen>unix:path=$run/system-bus</listen>
  <auth>EXTERNAL</auth>
  <policy context="default"><allow user="*"/><allow own="*"/><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/></policy>
</busconfig>
EOF
  dbus-daemon --config-file="$run/system-bus.conf" --nofork --nopidfile >"$run/system-bus.log" 2>&1 &
  scene_wait "$run/system-bus"
  "$STUBS/computer" "$@" "$HOME/cover.png" >"$run/computer.log" 2>&1 &
  # Speakers and a microphone that go nowhere.
  cat >"$run/pipewire.conf" <<'EOF'
context.properties = { core.daemon = true core.name = pipewire-0 support.dbus = false log.level = 1 }
context.spa-libs = { audio.convert.* = audioconvert/libspa-audioconvert support.* = support/libspa-support }
context.modules = [
  { name = libpipewire-module-protocol-native } { name = libpipewire-module-access } { name = libpipewire-module-metadata }
  { name = libpipewire-module-spa-node-factory } { name = libpipewire-module-client-node } { name = libpipewire-module-adapter }
  { name = libpipewire-module-link-factory }
]
context.objects = [
  { factory = metadata args = { metadata.name = default } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = speakers node.description = "Speakers"
      media.class = Audio/Sink audio.position = [ FL FR ] object.linger = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = headphones node.description = "WH-1000XM5"
      media.class = Audio/Sink audio.position = [ FL FR ] object.linger = true } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = microphone node.description = "Internal Microphone"
      media.class = Audio/Source audio.position = [ FL FR ] object.linger = true } }
]
EOF
  pipewire -c "$run/pipewire.conf" >"$run/pipewire.log" 2>&1 &
  if scene_wait "$run/pipewire-0"; then
    timeout 10 pw-metadata -n default 0 default.audio.sink '{ "name": "speakers" }' Spa:String:JSON >/dev/null || true
    timeout 10 pw-metadata -n default 0 default.audio.source '{ "name": "microphone" }' Spa:String:JSON >/dev/null || true
    local id
    id=$(timeout 10 pw-dump 2>/dev/null | jq -r 'first(.[] | select(.info.props["node.name"]? == "speakers") | .id) // empty')
    [[ -z $id ]] || timeout 10 pw-cli set-param "$id" Props '{ channelVolumes: [ 0.064, 0.064 ], mute: false }' >/dev/null || true
  fi
  local i
  for ((i = 0; i < 100; i++)); do ! grep -q ready "$run/computer.log" || return 0; sleep 0.05; done
  echo "scene: the computer did not start: $(cat "$run/computer.log")" >&2
  return 1
}

# Pictures in one, each with its name: a look at all of them at once.
scene_sheet() { # <folder> <picture>
  command -v montage >/dev/null || return 0
  (cd "$1" && montage -label '%t' ./*.png -resize '640x>' -geometry +12+12 -tile 4x -background '#808080' -pointsize 16 "$2") 2>/dev/null || true
}
