#!/usr/bin/env bats

# WirePlumber's hook that moves sound to a new output as it is plugged in
# (data/audio/wireplumber/new-output.lua). First in a PipeWire and a
# WirePlumber of the test's own, with Nova's fragment as installed: no bus,
# no device monitors, outputs made by hand. That shows WirePlumber loads it
# and its history does the rest. Then the script alone, by lua, against
# stand-ins for WirePlumber's API, for the outputs a test cannot make: the
# display outputs of NVIDIA's, Intel's and AMD's cards, with or without a
# monitor on them. Each run there is one look for the default output, as
# WirePlumber makes at each change, with the outputs and routes a test gives
# as a Lua table (SCENARIO).

load ../test_helper

script="$REPO_ROOT/data/audio/wireplumber/new-output.lua"
fragment="$REPO_ROOT/data/audio/wireplumber/60-nova-new-output.conf"

setup() {
  setup_scratch
  pids=()
  export STATE="$SCRATCH/state" SCRIPT="$script"
  not_first_run
  cat >"$SCRATCH/harness.lua" <<'EOF'
local scenario = load ("return " .. os.getenv ("SCENARIO")) ()
local function noop () end
Log = { open_topic = function () return { info = noop, debug = noop, warning = noop, notice = noop } end }
Constraint = function (t) return t end
EventInterest = function (t) return t end
Json = { Object = function (t) return { to_string = function () return '{"name":"' .. t.name .. '"}' end } end,
  Raw = function (s) return { parse = function () return { name = s:match ('"name":"([^"]*)"') } end } end }

-- The state file, a key=value a line.
State = function ()
  return {
    load = function ()
      local t = {}
      for line in io.lines (os.getenv ("STATE")) do
        local k, v = line:match ("^([^=]+)=(.*)$")
        if k then t [k] = v end
      end
      return t
    end,
    save_after_timeout = function (_, t)
      local keys = {}
      for k in pairs (t) do keys [#keys + 1] = k end
      table.sort (keys)
      local f = io.open (os.getenv ("STATE"), "w")
      for _, k in ipairs (keys) do f:write (k .. "=" .. t [k] .. "\n") end
      f:close ()
    end,
  }
end

-- WirePlumber's clock: 0 as the script loads, LATER_USEC at the look.
local clock_reads = 0
GLib = { get_monotonic_time = function ()
  clock_reads = clock_reads + 1
  return clock_reads == 1 and 0 or tonumber (os.getenv ("LATER_USEC") or "0")
end }

local hook
SimpleEventHook = function (t) return { register = function () hook = t end } end
dofile (os.getenv ("SCRIPT"))

-- Devices by id, each with its routes; the metadata's writes.
local written = {}
local devices = {}
for id, routes in pairs (scenario.devices or {}) do
  devices [id] = {
    iterate_params = function (_, which)
      local i = 0
      return function ()
        i = i + 1
        local r = routes [i]
        if which ~= "Route" or not r then return nil end
        return { parse = function () return { pod_type = "Object", object_id = "Route", properties = r } end }
      end
    end,
  }
end
local oms = {
  device = { lookup = function (_, c) return devices [tonumber (c [1] [3])] end },
  metadata = { lookup = function () return {
    set = function (_, _, key, _, value) written [#written + 1] = key .. " " .. value end,
    -- The output the user chose last, if the scenario has one.
    find = function (_, _, key)
      if key == "default.configured.audio.sink" and scenario.configured then return '{"name":"' .. scenario.configured .. '"}', "Spa:String:JSON" end
      return nil
    end,
  } end },
}
-- What WirePlumber's own hooks chose before this one, if anything.
local data = { ["available-nodes"] = { parse = function () return scenario.nodes end },
  ["selected-node"] = scenario.selected }
local event = {
  get_properties = function () return { ["default-node.type"] = scenario.kind or "audio.sink" } end,
  get_data = function (_, k) return data [k] end,
  set_data = function (_, k, v) data [k] = v end,
  get_source = function () return { call = function (_, _, which) return oms [which] end } end,
}

-- The hook is one among WirePlumber's that pick the default output: it waits
-- for theirs, comes before the one that applies it, and only for outputs.
assert (hook.name == "nova/new-output")
assert (hook.before == "default-nodes/apply-default-node")
local wants_sinks = false
for _, c in ipairs (hook.interests [1]) do
  if c [1] == "default-node.type" and c [3] == "audio.sink" then wants_sinks = true end
end
assert (wants_sinks)
hook.execute (event)
for _, line in ipairs (written) do print ("wrote " .. line) end
print ("selected " .. tostring (data ["selected-node"]))
EOF
}

# The script's state as after its first run, with nothing offered yet; and
# the outputs offered, without that line or the one the hook chose last.
not_first_run() { echo first-run=done >"$STATE"; }
offered() { grep -v '^first-run=\|^chosen=' "$STATE" || true; }

teardown() {
  local pid
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  teardown_scratch
}

# A PipeWire and a WirePlumber of the test's own; Nova's files where the
# package puts them, under a share directory of the test's.
wireplumber_up() { pipewire_up && wireplumber_start; }

pipewire_up() {
  command -v pipewire wireplumber pw-cli pw-metadata wpctl >/dev/null || { echo "needs pipewire and wireplumber" >&2; return 1; }
  local share=$SCRATCH/share/wireplumber
  install -Dm644 "$script" "$share/scripts/nova/new-output.lua"
  install -Dm644 "$fragment" "$share/wireplumber.conf.d/60-nova-new-output.conf"
  mkdir -p "$SCRATCH/home/.config/wireplumber/wireplumber.conf.d" "$SCRATCH/home/.local/state"
  cat >"$SCRATCH/home/.config/wireplumber/wireplumber.conf.d/10-test.conf" <<'CONF'
wireplumber.profiles = {
  main = {
    monitor.alsa = disabled
    monitor.alsa-midi = disabled
    monitor.bluez = disabled
    monitor.bluez-midi = disabled
    monitor.bluez.seat-monitoring = disabled
    monitor.v4l2 = disabled
    monitor.libcamera = disabled
    support.dbus = disabled
    support.reserve-device = disabled
    support.portal-permissionstore = disabled
    support.logind = disabled
  }
}
CONF
  run_env=(env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PIPEWIRE_RUNTIME_DIR="$XDG_RUNTIME_DIR"
    XDG_CONFIG_HOME="$SCRATCH/home/.config" XDG_STATE_HOME="$SCRATCH/home/.local/state"
    XDG_DATA_HOME="$SCRATCH/home/.local/share" XDG_DATA_DIRS="$SCRATCH/share:/usr/share"
    DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent/nova-test-bus PATH=/usr/bin PIPEWIRE_LOG_SYSTEMD=false)
  "${run_env[@]}" pipewire >"$SCRATCH/pipewire.log" 2>&1 &
  pids+=($!)
  local _
  for _ in {1..100}; do [ -S "$XDG_RUNTIME_DIR/pipewire-0" ] && break; sleep 0.1; done
}

# WirePlumber, past the hook's first run unless FIRST_RUN=yes, on the
# PipeWire of pipewire_up.
wireplumber_start() {
  local _
  if [ "${FIRST_RUN:-}" != yes ]; then
    mkdir -p "$SCRATCH/home/.local/state/wireplumber"
    printf '[nova-new-output]\nfirst-run=done\n' >"$SCRATCH/home/.local/state/wireplumber/nova-new-output"
  fi
  "${run_env[@]}" WIREPLUMBER_DEBUG=2,s-nova-new-output:4 wireplumber >"$SCRATCH/wireplumber.log" 2>&1 &
  pids+=($!)
  for _ in {1..100}; do grep -q 'loading components, closing' "$SCRATCH/wireplumber.log" 2>/dev/null && return 0; sleep 0.1; done
  # WIREPLUMBER_DEBUG=2 is quiet about the end of loading: the metadata is
  # the sign WirePlumber is up.
  for _ in {1..100}; do pw pw-metadata -n default 0 >/dev/null 2>&1 && return 0; sleep 0.1; done
  echo "WirePlumber did not start" >&2
  cat "$SCRATCH/wireplumber.log" >&2
  return 1
}

pw() { timeout 10 "${run_env[@]}" "$@"; }

# An output as a USB device's sound shows to WirePlumber (a headset's with
# its form factor), or the laptop's.
sink() { # name [bus] [priority] [form-factor]
  pw pw-cli create-node adapter "{ factory.name = support.null-audio-sink node.name = $1 media.class = Audio/Sink object.linger = true audio.position = [ FL FR ] priority.session = ${3:-1000} ${2:+device.bus = $2} ${4:+device.form-factor = $4} }" >/dev/null
}
unplug() { # name
  local id
  id=$(pw pw-cli ls Node | awk -v n="$1" '/^\tid /{ id = $2; sub(",", "", id) } $0 ~ "node.name = \"" n "\"" { print id }')
  pw pw-cli destroy "$id" >/dev/null
}
choose() { # name: as the volume menu does
  local id
  id=$(pw pw-cli ls Node | awk -v n="$1" '/^\tid /{ id = $2; sub(",", "", id) } $0 ~ "node.name = \"" n "\"" { print id }')
  pw wpctl set-default "$id"
}
# The output sound plays on, as the default metadata says. pw-metadata can
# end before the values come, on a busy computer (CI, twenty tests at once):
# a read that finds none is tried again, five times, before it says none.
default_sink() {
  local said='' now='' _
  for _ in 1 2 3 4 5; do
    said=$(pw pw-metadata -n default 0 default.audio.sink 2>&1)
    now=$(sed -n "s/.*value:'{\"name\":\"\([^\"]*\)\"}'.*/\1/p" <<<"$said")
    [ -n "$now" ] && break
  done
  [ -n "$now" ] || printf 'pw-metadata found no default output:\n%s\n' "$said" >&2
  echo "$now"
}
# The output sound plays on, waited for a while to become the one wanted.
default_is() { # name
  local now='' _
  for _ in {1..50}; do
    now=$(default_sink 2>/dev/null)
    [ "$now" = "$1" ] && return 0
    sleep 0.1
  done
  echo "the default output is '$now', not '$1'" >&2
  default_said
  return 1
}
# What PipeWire and WirePlumber said, for a failure: whether they still run,
# and the end of their logs.
default_said() {
  local pid
  for pid in "${pids[@]}"; do
    if kill -0 "$pid" 2>/dev/null; then echo "process $pid runs" >&2; else echo "process $pid has ended" >&2; fi
  done
  tail -n 40 "$SCRATCH/pipewire.log" "$SCRATCH/wireplumber.log" >&2 2>/dev/null
}
# The output sound plays on is <name> now, and still is after two seconds,
# looked at every 0.1 s: a change the hook would make comes well within
# them, as WirePlumber looks for the default at once. A look that finds no
# default output is no move to another (CI saw one, with Nova's hook turned
# off too), but more than five in a row are a default gone: a stretch with
# no output fails. The last look must find <name>.
default_stays() { # name
  local now='' empty=0 _
  for _ in {1..20}; do
    now=$(default_sink 2>/dev/null)
    if [ -z "$now" ]; then
      empty=$((empty + 1))
      ((empty <= 5)) || { echo "no default output in $empty looks in a row, not staying '$1'" >&2; default_said; return 1; }
    else
      empty=0
      [ "$now" = "$1" ] || { echo "the default output became '$now', not staying '$1'" >&2; return 1; }
    fi
    sleep 0.1
  done
  default_is "$1"
}

# The check itself, against looks made up: the first <n> find no default
# output, the rest find the speakers.
@test "the check that the sound stays put lets a few looks find no output, not six in a row" {
  default_said() { :; }
  default_sink() {
    local n
    n=$(($(cat "$SCRATCH/looks" 2>/dev/null || echo 0) + 1))
    echo "$n" >"$SCRATCH/looks"
    if ((n > EMPTY)); then echo speakers; fi
  }
  EMPTY=3 run default_stays speakers
  [ "$status" -eq 0 ]
  rm "$SCRATCH/looks"
  EMPTY=8 run default_stays speakers
  [ "$status" -eq 1 ]
  [[ $output == *"no default output in 6 looks in a row"* ]]
}

@test "WirePlumber loads it; a USB headset plugged in is the default, unplugged the one before, and the user's choice stays; a dock's sound is no new output" {
  wireplumber_up
  sink nova_speaker_tuning "" 1009
  default_is nova_speaker_tuning
  choose nova_speaker_tuning
  # A dock's own sound, its jack perhaps empty, of a higher priority even.
  sink dock usb 1109
  default_stays nova_speaker_tuning
  sink headset usb 900 headset
  default_is headset
  unplug headset
  default_is nova_speaker_tuning
  sink headset usb 900 headset
  default_is headset
  choose nova_speaker_tuning
  default_is nova_speaker_tuning
  unplug headset
  sink headset usb 900 headset
  default_stays nova_speaker_tuning
  sink headphones usb 800 headphone
  default_is headphones
  # What was offered is kept across restarts, a moment later.
  local state=$SCRATCH/home/.local/state/wireplumber/nova-new-output _
  for _ in {1..50}; do grep -qx 'headphones=headset' "$state" 2>/dev/null && break; sleep 0.1; done
  grep -qx 'headset=headset' "$state"
  fails grep -q '^dock=' "$state"
  ! grep -i 'new-output' "$SCRATCH/wireplumber.log" | grep -i 'error\|fail\|warn'
}

@test "its first run, after the update: an output there already is recorded, and the sound stays" {
  pipewire_up
  sink nova_speaker_tuning "" 1009
  sink headset usb 900 headset
  FIRST_RUN=yes wireplumber_start
  default_is nova_speaker_tuning
  local state=$SCRATCH/home/.local/state/wireplumber/nova-new-output _
  for _ in {1..50}; do grep -qx 'headset=headset' "$state" 2>/dev/null && break; sleep 0.1; done
  grep -qx 'headset=headset' "$state"
  grep -qx 'first-run=done' "$state"
  default_stays nova_speaker_tuning
}

@test "turned off in the user's profile, it does nothing" {
  printf '%s\n' 'wireplumber.profiles = { main = { hooks.nova.new-output = disabled } }' >"$SCRATCH/off.conf"
  mkdir -p "$SCRATCH/home/.config/wireplumber/wireplumber.conf.d"
  cp "$SCRATCH/off.conf" "$SCRATCH/home/.config/wireplumber/wireplumber.conf.d/90-off.conf"
  wireplumber_up
  sink nova_speaker_tuning "" 1009
  choose nova_speaker_tuning
  default_is nova_speaker_tuning
  sink headset usb 900 headset
  default_stays nova_speaker_tuning
}

# Bluetooth headphones the user chose, then turned off: WirePlumber falls
# back to the speakers, which only stand in for them. A new output plugged in
# meanwhile is offered and takes nothing, and the headphones turned on again
# get the sound back, as they do with the hook turned off (recheck 168).
@test "the user's headphones away: a new output takes no sound from the speakers standing in, and the headphones get it back" {
  wireplumber_up
  sink nova_speaker_tuning "" 1009
  default_is nova_speaker_tuning
  choose nova_speaker_tuning
  sink bt bluetooth 1010
  choose bt
  default_is bt
  unplug bt
  default_is nova_speaker_tuning
  sink headset usb 900 headset
  default_stays nova_speaker_tuning
  local state=$SCRATCH/home/.local/state/wireplumber/nova-new-output _
  for _ in {1..50}; do grep -qx 'headset=headset' "$state" 2>/dev/null && break; sleep 0.1; done
  grep -qx 'headset=headset' "$state"
  sink bt bluetooth 1010
  default_is bt
}

@test "WirePlumber alone, the hook turned off: the headphones the user chose get the sound back as they come" {
  mkdir -p "$SCRATCH/home/.config/wireplumber/wireplumber.conf.d"
  printf '%s\n' 'wireplumber.profiles = { main = { hooks.nova.new-output = disabled } }' \
    >"$SCRATCH/home/.config/wireplumber/wireplumber.conf.d/90-off.conf"
  wireplumber_up
  sink nova_speaker_tuning "" 1009
  default_is nova_speaker_tuning
  choose nova_speaker_tuning
  sink bt bluetooth 1010
  choose bt
  default_is bt
  unplug bt
  default_is nova_speaker_tuning
  sink headset usb 900 headset
  default_stays nova_speaker_tuning
  sink bt bluetooth 1010
  default_is bt
}

# An output the hook chose is no choice of the user's: gone, the speakers are
# the user's again, and the next new output takes the sound from them.
@test "an output the hook chose, gone: the next new output takes the sound from the speakers" {
  wireplumber_up
  sink nova_speaker_tuning "" 1009
  default_is nova_speaker_tuning
  choose nova_speaker_tuning
  sink headset usb 900 headset
  default_is headset
  unplug headset
  default_is nova_speaker_tuning
  sink headphones usb 800 headphone
  default_is headphones
}

look() { SCENARIO="$1" run lua "$SCRATCH/harness.lua"; }

# The speakers (behind Nova's tuning), and the NVIDIA card's HDMI output with
# a Lenovo monitor on it: SPA's route info, a count and key-value pairs.
SPEAKERS='{ ["node.name"] = "nova_speaker_tuning", ["priority.session"] = "0" }'
nvidia() { # monitor available
  printf '%s' "nodes = { $SPEAKERS, { [\"node.name\"] = \"alsa_output.pci-0000_01_00.1.hdmi-stereo\", [\"device.id\"] = \"66\", [\"card.profile.device\"] = \"4\", [\"device.bus\"] = \"pci\", [\"priority.session\"] = \"696\" } },
    devices = { [66] = { { device = 4, name = \"hdmi-output-0\", direction = \"Output\", available = \"$2\",
      info = { 4, \"port.type\", \"hdmi\", \"device.product.name\", \"$1\" } } } }"
}

@test "a monitor's sound, plugged in: the default, as if chosen" {
  look "{ $(nvidia L27h-4A yes) }"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'wrote default.configured.audio.sink {"name":"alsa_output.pci-0000_01_00.1.hdmi-stereo"}' ]
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  grep -q '^alsa_output.pci-0000_01_00.1.hdmi-stereo_L27h-4A=display$' "$STATE"
}

# The NVIDIA card's monitor plugged in, with the output WirePlumber's own
# hooks chose before this one (Nova's tuning, a card's port, a Bluetooth or a
# USB output): its node, and the route of the device it plays through.
with_current() { # name node-props [device-id route]
  local devices=''
  [ -z "${3:-}" ] || devices=", [$3] = { $4 }"
  nvidia L27h-4A yes | sed "1s|^nodes = { |selected = \"$1\", nodes = { $2, |; s|} } } }\$|} } }$devices }|"
}

@test "the sound moves from the laptop's speakers: Nova's tuning in front of them, or a card's speaker port" {
  look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  not_first_run
  look "{ $(with_current alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink \
    '{ ["node.name"] = "alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink", ["device.api"] = "alsa", ["device.bus"] = "pci", ["device.id"] = "84", ["card.profile.device"] = "6" }' \
    84 '{ device = 6, name = "[Out] Speaker", available = "unknown", info = { 2, "port.type", "speaker" } }') }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  not_first_run
  # A laptop's analog output with the speakers as its port now.
  look "{ $(with_current alsa_output.pci-0000_00_1f.3.analog-stereo \
    '{ ["node.name"] = "alsa_output.pci-0000_00_1f.3.analog-stereo", ["device.api"] = "alsa", ["device.bus"] = "pci", ["device.id"] = "50", ["card.profile.device"] = "0" }' \
    50 '{ device = 0, name = "analog-output-speaker", available = "unknown", info = { ["port.type"] = "speaker" } }') }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
}

@test "never from headphones, Bluetooth, a USB headset or a display in use; the monitor is offered all the same" {
  # The same analog output with headphones in its jack.
  look "{ $(with_current alsa_output.pci-0000_00_1f.3.analog-stereo \
    '{ ["node.name"] = "alsa_output.pci-0000_00_1f.3.analog-stereo", ["device.api"] = "alsa", ["device.bus"] = "pci", ["device.id"] = "50", ["card.profile.device"] = "0", ["device.form-factor"] = "internal" }' \
    50 '{ device = 0, name = "analog-output-headphones", available = "yes", info = { ["port.type"] = "headphones" } }') }"
  [ "$status" -eq 0 ]
  [ "$output" = 'selected alsa_output.pci-0000_00_1f.3.analog-stereo' ]
  grep -q '^alsa_output.pci-0000_01_00.1.hdmi-stereo_L27h-4A=display$' "$STATE"
  not_first_run
  look "{ $(with_current bluez_output.00_1B_66_05_72_C4.1 '{ ["node.name"] = "bluez_output.00_1B_66_05_72_C4.1", ["device.api"] = "bluez5", ["device.bus"] = "bluetooth", ["device.form-factor"] = "headphone" }') }"
  [ "$output" = 'selected bluez_output.00_1B_66_05_72_C4.1' ]
  not_first_run
  look "{ $(with_current alsa_output.usb-Jabra_Evolve_20-00.analog-stereo '{ ["node.name"] = "alsa_output.usb-Jabra_Evolve_20-00.analog-stereo", ["device.api"] = "alsa", ["device.bus"] = "usb", ["device.form-factor"] = "headset" }') }"
  [ "$output" = 'selected alsa_output.usb-Jabra_Evolve_20-00.analog-stereo' ]
  not_first_run
  # Another monitor's sound, on Intel's card, that the user listens on.
  look "{ $(with_current alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__HDMI1__sink \
    '{ ["node.name"] = "alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__HDMI1__sink", ["device.api"] = "alsa", ["device.bus"] = "pci", ["device.id"] = "84", ["card.profile.device"] = "2" }' \
    84 '{ device = 2, name = "[Out] HDMI1", available = "yes", info = { 4, "port.type", "hdmi", "device.product.name", "DELL U2723QE" } }') }"
  [ "$output" = 'selected alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__HDMI1__sink' ]
}

# The output the user chose last (default.configured.audio.sink) is away, as
# Bluetooth headphones turned off are: the speakers only stand in for it.
@test "the user's own output away: the speakers stand in, the sound waits, and the monitor is offered all the same" {
  look "{ selected = \"nova_speaker_tuning\", configured = \"bluez_output.00_1B_66_05_72_C4.1\", $(nvidia L27h-4A yes) }"
  [ "$status" -eq 0 ]
  [ "$output" = 'selected nova_speaker_tuning' ]
  grep -q '^alsa_output.pci-0000_01_00.1.hdmi-stereo_L27h-4A=display$' "$STATE"
  # The speakers the user's choice: the sound moves.
  not_first_run
  look "{ selected = \"nova_speaker_tuning\", configured = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
}

@test "an output it chose, gone: the speakers are the user's again, at its next start too" {
  look "{ selected = \"nova_speaker_tuning\", configured = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  grep -qx 'chosen=alsa_output.pci-0000_01_00.1.hdmi-stereo' "$STATE"
  look "{ selected = \"nova_speaker_tuning\", configured = \"alsa_output.pci-0000_01_00.1.hdmi-stereo\",
    nodes = { $SPEAKERS, { [\"node.name\"] = \"alsa_output.usb-Logitech_USB_Headset-00.analog-stereo\", [\"device.bus\"] = \"usb\", [\"device.form-factor\"] = \"headset\" } } }"
  [ "${lines[1]}" = 'selected alsa_output.usb-Logitech_USB_Headset-00.analog-stereo' ]
  grep -qx 'chosen=alsa_output.usb-Logitech_USB_Headset-00.analog-stereo' "$STATE"
}

@test "once: an output the user then left stays left, plugged in again or not" {
  look "{ $(nvidia L27h-4A yes) }"
  look "{ $(nvidia L27h-4A yes) }"
  [ "$status" -eq 0 ]
  [ "$output" = 'selected nil' ]
}

@test "another monitor on the same port is a new output" {
  look "{ $(nvidia L27h-4A yes) }"
  look "{ $(nvidia 'DELL U2723QE' yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  grep -q '^alsa_output.pci-0000_01_00.1.hdmi-stereo_DELL_U2723QE=display$' "$STATE"
}

@test "a display port whose jack cannot tell, or says no monitor, is no new output" {
  look "{ $(nvidia L27h-4A unknown) }"
  [ "$output" = 'selected nil' ]
  look "{ $(nvidia L27h-4A no) }"
  [ "$output" = 'selected nil' ]
  [ -z "$(offered)" ]
}

@test "its first run records the outputs there, and chooses none; a look after its first seconds chooses" {
  : >"$STATE"
  look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "$output" = 'selected nova_speaker_tuning' ]
  grep -qx 'first-run=done' "$STATE"
  grep -qx 'alsa_output.pci-0000_01_00.1.hdmi-stereo_L27h-4A=display' "$STATE"
  look "{ selected = \"nova_speaker_tuning\", $(nvidia 'DELL U2723QE' yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  : >"$STATE"
  LATER_USEC=6000000 look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
}

# The monitor's name (ELD) comes a moment after its jack says it is there, at
# a plug and at a wake: the jack alone is no new output.
@test "a monitor not named yet is no new output; named, it is" {
  look "{ selected = \"nova_speaker_tuning\", $(nvidia '' yes) }"
  [ "$output" = 'selected nova_speaker_tuning' ]
  [ -z "$(offered)" ]
  look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
}

@test "named at the plug, then a moment nameless at a wake, with the speakers chosen since: nothing" {
  look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  look "{ selected = \"nova_speaker_tuning\", $(nvidia '' yes) }"
  [ "$output" = 'selected nova_speaker_tuning' ]
  [ "$(offered | wc -l)" -eq 1 ]
}

# Intel's SOF card through UCM, its display outputs always there, a port per
# output; AMD's Radeon one through ALSA's own profiles, its info a table by key.
@test "Intel's and AMD's display outputs, by the port's type or its name" {
  look '{ nodes = { { ["node.name"] = "alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__HDMI1__sink", ["device.id"] = "84", ["card.profile.device"] = "2" } },
    devices = { [84] = { { device = 2, name = "[Out] HDMI1", description = "HDMI / DisplayPort 1 Output", available = "yes", info = { 4, "device.icon_name", "video-display", "device.product.name", "DELL U2723QE" } } } } }'
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__HDMI1__sink' ]
  look '{ nodes = { { ["node.name"] = "alsa_output.pci-0000_c4_00.1.hdmi-stereo-extra2", ["device.id"] = "51", ["card.profile.device"] = "7" } },
    devices = { [51] = { { device = 3, name = "hdmi-output-0", available = "no", info = { ["port.type"] = "hdmi" } },
                         { device = 7, name = "hdmi-output-2", available = "yes", info = { ["port.type"] = "hdmi", ["device.product.name"] = "LG HDR 4K" } } } } }'
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_c4_00.1.hdmi-stereo-extra2' ]
}

# A dock's own sound: an ALSA output on USB, of no form factor; and its
# display's.
DOCK='{ ["node.name"] = "alsa_output.usb-Lenovo_ThinkPad_Dock_USB_Audio-00.analog-stereo", ["device.api"] = "alsa", ["device.bus"] = "usb", ["priority.session"] = "1109" }'
with_dock() { # [monitor-available]
  nvidia L27h-4A "${1:-yes}" | sed "1s|^nodes = { |selected = \"nova_speaker_tuning\", nodes = { $DOCK, |"
}

@test "a USB headset is a new output; a dock's own sound, a USB DAC or speaker is not" {
  look "{ selected = \"nova_speaker_tuning\", nodes = { $SPEAKERS, $DOCK } }"
  [ "$output" = 'selected nova_speaker_tuning' ]
  [ -z "$(offered)" ]
  look "{ selected = \"nova_speaker_tuning\", nodes = { $SPEAKERS, { [\"node.name\"] = \"alsa_output.usb-Topping_D10s-00.analog-stereo\", [\"device.bus\"] = \"usb\", [\"device.form-factor\"] = \"speaker\" } } }"
  [ "$output" = 'selected nova_speaker_tuning' ]
  look "{ selected = \"nova_speaker_tuning\", nodes = { $SPEAKERS, { [\"node.name\"] = \"alsa_output.usb-Logitech_USB_Headset-00.analog-stereo\", [\"device.bus\"] = \"usb\", [\"device.form-factor\"] = \"headset\" } } }"
  [ "${lines[1]}" = 'selected alsa_output.usb-Logitech_USB_Headset-00.analog-stereo' ]
  grep -qx 'alsa_output.usb-Logitech_USB_Headset-00.analog-stereo=headset' "$STATE"
}

@test "a dock's display and its own sound, in one look or two: the sound ends on the display" {
  look "{ $(with_dock) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  not_first_run
  # The display first; its sound is then what WirePlumber chose, the dock's
  # a moment later.
  look "{ selected = \"nova_speaker_tuning\", $(nvidia L27h-4A yes) }"
  [ "${lines[1]}" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  look "{ $(with_dock | sed '1s|selected = "nova_speaker_tuning"|selected = "alsa_output.pci-0000_01_00.1.hdmi-stereo"|') }"
  [ "$output" = 'selected alsa_output.pci-0000_01_00.1.hdmi-stereo' ]
  ! grep -q 'usb-Lenovo' "$STATE"
}

@test "the laptop's speakers, Bluetooth and a filter's sink are no new output; nor is a microphone" {
  look "{ nodes = { $SPEAKERS,
    { [\"node.name\"] = \"alsa_output.pci-0000_00_1f.3-platform-skl_hda_dsp_generic.HiFi__Speaker__sink\", [\"device.id\"] = \"84\", [\"card.profile.device\"] = \"6\", [\"device.bus\"] = \"pci\" },
    { [\"node.name\"] = \"bluez_output.00_1B_66_05_72_C4.1\", [\"device.bus\"] = \"bluetooth\" } },
    devices = { [84] = { { device = 6, name = \"[Out] Speaker\", available = \"unknown\", info = { 2, \"port.type\", \"speaker\" } } } } }"
  [ "$output" = 'selected nil' ]
  [ -z "$(offered)" ]
  look "{ kind = \"audio.source\", $(nvidia L27h-4A yes) }"
  [ "$output" = 'selected nil' ]
}
