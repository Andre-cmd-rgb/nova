#!/usr/bin/env bats

# nova monitor, behind Settings → Displays: what it lists, a change applied
# live and kept or taken back, the arrangement, kept for the displays on, and
# the Lua it writes, whose strings come from the displays themselves. Hyprland is a stub that answers
# `monitors all -j` from $LIVE and logs every call.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state" XDG_RUNTIME_DIR="$SCRATCH/run"
  export CALLS="$SCRATCH/calls" LIVE="$SCRATCH/live.json"
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$SCRATCH/bin"
  live_two
  stub hyprctl '[[ $1 == monitors ]] && cat "$LIVE"; true'
  stub setsid
  stub nova-hyprland-monitor-internal
  stub nova-hyprland-x11-scale
  stub nova-theme
  export PATH="$SCRATCH/bin:$PATH"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-monitor"
  rules=$XDG_STATE_HOME/nova/toggles/hypr/display-settings.lua
  saved=$XDG_STATE_HOME/nova/monitors.json
  arrangements=$XDG_STATE_HOME/nova/display-arrangements.json
  pending=$XDG_RUNTIME_DIR/nova/monitors-pending.json
}

# The arrangements the rules file gives data/hypr/displays.lua, one a line.
arranged() {
  lua -e 'nova = { displays = { arrangement = function(map)
      local keys = {}
      for key in pairs(map) do keys[#keys + 1] = key end
      table.sort(keys)
      local out = {}
      for _, key in ipairs(keys) do out[#out + 1] = key .. "=" .. map[key] end
      print(table.concat(out, " "))
    end } }
    hl = { monitor = function() end }' "$rules"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# A P1's panel at scale 2, and a 1440p display to its right; [description].
live_two() {
  jq -n --arg desc "${1:-Dell Inc. DELL U2724D 7XQ1234}" '[
    {id: 0, name: "eDP-1", description: "LG Display 0x06AA", make: "LG Display", model: "0x06AA",
     width: 3840, height: 2400, refreshRate: 60.0, x: 0, y: 0, scale: 2, transform: 0,
     disabled: false, focused: true, mirrorOf: "none", availableModes: ["3840x2400@60.00Hz"]},
    {id: 1, name: "DP-2", description: $desc, make: "Dell Inc.", model: "DELL U2724D",
     width: 2560, height: 1440, refreshRate: 59.951, x: 1920, y: 0, scale: 1, transform: 0,
     disabled: false, focused: false, mirrorOf: "none",
     availableModes: ["2560x1440@59.95Hz", "2560x1440@120.00Hz", "1920x1080@60.00Hz"]}
  ]' >"$LIVE"
}

@test "list: each display with its label, its match, the resolutions and rates it has, and the scales it takes" {
  run cmd_list --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.displays[] | [.name, .label, .key, .internal]]' <<<"$output")" = \
    '[["eDP-1","Built-in Display","eDP-1",true],["DP-2","Dell Inc. DELL U2724D","desc:Dell Inc. DELL U2724D 7XQ1234",false]]' ]
  [ "$(jq -c '.displays[1].modes | map(.mode)' <<<"$output")" = '["2560x1440@120.00","2560x1440@59.95","1920x1080@60.00"]' ]
  [ "$(jq -c '.displays[0] | [.logicalWidth, .logicalHeight, .mode]' <<<"$output")" = '[1920,1200,"3840x2400@60"]' ]
  # 2560 / 1.5 is no whole number of pixels, so 1.5 is 1.6 here; 2 leaves
  # 720 lines, 2.5 too few.
  [ "$(jq -c '.displays[1].scales' <<<"$output")" = '[1,1.25,1.6,2]' ]
  [ "$(jq -c .pending <<<"$output")" = null ]
  # Which shows another's picture, for the page not to take it for one over
  # the other: Hyprland gives the id of the one it shows, not its name. Here
  # the Dell shows the panel, id 0, as Nova's mirror does.
  [ "$(jq -c '[.displays[].mirrorOf]' <<<"$output")" = '["",""]' ]
  jq '.[1].mirrorOf = "0"' "$LIVE" >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
  run cmd_list --json
  [ "$(jq -c '[.displays[].mirrorOf]' <<<"$output")" = '["","0"]' ]
}

