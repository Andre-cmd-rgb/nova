#!/usr/bin/env bats

# nova input, behind Settings → Keyboard & Mouse: what it reads back from
# Hyprland, what it keeps, the Lua it writes from that, and what it refuses.
# Hyprland is a stub that answers getoption from $LIVE and logs every call;
# xkb's list of layouts is a few lines of the real one.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_STATE_HOME="$SCRATCH/state" CALLS="$SCRATCH/calls" LIVE="$SCRATCH/live"
  export NOVA_XKB_RULES="$SCRATCH/evdev.lst" XDG_RUNTIME_DIR="$SCRATCH/run" NOVA_PATH="$SCRATCH/nova"
  export HYPRLAND_INSTANCE_SIGNATURE=test
  mkdir -p "$HOME" "$SCRATCH/bin" "$XDG_RUNTIME_DIR" "$NOVA_PATH/default/hypr"
  ln -s "$REPO_ROOT/data/hypr/keyboard.lua" "$NOVA_PATH/default/hypr/keyboard.lua"
  printf 'nova.swipe(3)\n' >"$NOVA_PATH/default/hypr/input.lua"
  printf '%s\n' '! layout' '  us              English (US)' '  de              German' '  fr              French' '  ru              Russian' '' \
    '! variant' '  intl            us: English (US, intl., with dead keys)' '  nodeadkeys      de: German (no dead keys)' \
    '  rus             us: Russian (US, phonetic)' '  ruchey_en       ru: Russian (engineering, EN)' '' \
    '! option' '  grp:alts_toggle      Both Alts together' >"$NOVA_XKB_RULES"
  # Each getoption asked for, answered from $LIVE ("option<TAB>json"), in
  # Hyprland's form; nothing when Hyprland is not there ($LIVE missing).
  stub hyprctl '
[[ $1 == -j && $2 == --batch ]] || exit 0
[[ -f $LIVE ]] || exit 1
IFS=";" read -ra asked <<<"$3"
for one in "${asked[@]}"; do
  option=$(sed -E "s/^[[:space:]]*getoption //; s/[[:space:]]*$//" <<<"$one")
  value=$(awk -F "\t" -v o="$option" "\$1 == o { print \$2 }" "$LIVE")
  [[ -n $value ]] && printf "{\"option\": \"%s\", %s, \"set\": true }\n\n" "$option" "$value"
done'
  stub nova-hw-touchpad 'echo elan-touchpad'
  export PATH="$SCRATCH/bin:$PATH"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-input"
  saved=$XDG_STATE_HOME/nova/input.json
  rules=$XDG_STATE_HOME/nova/toggles/hypr/input-settings.lua
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# Hyprland's settings as a laptop has them with Nova's defaults, one German.
live_laptop() {
  printf '%s\t%s\n' \
    input:kb_layout '"str": "us,de"' input:kb_variant '"str": ",nodeadkeys"' \
    input:kb_options '"str": "grp:alt_shift_toggle,caps:escape"' \
    input:repeat_delay '"int": 250' input:repeat_rate '"int": 40' input:sensitivity '"float": -0.300000' \
    input:accel_profile '"str": "flat"' input:left_handed '"bool": true' \
    input:natural_scroll '"bool": false' input:touchpad:natural_scroll '"bool": true' \
    input:touchpad:tap_to_click '"bool": true' input:touchpad:clickfinger_behavior '"bool": true' >"$LIVE"
}

shown() { cmd_json | jq -c "$1"; }

@test "json: what Hyprland has in effect, its layouts with their variants" {
  live_laptop
  run cmd_json
  [ "$status" -eq 0 ]
  [ "$(jq -c "del(.nonLatin)" <<<"$output")" = '{"layouts":["us","de:nodeadkeys"],"switch":"alt-shift","caps":"escape","repeat":{"delay":250,"rate":40},"mouse":{"speed":-0.3,"acceleration":false,"natural":false,"leftHanded":true},"touchpad":{"speed":-0.3,"natural":true,"tap":true,"corner":false,"swipe":3}}' ]
}

