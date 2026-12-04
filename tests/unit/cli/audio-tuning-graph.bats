#!/usr/bin/env bats

# Every speaker tuning's graph, loaded by PipeWire as
# nova-speaker-tuning.service loads it, in a PipeWire of the test's own: its
# own runtime directory and HOME, no bus, no devices, a dummy driver, links
# made by hand. A graph PipeWire cannot load has no sink, and a control it
# cannot set is caught too. Tones played through the P1's come out at the
# levels measured when it was built from PipeWire's own nodes
# (data/audio/tunings/thinkpad-p1-gen4i/filter-chain.conf), and its limiter
# holds them to -1 dBFS without the clamps after it. A recording that is
# wrong says how: a tuning that silences or rings, or a computer too busy.

load ../test_helper

setup() {
  setup_scratch
  command -v pipewire pw-cat pw-cli pw-dump pw-link jq lua >/dev/null || { echo "needs pipewire, pipewire-audio, jq and lua" >&2; return 1; }
  pids=()
  run_env=(env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PIPEWIRE_RUNTIME_DIR="$XDG_RUNTIME_DIR"
    XDG_CONFIG_HOME="$SCRATCH/home/.config" DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent/nova-test-bus
    PATH=/usr/bin LV2_PATH=/nonexistent LADSPA_PATH=/nonexistent)
  mkdir -p "$SCRATCH/home" "$SCRATCH/daemon"
  cat >"$SCRATCH/daemon/daemon.conf" <<'CONF'
context.properties = {
    default.clock.rate = 48000
    default.clock.allowed-rates = [ 48000 ]
    default.clock.quantum = 1024
    default.clock.min-quantum = 1024
    default.clock.max-quantum = 1024
    core.daemon = true
    core.name = pipewire-0
    support.dbus = false
    log.level = 1
}
context.spa-libs = {
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-access }
    { name = libpipewire-module-metadata }
    { name = libpipewire-module-spa-node-factory }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-link-factory }
]
context.objects = [
    { factory = spa-node-factory
        args = { factory.name = support.node.driver node.name = Dummy-Driver node.group = pipewire.dummy priority.driver = 20000 } }
]
CONF
}

teardown() {
  local pid
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  teardown_scratch
}

pw() { timeout 10 "${run_env[@]}" "$@"; }

# Whether a node is there by name, its id printed.
node_id() { # name
  pw pw-cli ls Node | awk -v n="$1" '/^\tid /{ id = $2; sub(",", "", id) } $0 ~ "node.name = \"" n "\"" { print id; found = 1 } END { exit !found }'
}

# Waits for a node, then gives it stereo ports of 32-bit float, as
# WirePlumber does for a filter and a stream.
ports() { # name Input|Output
  local id='' _
  for _ in {1..100}; do id=$(node_id "$1") && break; loaded || return; sleep 0.1; done
  [ -n "$id" ] || { echo "no node $1" >&2; return 1; }
  pw pw-cli set-param "$id" PortConfig "{ direction: $2, mode: dsp, monitor: false, format: { mediaType: audio, mediaSubtype: raw, format: F32P, rate: 48000, channels: 2, position: [ FL FR ] } }" >/dev/null
}

# Whether the tuning's host still runs: it ends at once on a graph it cannot
# load.
loaded() { running "$host" || { echo "PipeWire could not load the graph" >&2; return 1; }; }

