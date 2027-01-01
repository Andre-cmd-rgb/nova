#!/usr/bin/env bats

# nova privacy: what sandboxed apps may use, read from and written to the
# desktop portal's permission store through busctl, and what Flatpak gives
# them without asking, read from its files and changed through flatpak.
# busctl is a stub that keeps a store of its own in a file (tables of ids of
# apps' answers, as xdg-permission-store keeps them); Flatpak's folders are
# the test's.

load ../test_helper

PRIVACY="$REPO_ROOT/src/cli/bin/nova-privacy"

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" STORE_FILE="$SCRATCH/store.json" CALLS="$SCRATCH/calls"
  export NOVA_GEOCLUE_SERVICE="$SCRATCH/geoclue.service"
  export FLATPAK_SYSTEM_DIR="$SCRATCH/system" FLATPAK_USER_DIR="$SCRATCH/user"
  mkdir -p "$HOME" "$SCRATCH/bin"
  : >"$CALLS"
  # The store: {"<table>": {"<id>": {"<app>": [values]}}}. Lookup of an id
  # it does not have fails, as the real one does; a call with no store
  # ($STORE_FILE gone) fails as one with nobody on the bus would.
  cat >"$SCRATCH/bin/busctl" <<'STUB'
#!/bin/bash
args=("$@")
[[ ${args[0]} == --user ]] || { echo "busctl stub: not the user's bus: $*" >&2; exit 2; }
[[ -f $STORE_FILE ]] || { echo "Failed to call method: no such name" >&2; exit 1; }
args=("${args[@]:1}")
[[ ${args[0]} == --json=short ]] && args=("${args[@]:1}")
# Every call ends busctl's options with --, so that no app id is one.
[[ ${args[0]} == -- ]] || { echo "busctl stub: no -- before the call: $*" >&2; exit 2; }
args=("${args[@]:1}")
[[ ${args[0]} == call && ${args[1]} == org.freedesktop.impl.portal.PermissionStore && ${args[2]} == /org/freedesktop/impl/portal/PermissionStore ]] ||
  { echo "busctl stub: unexpected call: $*" >&2; exit 2; }
iface=${args[3]} method=${args[4]}
set -- "${args[@]:6}"
if [[ $iface == org.freedesktop.DBus.Peer && $method == Ping ]]; then exit 0; fi
[[ $iface == org.freedesktop.impl.portal.PermissionStore ]] || { echo "busctl stub: unexpected interface $iface" >&2; exit 2; }
echo "$method $*" >>"$CALLS"
case $method in
  Lookup)
    jq -ce --arg t "$1" --arg i "$2" '.[$t][$i] // empty | {type: "a{sas}v", data: [., {type: "y", data: 0}]}' "$STORE_FILE" ||
      { echo "Call failed: No entry for $2" >&2; exit 1; }
    ;;
  List) jq -c --arg t "$1" '{type: "as", data: [(.[$t] // {} | keys)]}' "$STORE_FILE" ;;
  GetPermission) jq -c --arg t "$1" --arg i "$2" --arg a "$3" '{type: "as", data: [(.[$t][$i][$a] // [])]}' "$STORE_FILE" ;;
  SetPermission)
    table=$1 id=$3 app=$4 count=$5
    shift 5
    values=$(printf '%s\n' "${@:1:$count}" | jq -Rsc 'split("\n")[:-1]')
    jq --arg t "$table" --arg i "$id" --arg a "$app" --argjson v "$values" '.[$t][$i][$a] = $v' "$STORE_FILE" >"$STORE_FILE.new" && mv "$STORE_FILE.new" "$STORE_FILE"
    ;;
  DeletePermission)
    jq --arg t "$1" --arg i "$2" --arg a "$3" 'del(.[$t][$i][$a])' "$STORE_FILE" >"$STORE_FILE.new" && mv "$STORE_FILE.new" "$STORE_FILE"
    ;;
  *) echo "busctl stub: unexpected method $method" >&2; exit 2 ;;