@test "json: a switch or a Caps Lock that Settings does not offer is another one; none is none" {
  live_laptop
  sed -i 's/grp:alt_shift_toggle,caps:escape/grp:win_space_toggle,caps:super/' "$LIVE"
  [ "$(shown '[.switch, .caps]')" = '["other","other"]' ]
  sed -i 's/grp:win_space_toggle,caps:super//' "$LIVE"
  [ "$(shown '[.switch, .caps]')" = '["none","caps-lock"]' ]
}

@test "json: with no Hyprland to ask, what is kept, else Nova's; no touchpad where there is none" {
  stub nova-hw-touchpad 'exit 1'
  [ "$(shown 'del(.nonLatin)')" = '{"layouts":[],"switch":"none","caps":"caps-lock","repeat":{"delay":250,"rate":40},"mouse":{"speed":0,"acceleration":true,"natural":false,"leftHanded":false},"touchpad":null}' ]
  stub nova-hw-touchpad 'echo elan-touchpad'
  write_file "$saved" '{"layouts":["de"],"switch":"alts","caps":"ctrl","mouse":{"speed":0.5,"acceleration":false},"touchpad":{"natural":false,"tap":false,"corner":true,"swipe":0}}'
  [ "$(shown '[.layouts, .switch, .caps, .mouse.speed, .mouse.acceleration]')" = '[["de"],"alts","ctrl",0.5,false]' ]
  [ "$(shown .touchpad)" = '{"speed":0.5,"natural":false,"tap":false,"corner":true,"swipe":0}' ]
}

@test "json: the swipe is not offered where Nova's Hyprland settings cannot change it" {
  : >"$NOVA_PATH/default/hypr/input.lua"
  [ "$(shown .touchpad.swipe)" = null ]
  run cmd_swipe 4
  [ "$status" -eq 1 ]
  [ ! -e "$saved" ]
}