# The daemon, and the tuning's graph in a host of its own as the service runs
# it: the host config Nova ships, the graph with its speakers named.
start_tuning() { # tuning-dir
  local cfg=$SCRATCH/host _
  rm -rf "$cfg" "$XDG_RUNTIME_DIR"/pipewire-0*
  mkdir -p "$cfg/host.conf.d"
  cp "$REPO_ROOT/data/audio/filter-chain-host.conf" "$cfg/host.conf"
  sed 's|@SPEAKER_SINK@|test_speakers|g' "$1/filter-chain.conf" >"$cfg/host.conf.d/graph.conf"
  "${run_env[@]}" PIPEWIRE_CONFIG_DIR="$SCRATCH/daemon" pipewire -c daemon.conf >"$SCRATCH/daemon.log" 2>&1 3>&- &
  pids+=("$!")
  for _ in {1..50}; do [[ -S $XDG_RUNTIME_DIR/pipewire-0 ]] && break; sleep 0.1; done
  "${run_env[@]}" PIPEWIRE_CONFIG_DIR="$cfg" pipewire -c host.conf >"$SCRATCH/host.log" 2>&1 3>&- &
  host=$!
  pids+=("$host")
  ports nova_speaker_tuning Input
  ports nova_speaker_tuning_output Output
  port_up in nova_speaker_tuning:playback_FR
  port_up out nova_speaker_tuning_output:output_FR
}

# Whether a port is there.
port_up() { # in|out node:port
  local _
  for _ in {1..100}; do pw pw-link "-${1:0:1}" | grep -qx -- "$2" && return; loaded || return; sleep 0.1; done
  echo "no port $2" >&2
  return 1
}

# Plays $SCRATCH/in.wav through the tuning into $SCRATCH/out.wav.
play_through() {
  local rec play _
  "${run_env[@]}" pw-record --target 0 -P '{ node.name = test_rec }' --rate 48000 --channels 2 --format f32 \
    "$SCRATCH/out.wav" >"$SCRATCH/rec.log" 2>&1 3>&- &
  rec=$!
  pids+=("$rec")
  ports test_rec Input
  port_up in test_rec:input_FR
  pw pw-link nova_speaker_tuning_output:output_FL test_rec:input_FL
  pw pw-link nova_speaker_tuning_output:output_FR test_rec:input_FR
  "${run_env[@]}" pw-cat --playback --target 0 -P '{ node.name = test_play }' "$SCRATCH/in.wav" >"$SCRATCH/play.log" 2>&1 3>&- &
  play=$!
  pids+=("$play")
  ports test_play Output
  port_up out test_play:output_FR
  pw pw-link test_play:output_FL nova_speaker_tuning:playback_FL
  pw pw-link test_play:output_FR nova_speaker_tuning:playback_FR
  for _ in {1..150}; do running "$play" || break; sleep 0.1; done
  fails running "$play"
  sleep 0.5
  kill -INT "$rec"
  for _ in {1..50}; do running "$rec" || break; sleep 0.1; done
  fails running "$rec"
}

# Every control the graph sets, node:control and its value, a line each.
controls_written() { # filter-chain.conf
  grep -oE 'name += +[a-z0-9_]+ .*control = \{[^}]*\}' "$1" |
    awk '{ name = $3; s = $0; sub(/.*control = \{/, "", s)
      while (match(s, /"[^"]+" = [-0-9.e]+/)) {
        p = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        k = p; sub(/^"/, "", k); sub(/" = .*/, "", k); v = p; sub(/.*" = /, "", v)
        printf "%s:%s\t%s\n", name, k, v } }'
}

# Every control of the graph PipeWire loaded, and its value, a line each.
controls_set() {
  pw pw-dump | jq -r '.[] | select(.info.props["node.name"] == "nova_speaker_tuning") | .info.params.Props[] |
    .params // [] | [range(0; length; 2) as $i | "\(.[$i])\t\(.[$i + 1])"] | .[]'
}