@test "plugged-in: both by default; Monitor only kept, applied at once by the panel's pass, and listed for Settings" {
  stub nova-hyprland-monitor-clamshell
  run cmd_plugged_in
  [ "$status" -eq 0 ]
  [ "$output" = both ]
  run cmd_list --json
  [ "$(jq -r .pluggedIn <<<"$output")" = both ]
  run cmd_plugged_in monitor-only
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_STATE_HOME/nova/monitor-plugged-in")" = monitor-only ]
  [ "$(grep -c '^nova-hyprland-monitor-clamshell' "$CALLS")" -eq 1 ]
  run cmd_plugged_in
  [ "$output" = monitor-only ]
  run cmd_list --json
  [ "$(jq -r .pluggedIn <<<"$output")" = monitor-only ]
  run cmd_plugged_in both
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_STATE_HOME/nova/monitor-plugged-in")" = both ]
  [ "$(grep -c '^nova-hyprland-monitor-clamshell' "$CALLS")" -eq 2 ]
}

@test "plugged-in: anything else is the usage and changes nothing; a file with anything else in it is both" {
  stub nova-hyprland-monitor-clamshell
  local usage="Usage: nova monitor plugged-in [both | monitor-only]"
  run cmd_plugged_in mirror
  [ "$status" -eq 2 ]
  [ "$output" = "$usage" ]
  run cmd_plugged_in both monitor-only
  [ "$status" -eq 2 ]
  [ "$output" = "$usage" ]
  run cmd_plugged_in ""
  [ "$status" -eq 2 ]
  [ "$output" = "$usage" ]
  [ ! -e "$XDG_STATE_HOME/nova/monitor-plugged-in" ]
  [ ! -s "$CALLS" ]
  mkdir -p "$XDG_STATE_HOME/nova"
  echo mirror >"$XDG_STATE_HOME/nova/monitor-plugged-in"
  run cmd_plugged_in
  [ "$output" = both ]
}

@test "list: two displays with one description are matched by their connectors" {
  jq '.[0].description = .[1].description | .[0].name = "DP-1"' "$LIVE" >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
  run cmd_list --json
  [ "$(jq -c '[.displays[].key]' <<<"$output")" = '["DP-1","DP-2"]' ]
}

@test "list: a display whose description starts another's, one with no serial, is matched by its connector" {
  # Hyprland's desc: matches the start of a description: the one without a
  # serial would name both.
  jq '.[0] += {name: "DP-1", description: "Dell Inc. DELL U2724D"}' "$LIVE" >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
  run cmd_list --json
  [ "$(jq -c '[.displays[].key]' <<<"$output")" = '["DP-1","desc:Dell Inc. DELL U2724D 7XQ1234"]' ]
  # Turned off from Settings, it is the one turned off.
  cmd_set DP-1 off
  grep -qF 'output = "DP-1", disabled = true' "$CALLS"
  fails grep -qF 'output = "desc:Dell Inc. DELL U2724D"' "$CALLS"
}