@test "each change is kept, written out as Lua after the user's input.lua, and applied with a reload" {
  cmd_layouts us de:nodeadkeys
  cmd_switch ctrl-shift
  cmd_repeat 300 30
  main natural-scroll mouse on
  main natural-scroll touchpad off
  main primary-button right
  main tap-to-click off
  main right-click corner
  cmd_swipe off
  [ "$(jq -c . "$saved")" = '{"layouts":["us","de:nodeadkeys"],"switch":"ctrl-shift","repeat":{"delay":300,"rate":30},"mouse":{"natural":true,"leftHanded":true},"touchpad":{"name":"elan-touchpad","natural":false,"tap":false,"corner":true,"swipe":0}}' ]
  [ "$(sed 1d "$rules")" = 'hl.config({ input = { repeat_delay = 300, repeat_rate = 30, natural_scroll = true, left_handed = true, touchpad = { natural_scroll = false, tap_to_click = false, clickfinger_behavior = false } } })
hl.config({ input = require("default.hypr.keyboard").chosen({ "us", "de" }, { "", "nodeadkeys" }, "grp:ctrl_shift_toggle") })
if nova.swipe then nova.swipe(0) end' ]
  [ "$(grep -c '^hyprctl reload$' "$CALLS")" -eq 9 ]
  cmd_switch none
  grep -qF '{ "", "nodeadkeys" }, "")' "$rules"
}

@test "the login screen is told of other keys, once Hyprland has them, and of nothing else" {
  stub nova-theme-apply
  cmd_layouts de
  cmd_switch alt-shift
  cmd_caps escape
  cmd_repeat 300 30
  [ "$(grep -c '^nova-theme-apply' "$CALLS")" -eq 3 ]
  [ "$(grep -A1 '^hyprctl reload$' "$CALLS" | sed -n 2p)" = 'nova-theme-apply greeter' ]
}

@test "the mouse's speed and acceleration leave the touchpad's as they were" {
  live_laptop
  cmd_speed mouse 0.4
  main acceleration off
  [ "$(sed 1d "$rules")" = 'hl.config({ input = { sensitivity = 0.4, accel_profile = "flat" } })
hl.device({ name = "elan-touchpad", sensitivity = -0.3, accel_profile = "adaptive" })' ]
  cmd_speed touchpad 0.1
  grep -qF 'hl.device({ name = "elan-touchpad", sensitivity = 0.1,' "$rules"
  grep -qF 'sensitivity = 0.4' "$rules"
  sed -i 's/-0.300000/0.400000/' "$LIVE"
  [ "$(shown '[.mouse.speed, .touchpad.speed]')" = '[0.4,0.1]' ]
}

@test "with no touchpad, only the mouse has a speed" {
  stub nova-hw-touchpad 'exit 1'
  cmd_speed mouse -0.2
  [ "$(sed 1d "$rules")" = 'hl.config({ input = { sensitivity = -0.2 } })' ]
  run cmd_speed touchpad 0.1
  [ "$status" -eq 1 ]
  [[ $output == *"there is no touchpad"* ]]
}

@test "caps: what Caps Lock does is changed, and the other options stay" {
  cmd_caps escape
  options_after() { # options
    lua - "$rules" "$1" <<'LUA'
local options = arg[2]
hl = { get_config = function() return options end, config = function(set) options = set.input.kb_options end }
dofile(arg[1])
print(options)
LUA
  }
  [ "$(options_after 'grp:alts_toggle,ctrl:nocaps,lv3:ralt_switch')" = 'caps:escape,grp:alts_toggle,lv3:ralt_switch' ]
  [ "$(options_after '')" = 'caps:escape' ]
  cmd_caps caps-lock
  [ "$(options_after 'compose:caps,grp:alts_toggle')" = 'grp:alts_toggle' ]
}

@test "from a text console, which names no Hyprland, the change reaches the first one running" {
  unset HYPRLAND_INSTANCE_SIGNATURE
  cmd_repeat 300 30
  [ "$(grep -c '^hyprctl -i 0 reload$' "$CALLS")" -eq 1 ]
}

@test "layouts with no switch chosen leave the switch to the config: nil" {
  cmd_layouts ru
  [ "$(sed 1d "$rules")" = 'hl.config({ input = require("default.hypr.keyboard").chosen({ "ru" }, { "" }, nil) })' ]
}

@test "preview: the keys a layout types, alone and with Shift, in the keyboard's four rows" {
  command -v xkbcli >/dev/null || skip "no xkbcli"
  unset NOVA_XKB_RULES
  run "$REPO_ROOT/src/cli/bin/nova-input" preview de
  [ "$status" -eq 0 ]
  [ "$(jq -c 'map(length)' <<<"$output")" = '[13,12,12,11]' ]
  [ "$(jq -c '[.[1][0], .[1][5], .[1][10], .[0][2]]' <<<"$output")" = '[["q","Q"],["z","Z"],["ü","Ü"],["2","\""]]' ]
  run "$REPO_ROOT/src/cli/bin/nova-input" preview ru
  [ "$(jq -c '.[1][0]' <<<"$output")" = '["й","Й"]' ]
  run "$REPO_ROOT/src/cli/bin/nova-input" preview 'de;x'
  [ "$status" -eq 1 ]
}

@test "layouts: only xkb's, with their own variants, one to four, none twice; nothing kept on a refusal" {
  run cmd_layouts xx
  [ "$status" -eq 1 ]
  [[ $output == *"xkb has no layout 'xx'"* ]]
  run cmd_layouts de:intl
  [[ $output == *"xkb has no variant 'intl' of 'de'"* ]]
  run cmd_layouts 'us;os.execute("x")'
  [[ $output == *"no layout 'us;os.execute(\"x\")'"* ]]
  run cmd_layouts us de ru us:intl de:nodeadkeys
  [[ $output == *"one layout to four"* ]]
  run cmd_layouts
  [[ $output == *"one layout to four"* ]]
  run cmd_layouts de us de
  [[ $output == *"named twice"* ]]
  [ ! -e "$saved" ]
  [ ! -e "$rules" ]
  [ ! -e "$CALLS" ]
}

@test "layouts: four at most with the US a non-Latin first one gets, which keyboard.lua names" {
  run cmd_layouts ru de fr de:nodeadkeys
  [ "$status" -eq 1 ]
  [[ $output == *"ru first gets US ahead of it, and xkb takes four layouts at most"* ]]
  [ ! -e "$saved" ]
  run cmd_layouts us:rus de fr ru
  [ "$status" -eq 1 ]
  [[ $output == *"us:rus first gets US ahead of it"* ]]
  cmd_layouts ru:ruchey_en de fr ru
  cmd_layouts ru de fr us:intl
  cmd_layouts ru de fr
  cmd_layouts de fr ru us
  [ "$(jq -c .layouts "$saved")" = '["de","fr","ru","us"]' ]
  [ "$(cmd_json | jq -c '[(.nonLatin | index("ru") != null), (.nonLatin | index("de") != null)]')" = '[true,false]' ]
}

@test "with no Hyprland to tell, a change is kept all the same, and said to wait for it" {
  stub hyprctl 'exit 1'
  run cmd_repeat 300 30
  [ "$status" -eq 0 ]
  [[ $output == *"kept; Hyprland takes it as it starts"* ]]
  [ "$(jq -c .repeat.rate "$saved")" = 30 ]
  grep -qF 'repeat_rate = 30' "$rules"
}

@test "one change at a time: each waits for another under way, and none is lost" {
  local held
  exec {held}>>"$XDG_RUNTIME_DIR/nova-input.lock"
  flock "$held"
  "$REPO_ROOT/src/cli/bin/nova-input" repeat 300 30 {held}>&- &
  sleep 0.5
  [ ! -e "$saved" ]
  exec {held}>&-
  wait
  [ "$(jq -c .repeat.delay "$saved")" = 300 ]
  for change in "switch none" "caps ctrl" "speed mouse -0.2" "natural-scroll mouse on" "natural-scroll touchpad off" "tap-to-click off"; do
    # shellcheck disable=SC2086 # the words are the arguments
    "$REPO_ROOT/src/cli/bin/nova-input" $change &
  done
  wait
  [ "$(jq -c '[.switch, .caps, .repeat.delay, .mouse.speed, .mouse.natural, .touchpad.natural, .touchpad.tap]' "$saved")" = '["none","ctrl",300,-0.2,true,false,false]' ]
}

@test "the rest refuse what is not theirs, and keep nothing" {
  run cmd_switch shift
  [[ $output == *"alts, alt-shift, ctrl-shift, or none"* ]]
  local words
  for words in "switch" "caps super" "repeat 50 30" "repeat 300 0" "repeat 300" "speed mouse 1.5" "speed mouse fast" "speed 0.5" \
    "natural-scroll trackball on" "tap-to-click yes" "acceleration" "primary-button middle" "right-click three" "swipe 5"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run main $words
    [ "$status" -eq 1 ] || { echo "took: $words"; return 1; }
  done
  [ ! -e "$saved" ]
}

@test "a kept file edited into other shapes writes only what is safe to run" {
  write_file "$saved" '{"layouts":["us\") os.execute(\"x"],"repeat":{"delay":"300","rate":30},"mouse":{"speed":9,"natural":"yes","acceleration":"flat\""},"caps":"x\"","touchpad":{"name":"a\") os.execute(\"x","speed":0.1,"tap":true,"swipe":"x"},"switch":"grp:x\")"}'
  write_rules
  [ "$(sed 1d "$rules")" = 'hl.config({ input = { touchpad = { tap_to_click = true } } })' ]
  write_file "$saved" '{"layouts":["us"],"switch":"x\") os.execute(\"y"}'
  write_rules
  [ "$(sed 1d "$rules")" = 'hl.config({ input = require("default.hypr.keyboard").chosen({ "us" }, { "" }, nil) })' ]
}

@test "a kept file left empty as the power went is as none: the page reads, and a change is kept" {
  live_laptop
  mkdir -p "${saved%/*}"
  : >"$saved"
  [ "$(shown .layouts)" = '["us","de:nodeadkeys"]' ]
  cmd_caps escape
  [ "$(jq -c . "$saved")" = '{"caps":"escape"}' ]
}

@test "with no arguments, what is in effect, in words" {
  live_laptop
  run main
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Layouts: us, de:nodeadkeys, switched with alt-shift" ]
  [ "${lines[2]}" = "Key repeat: after 250 ms, 40 a second" ]
  [ "${lines[3]}" = "Mouse: speed -0.3, acceleration off, natural scrolling off, primary button right" ]
  [ "${lines[4]}" = "Touchpad: speed -0.3, natural scrolling on, tap to click on, right click two-fingers, swipe 3" ]
  run main sideways
  [ "$status" -eq 2 ]
  [ "$output" = "nova-input: no command 'sideways'; try nova input --help" ]
}