# A control PipeWire does not know, or a value outside its range, does not
# stop the graph loading: PipeWire leaves the one out and clamps the other.
@test "every tuning: PipeWire loads its graph, sets every control as written, and its sink and output come up" {
  local dir pid
  for dir in "$REPO_ROOT"/data/audio/tunings/*/; do
    start_tuning "$dir" || { echo "$dir: no sink or no output"; cat "$SCRATCH/host.log"; return 1; }
    [ "$(controls_written "$dir/filter-chain.conf" | wc -l)" -gt 0 ]
    awk -F'\t' -v conf="$dir" 'NR == FNR { set[$1] = $2; next }
      !($1 in set) { print conf ": " $1 " is no control of its node"; bad = 1; next }
      { d = set[$1] - $2; m = $2 < 0 ? -$2 : $2
        if (d > 1e-6 + 1e-5 * m || -d > 1e-6 + 1e-5 * m) { print conf ": " $1 " is " set[$1] ", not " $2; bad = 1 } }
      END { exit bad }' <(controls_set) <(controls_written "$dir/filter-chain.conf")
    for pid in "${pids[@]}"; do kill "$pid"; wait "$pid" 2>/dev/null || true; done
    pids=()
  done
}

# Four tones of 0.6 s, 0.2 s apart, in $SCRATCH/in.wav: 1 kHz at -12 dBFS
# (the equaliser alone), 80 Hz at -30 dBFS (the bass enhancer), 100 Hz at
# 0 dBFS (limited), and 8 kHz at 0 dBFS from its first sample, which the
# limiter has to be ready for.
tones() {
  lua - "$SCRATCH/in.wav" <<'LUA'
    local R, out = 48000, {}
    local function tone(f, db, sudden)
      local a, n, fade = 10 ^ (db / 20), math.floor(0.6 * R), math.floor(0.01 * R)
      for i = 0, n - 1 do
        local g = sudden and 1 or math.min(1, i / fade, (n - 1 - i) / fade)
        local v = a * g * math.sin(2 * math.pi * f * i / R)
        out[#out + 1] = string.pack("<ff", v, v)
      end
      for i = 1, math.floor(0.2 * R) do out[#out + 1] = string.pack("<ff", 0, 0) end
    end
    tone(1000, -12); tone(80, -30); tone(100, 0); tone(8000, 0, true)
    local data = table.concat(out)
    local f = io.open(arg[1], "wb")
    f:write("RIFF", string.pack("<I4", 36 + #data), "WAVE", "fmt ",
      string.pack("<I4I2I2I4I4I2I2", 16, 3, 2, R, R * 8, 8, 32), "data", string.pack("<I4", #data), data)
    f:close()
LUA
}

# What came out in $SCRATCH/out.wav: the first three tones' levels, in dBFS
# RMS, a line each, then the loudest sample of all.
#
# The graph runs in real time, on a dummy driver: on a busy computer a
# program can miss a cycle, and a quantum of silence goes in, or one is lost
# or played twice. So each tone is found by itself, where sound begins after
# 0.1 s or more of silence (the gaps are 0.2 s, less a 100 Hz tone's ringing;
# a cycle is 21 ms; the loud 100 Hz rings into the last tone, which is
# measured only for its peak), and its level is the median of its six 50 ms
# blocks' (each a whole number of the tone's periods) from 0.2 s to 0.5 s
# in: a cycle or two missed moves one or two blocks, not the median.
#
# A recording in which the three are not so found says why, from where each
# should be (0.8 s after the one before, give or take 0.3 s of slips): no
# sound at all, a tone that is not there (the tuning lets none of it
# through; the first is known by its pitch), a tone that does not fall silent before the next (the tuning
# rings on through the gap), or else a tone moved or cut short, which only a
# computer too busy to keep up does.
levels() {
  lua - "$SCRATCH/out.wav" <<'LUA'
    local f = io.open(arg[1], "rb"); local data = f:read("a"); f:close()
    local R, left, peak = 48000, {}, 0
    -- the data chunk, after the header pw-record wrote
    local pos = 13
    while data:sub(pos, pos + 3) ~= "data" do pos = pos + 8 + string.unpack("<I4", data, pos + 4) end
    for i = pos + 8, #data - 7, 8 do
      local l, r = string.unpack("<ff", data, i)
      left[#left + 1] = l
      peak = math.max(peak, math.abs(l), math.abs(r))
    end
    -- where each sound begins: the first sample, and each after 0.1 s of silence
    local onsets, last = {}, nil
    for i, v in ipairs(left) do
      if math.abs(v) > 0.003 then
        if not last or i - last > 0.1 * R then onsets[#onsets + 1] = i end
        last = i
      end
    end
    local function say(why)
      local at = {}
      for _, i in ipairs(onsets) do at[#at + 1] = string.format("%.3f s", i / R) end
      io.stderr:write("the recording " .. why .. (#at > 0 and " (sounds begin at " .. table.concat(at, ", ") .. ")" or "") .. "\n")
      os.exit(1)
    end
    local function busy(why) say(why .. ", which only a computer too busy for PipeWire to keep up does") end
    -- the loudest sample in [a, b), and the quietest 10 ms of it
    local function loudest(a, b)
      local m = 0
      for i = math.max(a, 1), math.min(b, #left + 1) - 1 do m = math.max(m, math.abs(left[i])) end
      return m
    end
    local function quietest(a, b)
      local q, w = math.huge, math.floor(0.01 * R)
      for i = a, b - w, w do q = math.min(q, loudest(i, i + w)) end
      return q
    end
    if #onsets == 0 then say("is silent: the tuning lets no sound through") end
    -- The first is the 1 kHz tone, some 2000 crossings of zero a second; the
    -- next, the 80 Hz, has under 200.
    local z = 0
    for i = onsets[1] + math.floor(0.2 * R), math.min(onsets[1] + math.floor(0.5 * R), #left) do
      if (left[i] >= 0) ~= (left[i - 1] >= 0) then z = z + 1 end
    end
    if z < 0.3 * 1000 then say("has no tone 1, the 1 kHz one: the tuning lets none of it through") end
    for k = 2, 3 do
      local at = onsets[1] + math.floor((k - 1) * 0.8 * R)
      if not onsets[k] or math.abs(onsets[k] - at) > 0.3 * R then
        if loudest(at + math.floor(0.2 * R), at + math.floor(0.5 * R)) <= 0.003 then
          say("has no tone " .. k .. ": the tuning lets none of it through")
        elseif quietest(at - math.floor(0.2 * R), at) > 0.003 then
          say("has tone " .. (k - 1) .. " sounding on into tone " .. k .. ": the tuning rings through the 0.2 s of silence between them")
        end
        busy("has tone " .. k .. " where it should not be")
      end
    end
    local n = math.floor(0.05 * R)
    for k = 1, 3 do
      local a = onsets[k] + math.floor(0.2 * R)
      if (onsets[k + 1] or #left + 1) < a + 6 * n then busy("has tone " .. k .. " cut short") end
      local blocks = {}
      for _ = 1, 6 do
        local s = 0
        for i = a, a + n - 1 do s = s + left[i] ^ 2 end
        blocks[#blocks + 1] = s / n
        a = a + n
      end
      table.sort(blocks)
      print(string.format("%.2f", 10 * math.log((blocks[3] + blocks[4]) / 2, 10)))
    end
    print(string.format("%.9f", peak))
LUA
}

@test "the P1's tuning: its levels as measured" {
  tones
  start_tuning "$REPO_ROOT/data/audio/tunings/thinkpad-p1-gen4i"
  play_through
  run levels
  echo "$output"
  [ "$status" -eq 0 ]
  # As measured, to 0.15 dB: -22.46, -20.51 and -3.88 (Calf's and LSP's
  # plugins gave -22.46, -20.52 and -3.79).
  awk 'NR == 1 { exit !($1 > -22.61 && $1 < -22.31) }' <<<"$output"
  awk 'NR == 2 { exit !($1 > -20.66 && $1 < -20.36) }' <<<"$output"
  awk 'NR == 3 { exit !($1 > -4.03 && $1 < -3.73) }' <<<"$output"
}

# The graph's last nodes clamp every sample to -1 dBFS, so its own output
# says nothing of its limiter: with those two taken out, the limiter alone
# holds every sample to -1 dBFS, and reaches it. The sound has to be delayed
# to meet its gain at the loudest sample: two samples off either way, the
# sudden 8 kHz gets through. One sample off is not caught: what gets through
# then is within the test's margin.
@test "the P1's tuning: its limiter alone, without the clamps after it, holds every sample to -1 dBFS" {
  local dir=$SCRATCH/unclamped
  mkdir -p "$dir"
  sed -E 's/name = (out_[lr]) +label = clamp .*/name = \1 label = copy }/' \
    "$REPO_ROOT/data/audio/tunings/thinkpad-p1-gen4i/filter-chain.conf" >"$dir/filter-chain.conf"
  [ "$(grep -cE 'name = out_[lr] label = copy }' "$dir/filter-chain.conf")" -eq 2 ]
  fails grep -q 'label = clamp .*0\.891' "$dir/filter-chain.conf"
  tones
  start_tuning "$dir"
  play_through
  run levels
  echo "$output"
  [ "$status" -eq 0 ]
  awk 'NR == 4 { exit !($1 <= 0.891 * (1 + 1e-6) && $1 > 0.89) }' <<<"$output"
}