@test "set: applies a mode live, keeps nothing yet, and starts the clock back" {
  run cmd_set DP-2 mode 2560x1440@120.00
  [ "$status" -eq 0 ]
  grep -qF 'hyprctl eval hl.monitor({ output = "desc:Dell Inc. DELL U2724D 7XQ1234", disabled = false, mode = "2560x1440@120.00", position = "1920x0", scale = 1, transform = 0 })' "$CALLS"
  # With no arrangement waiting, the displays are settled in the same eval
  # (data/hypr/displays.lua), so a display made larger is never shown over
  # the one beside it: Hyprland applies one eval's rules together.
  [ "$(sed -n '/^hyprctl eval/,$p' "$CALLS" | sed -n 2p)" = 'if nova and nova.displays and nova.displays.changed then nova.displays.changed() end' ]
  # X11 apps are told the displays as they are after the change, and Nova's
  # wallpaper is drawn for them.
  [ "$(grep -e '^hyprctl eval' -e '^nova-hyprland-x11-scale' -e '^nova-theme' "$CALLS" | cut -d' ' -f1 | paste -sd,)" = "hyprctl,nova-hyprland-x11-scale,nova-theme" ]
  grep -qx 'nova-theme sharpen' "$CALLS"
  grep -q "^setsid -f .*nova-monitor revert --stamp $(jq -r .stamp "$pending") --after 15$" "$CALLS"
  [ "$(jq -r '.until - now | . > 0 and . <= 15' "$pending")" = true ]
  [ ! -e "$saved" ]
  [ ! -e "$rules" ]
}

@test "set: a mode the display does not have is refused, and nothing changes" {
  run cmd_set DP-2 mode 3840x2160@60.00
  [ "$status" -ne 0 ]
  [[ $output == *"DP-2 has no mode 3840x2160@60.00"* ]]
  fails grep -q "eval" "$CALLS"
  [ ! -e "$pending" ]
}

@test "set: a change Hyprland refuses goes back at once, and nothing waits to be kept" {
  stub hyprctl '[[ $1 == monitors ]] && cat "$LIVE"; [[ $1 != eval ]]'
  run cmd_set DP-2 mode 2560x1440@120.00
  [ "$status" -eq 1 ]
  [[ $output == *"did not take the change"* ]]
  grep -qx 'hyprctl reload' "$CALLS"
  fails grep -q '^nova-hyprland-x11-scale' "$CALLS"
  fails grep -q '^nova-theme' "$CALLS"
  fails grep -q '^setsid' "$CALLS"
  [ ! -e "$pending" ]
}

@test "keep: writes the change down, as a rule after monitors.lua's, without a reload" {
  cmd_set DP-2 mode 2560x1440@120.00
  run cmd_keep
  [ "$status" -eq 0 ]
  [ ! -e "$pending" ]
  [ "$(jq -r '."desc:Dell Inc. DELL U2724D 7XQ1234".mode' "$saved")" = 2560x1440@120.00 ]
  grep -qxF 'hl.monitor({ output = "desc:Dell Inc. DELL U2724D 7XQ1234", disabled = false, mode = "2560x1440@120.00", position = "1920x0", scale = 1, transform = 0 })' "$rules"
  fails grep -q "reload" "$CALLS"
}

@test "revert: the clock's own change goes back with a reload, and a later one's clock does not touch it" {
  run cmd_revert --soon
  [ "$status" -eq 2 ]
  [ "$output" = "nova-monitor: revert takes --stamp and --after" ]
  cmd_set DP-2 rotate 90
  stamp=$(jq -r .stamp "$pending")
  run cmd_revert --stamp 123
  [ -e "$pending" ]
  fails grep -q reload "$CALLS"
  run cmd_revert --stamp "$stamp"
  [ ! -e "$pending" ]
  grep -qx "hyprctl reload" "$CALLS"
  [ ! -e "$saved" ]
}

@test "set: changes made before keeping add up" {
  cmd_set DP-2 scale 1.25
  cmd_set DP-2 rotate 270
  cmd_keep
  [ "$(jq -c '."desc:Dell Inc. DELL U2724D 7XQ1234" | [.scale, .transform]' "$saved")" = '[1.25,3]' ]
}

@test "set: a scale becomes one Hyprland takes for the mode" {
  cmd_set eDP-1 scale 1.3
  cmd_keep
  [ "$(jq -c '."eDP-1".scale' "$saved")" = 1.3333333333333333 ]
}