esac
STUB
  printf '#!/bin/bash\necho "flatpak $*" >>"$CALLS"\n' >"$SCRATCH/bin/flatpak"
  printf '#!/bin/sh\necho "{\\"name\\":\\"Rome\\",\\"lat\\":41.9,\\"lon\\":12.5}"\n' >"$SCRATCH/bin/nova-nightlight-place"
  chmod +x "$SCRATCH/bin/"*
  export PATH="$SCRATCH/bin:$PATH"
  # The store's tables as the portal fills them.
  cat >"$STORE_FILE" <<'JSON'
{"devices":{"camera":{"org.gnome.Snapshot":["yes"],"com.discordapp.Discord":["no"]},"microphone":{"com.discordapp.Discord":["ask"]}},
 "location":{"location":{"org.gnome.Maps":["EXACT","1764000000"],"org.gnome.Weather":["NONE","0"]}},
 "notifications":{"notification":{"com.discordapp.Discord":["yes"]}},
 "screencast":{"a1b2c3":{"com.discordapp.Discord":[]}},
 "documents":{"d1":{"com.discordapp.Discord":["read"]},"d2":{"com.discordapp.Discord":["read","write"]}}}
JSON
  made system com.discordapp.Discord 'shared=network;ipc;\nsockets=x11;pulseaudio;wayland;\ndevices=all;\nfilesystems=xdg-download;'
  made user org.gnome.Snapshot 'sockets=wayland;\ndevices=dri;'
}

teardown() { teardown_scratch; }

# An app installed for everybody or for the user, as its maker made it.
made() { # system|user app context
  write_file "$SCRATCH/$1/app/$2/current/active/metadata" "$(printf '[Application]\nname=%s\n\n[Context]\n%b\n\n[Session Bus Policy]\nshared=network\n' "$2" "$3")"$'\n'
}
# A change of it, by the user or for everybody, to one app or all of them.
override() { # system|user app|global context
  write_file "$SCRATCH/$1/overrides/$2" "$(printf '[Context]\n%b' "$3")"$'\n'
}

app() { jq -c --arg id "$1" '.apps[] | select(.id == $id) | [.flatpak, .direct, .permissions]' <<<"$output"; }

@test "--json: each app's answers, its own permissions, and what uses the location" {
  run "$PRIVACY" --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.store, [.apps[].id]]' <<<"$output")" = '[true,["com.discordapp.Discord","org.gnome.Maps","org.gnome.Snapshot","org.gnome.Weather"]]' ]
  [ "$(app com.discordapp.Discord)" = '[true,{"network":true,"devices":true,"sound":true},{"camera":"no","microphone":"ask","notifications":"yes"}]' ]
  [ "$(app org.gnome.Snapshot)" = '[true,{},{"camera":"yes"}]' ]
  # The location's accuracy as allowed or not; an app the store remembers
  # but that is not installed as a Flatpak is said so.
  [ "$(app org.gnome.Maps)" = '[false,{},{"location":"yes"}]' ]
  [ "$(app org.gnome.Weather)" = '[false,{},{"location":"no"}]' ]
  [ "$(jq -c .location <<<"$output")" = '{"service":false,"weather":"","nightlight":"Rome"}' ]

  touch "$NOVA_GEOCLUE_SERVICE"
  write_file "$HOME/.local/state/nova/settings/weather.json" '{"name":"Bologna","lat":44.5,"lon":11.3}'
  run "$PRIVACY" --json
  [ "$(jq -c .location <<<"$output")" = '{"service":true,"weather":"Bologna","nightlight":"Rome"}' ]
}

@test "the list in words" {
  run "$PRIVACY"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "com.discordapp.Discord" ]
  [ "${lines[1]}" = "  camera: not allowed" ]
  [ "${lines[2]}" = "  microphone: asks" ]
  [ "${lines[3]}" = "  notifications: allowed" ]
  [ "${lines[4]}" = "  network: allowed, without asking" ]
  [ "${lines[7]}" = "org.gnome.Maps (not a Flatpak)" ]
}

@test "allow and deny: an app's answer, the location's as its accuracy with its last use kept" {
  "$PRIVACY" allow com.discordapp.Discord camera
  "$PRIVACY" deny org.gnome.Snapshot camera
  "$PRIVACY" deny org.gnome.Maps location
  "$PRIVACY" allow org.gnome.Weather location
  "$PRIVACY" allow org.example.New screenshot
  [ "$(jq -c '[.devices.camera, .location.location, .screenshot.screenshot]' "$STORE_FILE")" = \
    '[{"org.gnome.Snapshot":["no"],"com.discordapp.Discord":["yes"]},{"org.gnome.Maps":["NONE","1764000000"],"org.gnome.Weather":["EXACT","0"]},{"org.example.New":["yes"]}]' ]
  grep -qx 'SetPermission devices true camera com.discordapp.Discord 1 yes' "$CALLS"
}