# The tones, as a tuning that is wrong would give them back, or a computer
# too busy: none of it, the first or the second tone gone, a hum that fills every gap (a
# tuning that rings on), or 0.15 s of silence put into the first tone.
doctored() { # silent|no-first|no-second|hum|slipped
  lua - "$SCRATCH/in.wav" "$SCRATCH/out.wav" "$1" <<'LUA'
    local f = io.open(arg[1], "rb"); local data = f:read("a"); f:close()
    local R, out, mode = 48000, {}, arg[3]
    for i = 45, #data - 7, 8 do
      local n = (i - 45) // 8
      local l, r = string.unpack("<ff", data, i)
      if mode == "silent" or (mode == "no-first" and n < 0.8 * R) or (mode == "no-second" and n >= 0.8 * R and n < 1.6 * R) then
        l, r = 0, 0
      end
      if mode == "hum" then
        local hum = 0.01 * math.sin(2 * math.pi * 50 * n / R)
        l, r = l + hum, r + hum
      end
      if mode == "slipped" and n == math.floor(0.3 * R) then
        for _ = 1, math.floor(0.15 * R) do out[#out + 1] = string.pack("<ff", 0, 0) end
      end
      out[#out + 1] = string.pack("<ff", l, r)
    end
    local body = table.concat(out)
    f = io.open(arg[2], "wb")
    f:write(data:sub(1, 4), string.pack("<I4", 36 + #body), data:sub(9, 40), string.pack("<I4", #body), body)
    f:close()
LUA
}

@test "levels: the tones as they went in, and what is wrong with a recording, each in its own words" {
  tones
  cp "$SCRATCH/in.wav" "$SCRATCH/out.wav"
  run levels
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' -15.01 -33.01 -3.01 1.000000000)" ]
  doctored silent
  run levels
  [ "$status" -eq 1 ]
  [ "$output" = "the recording is silent: the tuning lets no sound through" ]
  doctored no-first
  run levels
  [ "$status" -eq 1 ]
  [[ $output == "the recording has no tone 1, the 1 kHz one: the tuning lets none of it through (sounds begin at 0.80"* ]]
  doctored no-second
  run levels
  [ "$status" -eq 1 ]
  [[ $output == "the recording has no tone 2: the tuning lets none of it through ("* ]]
  doctored hum
  run levels
  [ "$status" -eq 1 ]
  [[ $output == "the recording has tone 1 sounding on into tone 2: the tuning rings through the 0.2 s of silence between them ("* ]]
  doctored slipped
  run levels
  [ "$status" -eq 1 ]
  [[ $output == "the recording has tone 2 where it should not be, which only a computer too busy for PipeWire to keep up does ("* ]]
}