@test "position: edge to edge, and the arrangement moved to start at 0,0" {
  run cmd_set DP-2 position left-of eDP-1
  [ "$status" -eq 0 ]
  cmd_keep
  [ "$(jq -c '[."eDP-1".position, ."desc:Dell Inc. DELL U2724D 7XQ1234".position]' "$saved")" = '["2560x0","0x0"]' ]
  cmd_set DP-2 position below eDP-1
  cmd_keep
  [ "$(jq -c '[."eDP-1".position, ."desc:Dell Inc. DELL U2724D 7XQ1234".position]' "$saved")" = '["0x0","0x1200"]' ]
}

@test "position: the arrangement is kept for the displays on, one for each set of them, the latest first" {
  cmd_set DP-2 position left-of eDP-1
  # A change before keeping keeps the arrangement waiting with it.
  cmd_set DP-2 scale 1.25
  cmd_keep
  [ "$(jq -c . "$arrangements")" = '[{"eDP-1":"2560x0","desc:Dell Inc. DELL U2724D 7XQ1234":"0x0"}]' ]
  [ "$(arranged)" = "desc:Dell Inc. DELL U2724D 7XQ1234=0x0 eDP-1=2560x0" ]
  # The same displays arranged again: the one arrangement, as it is now.
  cmd_set DP-2 position right-of eDP-1
  cmd_keep
  [ "$(jq -c . "$arrangements")" = '[{"eDP-1":"0x0","desc:Dell Inc. DELL U2724D 7XQ1234":"1920x0"}]' ]
  # Another display with the panel: another arrangement, first.
  live_two "Lenovo Group Limited L27h-4A UPHTD4K5"
  cmd_set DP-2 position above eDP-1
  cmd_keep
  [ "$(jq -c 'map(keys)' "$arrangements")" = '[["desc:Lenovo Group Limited L27h-4A UPHTD4K5","eDP-1"],["desc:Dell Inc. DELL U2724D 7XQ1234","eDP-1"]]' ]
  [ "$(arranged | wc -l)" -eq 2 ]
  # A change that is not an arrangement keeps none.
  cmd_set DP-2 rotate 90
  cmd_keep
  [ "$(jq length "$arrangements")" -eq 2 ]
}

# The arrangements given to the running config (hyprctl eval) in what was
# called since <from> lines into $CALLS, one a line: the Lua run against a
# stand-in for data/hypr/displays.lua.
given_live() { # [from]
  tail -n +"${1:-1}" "$CALLS" | grep -o 'if nova and nova.displays and nova.displays.arrangement_kept then .*' |
    while IFS= read -r call; do
      lua -e 'nova = { displays = { arrangement_kept = function(map)
          local keys = {}
          for key in pairs(map) do keys[#keys + 1] = key end
          table.sort(keys)
          local out = {}
          for _, key in ipairs(keys) do out[#out + 1] = key .. "=" .. map[key] end
          print(table.concat(out, " "))
        end } }' -e "$call"
    done
}

@test "keep: the arrangement is given to the running config too, as it is tried and as it is kept, with no reload" {
  cmd_set DP-2 position left-of eDP-1
  # Tried: given with its rules, in the one call.
  [ "$(given_live)" = "desc:Dell Inc. DELL U2724D 7XQ1234=0x0 eDP-1=2560x0" ]
  # A change after it, before keeping, gives it again.
  cmd_set DP-2 scale 1.25
  [ "$(given_live | wc -l)" -eq 2 ]
  from=$(($(wc -l <"$CALLS") + 1))
  cmd_keep
  [ "$(tail -n +"$from" "$CALLS" | grep -c '^hyprctl eval')" -eq 1 ]
  [ "$(given_live "$from")" = "desc:Dell Inc. DELL U2724D 7XQ1234=0x0 eDP-1=2560x0" ]
  fails grep -q reload "$CALLS"
  # A change that is no arrangement gives none.
  from=$(($(wc -l <"$CALLS") + 1))
  cmd_set DP-2 rotate 90
  cmd_keep
  [ -z "$(given_live "$from")" ]
}

@test "position: an arrangement not kept goes back with the rest" {
  cmd_set DP-2 position left-of eDP-1
  cmd_revert
  [ ! -e "$arrangements" ]
  cmd_set DP-2 scale 1.25
  cmd_keep
  [ ! -e "$arrangements" ]
  [ -z "$(arranged)" ]
}