@test "reset: the app's answers and shared screens forgotten, no one else's, and never the files it was given" {
  "$PRIVACY" reset com.discordapp.Discord
  [ "$(jq -c '[.devices, .notifications, .screencast]' "$STORE_FILE")" = \
    '[{"camera":{"org.gnome.Snapshot":["yes"]},"microphone":{}},{"notification":{}},{"a1b2c3":{}}]' ]
  [ "$(jq -c .location "$STORE_FILE")" = '{"location":{"org.gnome.Maps":["EXACT","1764000000"],"org.gnome.Weather":["NONE","0"]}}' ]
  # The file picker's grants are kept, and their table is not even listed.
  [ "$(jq -c .documents "$STORE_FILE")" = '{"d1":{"com.discordapp.Discord":["read"]},"d2":{"com.discordapp.Discord":["read","write"]}}' ]
  fails grep -q documents "$CALLS"
  # Each table's ids listed once.
  [ "$(grep -c '^List ' "$CALLS")" -eq 8 ]
  [ "$(grep '^List ' "$CALLS" | sort -u | wc -l)" -eq 8 ]
  # Nothing to forget is no failure.
  "$PRIVACY" reset org.example.Nothing
}

@test "what an app may use without asking is read with every change of it, the later over the earlier" {
  made system org.example.Files 'shared=network;\nfilesystems=host;'
  made system org.example.Sound 'sockets=pulseaudio;'
  override system global 'shared=!network;'
  override system org.example.Files 'filesystems=!host:reset;'
  override user org.example.Files 'shared=network;'
  override user global 'sockets=!pulseaudio;'
  override user org.example.Sound 'sockets=pulseaudio;'
  run "$PRIVACY" --json
  [ "$(app org.example.Files)" = '[true,{"network":true,"files":false},{}]' ]
  [ "$(app org.example.Sound)" = '[true,{"sound":true},{}]' ]
  [ "$(app com.discordapp.Discord)" = '[true,{"network":false,"devices":true,"sound":false},{"camera":"no","microphone":"ask","notifications":"yes"}]' ]
}

@test "it is changed for the user alone, and reset with the answers" {
  "$PRIVACY" deny com.discordapp.Discord network
  "$PRIVACY" deny com.discordapp.Discord files
  "$PRIVACY" allow com.discordapp.Discord sound
  [ "$(grep flatpak "$CALLS")" = "$(printf 'flatpak override --user %s com.discordapp.Discord\n' --unshare=network '--nofilesystem=home --nofilesystem=host' --socket=pulseaudio)" ]
  "$PRIVACY" reset com.discordapp.Discord
  fails grep -q -- --reset "$CALLS"
  override user com.discordapp.Discord 'shared=!network;'
  "$PRIVACY" reset com.discordapp.Discord
  grep -qx 'flatpak override --user --reset com.discordapp.Discord' "$CALLS"
}

@test "all your files, allowed again: as much of them as the app was made to have" {
  made system org.example.Files 'shared=network;\nfilesystems=host:ro;xdg-music;'
  "$PRIVACY" allow org.example.Files files
  "$PRIVACY" allow com.discordapp.Discord files
  [ "$(cat "$CALLS")" = "$(printf 'flatpak override --user --filesystem=%s\n' 'host:ro org.example.Files' 'home com.discordapp.Discord')" ]
}

@test "a wrong app, permission or verb is refused, as a usage error, before the store is asked" {
  run "$PRIVACY" allow org.gnome.Maps camera2
  [ "$status" -eq 2 ]
  [[ $output == "nova-privacy: no permission 'camera2'"* ]]
  run "$PRIVACY" allow org.gnome.Maps
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova privacy "* ]]
  run "$PRIVACY" frobnicate
  [ "$status" -eq 2 ]
  # An id that begins with - is no app's: busctl would read it as its option
  # (-H <host> runs ssh), flatpak too.
  local id
  for id in --version -H .hidden - 'a b' ../x; do
    run "$PRIVACY" allow "$id" camera
    [ "$status" -eq 2 ]
    [[ $output == "nova-privacy: not an app id"* ]]
    run "$PRIVACY" reset "$id"
    [ "$status" -eq 2 ]
  done
  [ ! -s "$CALLS" ]
}

@test "with no store on the bus, what Flatpak gives is listed all the same, and an answer fails" {
  mv "$STORE_FILE" "$SCRATCH/gone"
  run "$PRIVACY" --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.store, [.apps[].id]]' <<<"$output")" = '[false,["com.discordapp.Discord","org.gnome.Snapshot"]]' ]
  run "$PRIVACY" allow org.gnome.Maps location
  [ "$status" -eq 1 ]
  [ "$output" = "nova-privacy: the change was not made; try again" ]
}