@test "reset: a display's arrangements go with it" {
  cmd_set DP-2 position left-of eDP-1
  cmd_keep
  run cmd_reset DP-2
  [ "$status" -eq 0 ]
  [ "$(jq -c . "$arrangements")" = '[]' ]
  [ -z "$(arranged)" ]
}

@test "rules: an arrangement's descriptions are written as escapes, and one hand-edited out of shape is left out" {
  local hostile='Evil "]] }) os.execute("touch pwned") --'
  live_two "$hostile"
  cmd_set DP-2 position right-of eDP-1
  cmd_keep
  luac -p "$rules"
  [ "$(cd "$SCRATCH" && arranged)" = "desc:$hostile=1920x0 eDP-1=0x0" ]
  [ ! -e "$SCRATCH/pwned" ]
  echo '[{"eDP-1": "0x0\") os.exit(1) --"}, {"eDP-1": "0x0", "DP-2": "1920x0"}, "no"]' >"$arrangements"
  write_rules
  [ "$(arranged)" = "DP-2=1920x0 eDP-1=0x0" ]
}

@test "position: needs another display that is on" {
  run cmd_set DP-2 position right-of DP-2
  [ "$status" -ne 0 ]
  run cmd_set DP-2 position beside eDP-1
  [ "$status" -ne 0 ]
}

@test "off: never the only display on, and the laptop's panel through its own switch" {
  run cmd_set DP-2 off
  [ "$status" -eq 0 ]
  grep -qF 'hyprctl eval hl.monitor({ output = "desc:Dell Inc. DELL U2724D 7XQ1234", disabled = true })' "$CALLS"
  jq '.[0].disabled = true' "$LIVE" >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
  run cmd_set DP-2 off
  [ "$status" -ne 0 ]
  [[ $output == *"the only display on"* ]]
  run main set eDP-1 on
  grep -qx "nova-hyprland-monitor-internal on" "$CALLS"
}

@test "on: a display off since it was plugged in comes back as its rules have it, through Nova's switch, with nothing kept" {
  jq '.[1].disabled = true' "$LIVE" >"$LIVE.new"
  mv "$LIVE.new" "$LIVE"
  run cmd_set DP-2 on
  [ "$status" -eq 0 ]
  # The bar's own call (tests/qml/monitor-test.qml): displays.lua brings it
  # back at its best refresh and scale (tests/unit/session/hypr-displays.bats).
  grep -qxF 'hyprctl eval if nova and nova.displays and nova.displays.switch then nova.displays.switch("DP-2", true) else hl.monitor({ output = "DP-2", disabled = false, mode = "preferred", position = "auto", scale = "auto" }) end' "$CALLS"
  # Nothing for Settings to keep, nor to write down for good.
  [ ! -e "$pending" ]
  [ ! -e "$saved" ]
  fails grep -q '^setsid' "$CALLS"
  # One Settings keeps settings for comes back with them, to be kept.
  cmd_set DP-2 off
  cmd_keep
  : >"$CALLS"
  run cmd_set DP-2 on
  [ "$status" -eq 0 ]
  [ "$(jq -c '.candidate."desc:Dell Inc. DELL U2724D 7XQ1234" | [.mode, .disabled]' "$pending")" = '["2560x1440@59.95",false]' ]
  # Said, live: Hyprland keeps the off rule's disabled = true where a rule
  # for the same output leaves it out.
  grep -qF 'hyprctl eval hl.monitor({ output = "desc:Dell Inc. DELL U2724D 7XQ1234", disabled = false, mode = "2560x1440@59.95"' "$CALLS"
}

@test "rules: a description is written as escapes, never as code" {
  local hostile='Evil "]] }) os.execute("touch pwned") --'$'\n''é'
  live_two "$hostile"
  cmd_set DP-2 rotate 180
  cmd_keep
  command -v lua >/dev/null || needs lua
  luac -p "$rules"
  out=$(cd "$SCRATCH" && lua -e 'hl = { monitor = function(t) io.write(t.output, "\0") end }' "$rules")
  [ "$out" = "desc:$hostile"$'\0'"" ] || [ "$(printf '%s' "$out" | tr -d '\0')" = "desc:$hostile" ]
  [ ! -e "$SCRATCH/pwned" ]
}

@test "rules: a hand-edited entry that is not what Nova writes is left out" {
  mkdir -p "$(dirname "$saved")"
  echo '{"DP-2": {"mode": "1x1@1\"); os.exit(1) --", "position": "0x0", "scale": 1, "transform": 0},
         "eDP-1": {"mode": "3840x2400@60", "position": "0x0", "scale": 2, "transform": 0}}' >"$saved"
  write_rules
  [ "$(grep -c '^hl.monitor' "$rules")" = 1 ]
  grep -q '"eDP-1"' "$rules"
}

@test "reset: a display back to monitors.lua, at once" {
  cmd_set DP-2 scale 1.25
  cmd_keep
  cmd_set eDP-1 scale 1.6
  cmd_keep
  run cmd_reset DP-2
  [ "$status" -eq 0 ]
  [ "$(jq -c 'keys' "$saved")" = '["eDP-1"]' ]
  fails grep -q DELL "$rules"
  grep -qx "hyprctl reload" "$CALLS"
}

@test "the lid watcher brings the panel back as Settings keeps it, over monitors.lua" {
  mkdir -p "$HOME/.config/hypr" "$(dirname "$saved")"
  echo 'hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 2 })' >"$HOME/.config/hypr/monitors.lua"
  echo '{"eDP-1": {"mode": "3840x2400@60", "position": "2560x0", "scale": 1.6, "transform": 0}}' >"$saved"
  stub nova-hyprland-monitor-laptop 'echo eDP-1'
  stub nova-hyprland-monitor-internal-mirror
  stub nova-hw-clamshell 'exit 1'
  run "$REPO_ROOT/src/cli/bin/nova-hyprland-monitor-clamshell"
  [ "$status" -eq 0 ]
  grep -qxF 'hyprctl eval hl.monitor({ output = "eDP-1", mode = "preferred", position = "2560x0", scale = 1.6 }); if nova and nova.displays and nova.displays.changed then nova.displays.changed() end' "$CALLS"
}

@test "remember: the bar's scale is kept for that display, in its settings or in new ones placed as Hyprland places it" {
  # Settings keeps nothing for the Dell: new settings, at the mode it shows,
  # at "auto", so it moves nowhere it would not.
  run cmd_remember DP-2 scale 1.25
  [ "$status" -eq 0 ]
  [ "$(jq -c '."desc:Dell Inc. DELL U2724D 7XQ1234" | [.mode, .position, .scale, .transform]' "$saved")" = '["2560x1440@59.95","auto",1.25,0]' ]
  grep -qxF 'hl.monitor({ output = "desc:Dell Inc. DELL U2724D 7XQ1234", disabled = false, mode = "2560x1440@59.95", position = "auto", scale = 1.25, transform = 0 })' "$rules"
  # The panel, kept where Settings has it: only its scale changes.
  cmd_set eDP-1 scale 2
  cmd_keep
  cmd_remember eDP-1 scale 1.6
  [ "$(jq -c '."eDP-1" | [.position, .scale]' "$saved")" = '["0x0",1.6]' ]
  grep -qF 'scale = 1.6,' "$rules"
  # A step written short is kept as the step itself, as Settings keeps it.
  cmd_remember DP-2 scale 1.33333
  [ "$(jq -c '."desc:Dell Inc. DELL U2724D 7XQ1234".scale' "$saved")" = 1.3333333333333333 ]
  # Anything but a scale is not kept.
  run cmd_remember eDP-1 scale big
  [ "$(jq '."eDP-1".scale' "$saved")" = 1.6 ]
}
