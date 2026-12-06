#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home"
  export NOVA_PATH="$SCRATCH/share"
  export NOVA_POWER_SUPPLY="$SCRATCH/power_supply"
  export NOVA_DMI_PATH="$SCRATCH/dmi"
  export NOVA_RFKILL_PATH="$SCRATCH/rfkill"
  export NOVA_USB_PATH="$SCRATCH/usb" XDG_RUNTIME_DIR="$SCRATCH/run"
  export NOVA_BROWSER_PENDING="$SCRATCH/browser-pending"
  mkdir -p "$NOVA_USB_PATH" "$XDG_RUNTIME_DIR"
  mkdir -p "$HOME" "$NOVA_PATH/default" "$NOVA_PATH/shell/plugins" "$NOVA_POWER_SUPPLY" "$NOVA_DMI_PATH" "$SCRATCH/bin" "$SCRATCH/sys"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  # Only the tools the commands need, so whatever this machine has installed
  # (browsers, editors, a real nova) cannot leak into the results: readlink
  # and dirname too, by which nova update finds the nova-files beside it.
  local tool
  for tool in bash cat jq sed awk grep df find xargs uname sort head tail tr mkdir mv mktemp dirname readlink rm env; do
    ln -s "$(command -v "$tool")" "$SCRATCH/sys/$tool"
  done
  ln -s "$REPO_ROOT/src/cli/bin/nova-settings" "$SCRATCH/bin/nova-settings"
  ln -s "$REPO_ROOT/src/cli/bin/nova-idle-lock" "$SCRATCH/bin/nova-idle-lock"
  ln -s "$REPO_ROOT/src/cli/bin/nova-idle-screen-off" "$SCRATCH/bin/nova-idle-screen-off"
  ln -s "$REPO_ROOT/src/cli/bin/nova-shell-config" "$SCRATCH/bin/nova-shell-config"
  ln -s "$REPO_ROOT/src/cli/bin/nova-hw-battery" "$SCRATCH/bin/nova-hw-battery"
  ln -s "$REPO_ROOT/data/hardware/bin/nova-hw-model" "$SCRATCH/bin/nova-hw-model"
  ln -s "$REPO_ROOT/src/cli/bin/nova-hyprland-toggle-enabled" "$SCRATCH/bin/nova-hyprland-toggle-enabled"
  # The default apps' helpers, whose lists Settings offers.
  for tool in nova-default-browser nova-default-editor nova-default-terminal; do
    ln -s "$REPO_ROOT/src/cli/bin/$tool" "$SCRATCH/bin/$tool"
  done
  SAFE_PATH="$SCRATCH/bin:$SCRATCH/sys"
}

nova-settings() { PATH=$SAFE_PATH "$SCRATCH/bin/nova-settings" "$@"; }
nova-idle-lock() { PATH=$SAFE_PATH "$SCRATCH/bin/nova-idle-lock" "$@"; }
nova-idle-screen-off() { PATH=$SAFE_PATH "$SCRATCH/bin/nova-idle-screen-off" "$@"; }

teardown() { teardown_scratch; }

stub() { # name [body]
  printf '#!/bin/bash\n%s\n' "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

state() { nova-settings state | jq -c "$1"; }

@test "state: everything missing still makes a whole answer" {
  run nova-settings state
  [ "$status" -eq 0 ]
  [ "$(jq -c .appearance <<<"$output")" = '{"theme":"","themes":[],"background":"","backgrounds":0,"font":"","fonts":[],"textSize":12,"adaptive":"","windowBorders":true,"windowGaps":true}' ]
  [ "$(jq -c .battery <<<"$output")" = '{"present":false}' ]
  [ "$(jq -c .screenTime <<<"$output")" = false ]
  [ "$(jq -c .lock <<<"$output")" = '{"seconds":300,"screenOff":300,"screenOffOnBattery":60,"fingerprint":false}' ]
  [ "$(jq -c '[.apps.browsers, .apps.editors, .apps.terminals]' <<<"$output")" = '[[],[],[]]' ]
  [ "$(jq -r .bar.transparent <<<"$output")" = true ]
  [ "$(jq -c '.bar.shown | index("nova.power") != null' <<<"$output")" = true ]
  [ "$(jq -c .updates <<<"$output")" = '{"candidates":false,"firmware":false}' ]
  [ "$(jq -c .displays <<<"$output")" = '{"displays":[],"pending":null}' ]
  [ "$(jq -c .bluetooth <<<"$output")" = null ]
}

@test "state <section>...: those sections alone, as the whole gives them, in its order" {
  local whole section
  # About's free disk space is df's, which changes whenever anything writes
  # (other tests, run side by side): fixed, so the reads can match.
  stub df 'printf "x x\n100 50\n"'
  whole=$(nova-settings state | jq -cS .)
  for section in $(jq -r 'keys_unsorted[]' <<<"$whole"); do
    [ "$(nova-settings state "$section" | jq -cS .)" = "$(jq -cS --arg s "$section" '{($s): .[$s]}' <<<"$whole")" ]
  done
  [ "$(nova-settings state lock bar appearance | jq -c 'keys_unsorted')" = '["appearance","bar","lock"]' ]
}

@test "state <section>: one it has not is refused, naming those it has" {
  run nova-settings state bar wallpaper
  [ "$status" -eq 2 ]
  [[ $output == *"no section 'wallpaper' of the state; the sections are: appearance battery "* ]]
}

@test "state: Settings reads it by the sections it has (StateSections.js)" {
  local js=$REPO_ROOT/src/shell/plugins/settings/StateSections.js listed made
  # Every section, in the state's order.
  listed=$(sed -n '/^var SECTIONS = \[/,/\]/p' "$js" | grep -o '"[A-Za-z]*"' | tr -d '"' | paste -sd' ')
  [ "$listed" = "$(nova-settings state | jq -r 'keys_unsorted | join(" ")')" ]
  # What shell.json makes (the config part), and Screen Time.
  listed=$(sed -n 's/^var SHELL_JSON = \[\(.*\)\]/\1/p' "$js" | grep -o '"[A-Za-z]*"' | tr -d '"' | sort | paste -sd' ')
  made=$({
    grep -oE '\[[A-Za-z]+\]=("[a-zA-Z ]*)?\bconfig\b' "$REPO_ROOT/src/cli/bin/nova-settings" | grep -oE '^\[[A-Za-z]+\]' | tr -d '[]'
    echo screenTime
  } | sort | paste -sd' ')
  [ "$listed" = "$made" ]
}

@test "state: the displays as nova monitor lists them" {
  stub nova-monitor '[[ $* == "list --json" ]] && echo "{\"displays\":[{\"name\":\"eDP-1\"}],\"pending\":{\"until\":99}}"'
  [ "$(state .displays)" = '{"displays":[{"name":"eDP-1"}],"pending":{"until":99}}' ]
}

@test "state: the keyboard and the pointer as nova input has them, or nothing where it cannot say" {
  [ "$(state .input)" = '{}' ]
  stub nova-input '[[ $* == "--json" ]] && echo "{\"layouts\":[\"us\",\"de\"],\"touchpad\":true}"'
  [ "$(state .input)" = '{"layouts":["us","de"],"touchpad":true}' ]
}

@test "state: the time and the locale as nova time and nova locale have them, and the bar clock's format" {
  [ "$(state '[.time, .locale, .clock.format]')" = '[{},{},"dddd HH:mm"]' ]
  stub nova-time '[[ $* == --json ]] && echo "{\"zone\":\"Europe/Rome\",\"ntp\":true}"'
  stub nova-locale '[[ $* == --json ]] && echo "{\"language\":{\"locale\":\"it_IT.UTF-8\"}}"'
  mkdir -p "$HOME/.config/nova"
  jq '.bar.layout.center[1] = {id: "nova.clock", format: "h:mm AP"}' "$NOVA_PATH/default/shell.json" >"$HOME/.config/nova/shell.json"
  [ "$(state '[.time, .locale, .clock]')" = '[{"zone":"Europe/Rome","ntp":true},{"language":{"locale":"it_IT.UTF-8"}},{"format":"h:mm AP","formatAlt":"","hours":24}]' ]
  # Switched off, it is not in the bar, but keeps its format: the hours
  # every time of day follows.
  jq '.bar.layout.center[1].off = true' "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  [ "$(state '[.clock.format, (.bar.shown | index("nova.clock"))]')" = '["h:mm AP",null]' ]
  # The hours kept for a format without any, off or not.
  jq '.bar.layout.center[1] = {id: "nova.clock", format: "d MMMM yyyy", hours: 12, off: true}' "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  [ "$(state '.clock.hours')" = 12 ]
  # One on the bar counts before one off it.
  jq '.bar.layout.right += [{id: "nova.clock", format: "HH:mm"}]' "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  [ "$(state '.clock.format')" = '"HH:mm"' ]
  # A bare id on the bar is a clock there, with Nova's format, before one
  # off it, as the bar and ClockFormat.js have it; and the bar shows it.
  jq '.bar.layout |= map_values(map(select(.id? != "nova.clock"))) | .bar.layout.center = ["nova.clock", {id: "nova.clock", format: "h:mm AP", hours: 12, off: true}]' \
    "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  [ "$(state '[.clock, (.bar.shown | index("nova.clock") != null)]')" = '[{"format":"","formatAlt":"","hours":24},true]' ]
  # With no entry at all, none.
  jq '.bar.layout |= map_values(map(select(. != "nova.clock" and .id? != "nova.clock")))' "$HOME/.config/nova/shell.json" >"$SCRATCH/shell.json"
  mv "$SCRATCH/shell.json" "$HOME/.config/nova/shell.json"
  [ "$(state '.clock')" = '{}' ]
}

@test "state: whether this system tests release candidates, as nova update switches it" {
  [ "$(state .updates.candidates)" = false ]
  PATH=$SAFE_PATH "$REPO_ROOT/src/cli/bin/nova-update" --candidates on
  [ "$(state .updates.candidates)" = true ]
  PATH=$SAFE_PATH "$REPO_ROOT/src/cli/bin/nova-update" --candidates off
  [ "$(state .updates.candidates)" = false ]
}

@test "state: themes with their colors, and the current one" {
  stub nova-theme 'case "$*" in
    "list --colors") printf "white\t#ffffff\t#000000\t#6e6e6e\nnord\t#2e3440\t#d8dee9\t#88c0d0\n" ;;
    current) echo white ;;
    "bg list") printf "/s/current/theme/backgrounds/nova.svg\n/h/.config/nova/backgrounds/lake.jpg\n" ;;
    *) exit 1 ;;
  esac'
  [ "$(state '.appearance.theme')" = '"white"' ]
  [ "$(state '.appearance.themes[1]')" = '{"name":"nord","background":"#2e3440","foreground":"#d8dee9","accent":"#88c0d0"}' ]
  # Not an adaptive theme: nothing to choose between.
  [ "$(state '.appearance.adaptive')" = '""' ]
  # The wordmark and a photo: one other to change to (the welcome offers it).
  [ "$(state '.appearance.backgrounds')" = 2 ]
}

# Appearance's Window borders switch runs nova-hyprland-toggle, which copies
# Nova's own Lua for it among the toggles Hyprland loads; the state reads it
# back. No gaps takes the borders away too, and the state says so.
@test "state: window borders and gaps on, until their Hyprland toggles take them away" {
  ln -s "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  ln -s "$REPO_ROOT/src/cli/bin/nova-hyprland-toggle" "$SCRATCH/bin/nova-hyprland-toggle"
  stub hyprctl
  # Its cp and mkdir are the system's; hyprctl is the stub, first on PATH.
  toggle() { PATH=$SCRATCH/bin:/usr/bin nova-hyprland-toggle "$@"; }
  [ "$(state '.appearance | [.windowBorders, .windowGaps]')" = '[true,true]' ]
  toggle window-no-borders on
  cmp "$REPO_ROOT/data/hypr/toggles/window-no-borders.lua" "$HOME/.local/state/nova/toggles/hypr/window-no-borders.lua"
  [ "$(state '.appearance | [.windowBorders, .windowGaps]')" = '[false,true]' ]
  toggle window-no-gaps on
  [ "$(state '.appearance | [.windowBorders, .windowGaps]')" = '[false,false]' ]
  toggle window-no-borders off
  [ "$(state '.appearance | [.windowBorders, .windowGaps]')" = '[true,false]' ]
  # Where XDG_STATE_HOME points, as Nova's tools and Hyprland's config read it.
  XDG_STATE_HOME=$SCRATCH/state toggle window-no-borders on
  [ "$(XDG_STATE_HOME=$SCRATCH/state state '.appearance | [.windowBorders, .windowGaps]')" = '[false,true]' ]
}

@test "state: whether an adaptive theme is dark, light or as its background is" {
  stub nova-theme 'case "$*" in
    current) echo adaptive ;;
    adaptive) echo dark ;;
    *) exit 1 ;;
  esac'
  [ "$(state '.appearance.adaptive')" = '"dark"' ]
}

@test "state: the battery's health, charge limit, lid and power button" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  echo 81000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full"
  echo 100000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full_design"
  echo 586 >"$NOVA_POWER_SUPPLY/BAT0/cycle_count"
  stub nova-battery-limit 'echo "{\"kind\":\"threshold\",\"limit\":80,\"on\":true}"'
  stub nova-power-lid 'echo lock'
  stub nova-power-button 'echo sleep'
  stub nova-power-hibernate 'echo 4h'
  [ "$(state .battery)" = '{"present":true,"health":81,"cycles":[586],"limit":{"kind":"threshold","limit":80,"on":true},"lid":"lock","powerButton":"sleep","hibernate":"4h","empty":{"percent":0,"runs":0,"hibernate":0}}' ]
}

@test "state: where the battery runs out, as Battery Life learned it" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  stub nova-battery '[[ $1 == empty && $2 == --json ]] && echo "{\"percent\":11.18,\"runs\":2,\"hibernate\":12.96}"'
  [ "$(state .battery.empty)" = '{"percent":11.18,"runs":2,"hibernate":12.96}' ]
  stub nova-battery 'exit 1'
  [ "$(state .battery.empty.percent)" = 0 ]
}

# A ThinkPad with one battery inside and one that comes out: both together,
# and each one's cycles. A battery that counts charge, not energy, is made
# energy by its design voltage, so that the two add up.
@test "state: two batteries' health together, and each one's cycles" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0" "$NOVA_POWER_SUPPLY/BAT1"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  echo 20000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full"
  echo 24000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full_design"
  echo 312 >"$NOVA_POWER_SUPPLY/BAT0/cycle_count"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT1/type"
  echo 4000000 >"$NOVA_POWER_SUPPLY/BAT1/charge_full"
  echo 5000000 >"$NOVA_POWER_SUPPLY/BAT1/charge_full_design"
  echo 11400000 >"$NOVA_POWER_SUPPLY/BAT1/voltage_min_design"
  echo 120 >"$NOVA_POWER_SUPPLY/BAT1/cycle_count"
  # (20 + 45.6) Wh of (24 + 57) Wh held new.
  [ "$(state .battery.health)" = 80 ]
  [ "$(state .battery.cycles)" = '[312,120]' ]
  # One that says nothing of its size or its count is left out of each.
  rm "$NOVA_POWER_SUPPLY/BAT1/charge_full" "$NOVA_POWER_SUPPLY/BAT1/cycle_count"
  [ "$(state .battery.health)" = 83 ]
  [ "$(state .battery.cycles)" = '[312]' ]
}

# A battery counting charge with no design voltage cannot be made energy:
# its µAh are not added to the other's µWh, and the other's health is the
# computer's. Alone, its own µAh give it.
@test "state: a battery in charge with no voltage is not added to one in energy" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0" "$NOVA_POWER_SUPPLY/BAT1"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  echo 20000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full"
  echo 25000000 >"$NOVA_POWER_SUPPLY/BAT0/energy_full_design"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT1/type"
  echo 1000000 >"$NOVA_POWER_SUPPLY/BAT1/charge_full"
  echo 4000000 >"$NOVA_POWER_SUPPLY/BAT1/charge_full_design"
  [ "$(state .battery.health)" = 80 ]
  rm -r "$NOVA_POWER_SUPPLY/BAT0"
  [ "$(state .battery.health)" = 25 ]
}

@test "state: no hibernate choice where the computer cannot hibernate" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  stub nova-power-hibernate 'echo "nova-power-hibernate: this computer cannot hibernate" >&2; exit 1'
  [ "$(state .battery.hibernate)" = '""' ]
}

@test "state: the battery is the computer's, whatever its firmware calls it, and not a mouse's" {
  mkdir -p "$NOVA_POWER_SUPPLY/hidpp_battery_0" "$NOVA_POWER_SUPPLY/CMB0"
  echo Battery >"$NOVA_POWER_SUPPLY/hidpp_battery_0/type"
  echo Device >"$NOVA_POWER_SUPPLY/hidpp_battery_0/scope"
  [ "$(state .battery.present)" = false ]
  # An LG gram's.
  echo Battery >"$NOVA_POWER_SUPPLY/CMB0/type"
  echo 586 >"$NOVA_POWER_SUPPLY/CMB0/cycle_count"
  [ "$(state .battery.cycles)" = '[586]' ]
}

# The power modes are the shell's to read, once for Settings, the bar's
# battery panel and Battery Life (Commons/PowerModes.qml): not here.
@test "state: the GPU mode and undervolt, on Performance, battery or not, and no power modes of its own" {
  stub nova-power-profile 'printf "power-saver\t0\nbalanced\t1\n"'
  stub nova-power-gpu '[[ $* == mode ]] && echo off'
  stub nova-power-undervolt '[[ $* == "status --json" ]] && echo "{\"core\":-80,\"cache\":-70,\"state\":\"applied\",\"reason\":null,\"intel\":true}"'
  [ "$(state .performance)" = '{"gpu":"off","undervolt":{"core":-80,"cache":-70,"state":"applied","reason":null,"intel":true}}' ]
}

@test "state: no undervolt where its tool cannot answer" {
  stub nova-power-undervolt 'exit 1'
  [ "$(state .performance.undervolt)" = null ]
}

@test "state: no GPU mode where the GPU cannot be switched" {
  [ "$(state .performance.gpu)" = '""' ]
  stub nova-power-gpu 'echo "nova-power-gpu: this computer has no switchable discrete GPU" >&2; exit 1'
  [ "$(state .performance.gpu)" = '""' ]
}

@test "state: a charge limit that prints garbage reads as none" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  stub nova-battery-limit 'echo "not json"'
  [ "$(state .battery.limit.kind)" = '"none"' ]
  [ "$(state .battery.health)" = null ]
}

# jq -e goes by the last of several values: a check that took `5 {...}` for
# an object handed it on to --argjson, and the whole state failed. Every
# command whose JSON Settings takes, each printing two values.
@test "state: a command that prints more than one JSON value reads as none, and the rest is whole" {
  mkdir -p "$NOVA_POWER_SUPPLY/BAT0"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  local two='echo "5 {\"kind\":\"threshold\",\"displays\":[]}"'
  local tool
  for tool in nova-battery-limit nova-power-undervolt nova-bluetooth-le nova-monitor nova-input; do
    stub "$tool" "$two"
  done
  run nova-settings state
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.battery.limit.kind, .performance.undervolt, .bluetooth, .displays, .input]' <<<"$output")" = '["none",null,null,{"displays":[],"pending":null},{}]' ]
  [ "$(jq -c .battery.present <<<"$output")" = true ]
}

@test "state: the user's shell.json, and Nova's default when theirs is broken" {
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"idle":{"lock":600},"bar":{"transparent":false,"layout":{"left":[{"id":"nova.menu"}]}}}' >"$HOME/.config/nova/shell.json"
  # With the privacy indicator, which Nova's bar gained (Layout.js's ADDED).
  [ "$(state '[.lock.seconds, .bar.transparent, .bar.shown]')" = '[600,false,["nova.menu","nova.privacy"]]' ]
  echo '{broken' >"$HOME/.config/nova/shell.json"
  [ "$(state '[.lock.seconds, .bar.transparent]')" = '[300,true]' ]
}

@test "state: the night light's schedule and warmth as shell.json has them, or nothing set" {
  [ "$(state .nightlight)" = '{}' ]
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"nightlight":{"schedule":"hours","from":"21:00","to":"06:30","temperature":3400}}' >"$HOME/.config/nova/shell.json"
  [ "$(state .nightlight)" = '{"schedule":"hours","from":"21:00","to":"06:30","temperature":3400}' ]
  echo '{"version":1,"nightlight":"sunset"}' >"$HOME/.config/nova/shell.json"
  [ "$(state .nightlight)" = '{}' ]
}

@test "state: Do Not Disturb's hours as shell.json has them, or nothing set" {
  [ "$(state .doNotDisturb)" = '{}' ]
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"doNotDisturb":{"schedule":"hours","from":"22:00","to":"07:00"}}' >"$HOME/.config/nova/shell.json"
  [ "$(state .doNotDisturb)" = '{"schedule":"hours","from":"22:00","to":"07:00"}' ]
}

@test "state and idle: the settings the shell has, Nova's where the user's lack a version, Nova's bar where they lack one" {
  mkdir -p "$HOME/.config/nova"
  echo '{"idle":{"lock":60},"bar":{"transparent":false}}' >"$HOME/.config/nova/shell.json"
  [ "$(state '[.lock.seconds, .bar.transparent]')" = '[300,true]' ]
  [ "$(nova-idle-lock)" = "5 min" ]
  echo '{"version":1,"idle":{"lock":600}}' >"$HOME/.config/nova/shell.json"
  [ "$(state '[.lock.seconds, .bar.transparent, .bar.shown[0]]')" = '[600,true,"nova.menu"]' ]
  # The lock screen's times to dark: the user's, 0 (never) among them, and
  # Nova's where the user's lack one.
  echo '{"version":1,"idle":{"screenOffOnBattery":0}}' >"$HOME/.config/nova/shell.json"
  [ "$(state '[.lock.screenOff, .lock.screenOffOnBattery]')" = '[300,0]' ]
}

@test "state: the bar widgets that may be switched off, from their manifests; the rest are always on" {
  mkdir -p "$NOVA_PATH/shell/plugins/bar/widgets" "$NOVA_PATH/shell/plugins/screentime" "$NOVA_PATH/shell/plugins/settings"
  cp "$REPO_ROOT"/src/shell/plugins/bar/widgets/{Tray,Spacer,Microphone,ActiveWindow}.manifest.json "$NOVA_PATH/shell/plugins/bar/widgets/"
  cp "$REPO_ROOT/src/shell/plugins/screentime/manifest.json" "$NOVA_PATH/shell/plugins/screentime/"
  cp "$REPO_ROOT/src/shell/plugins/settings/manifest.json" "$NOVA_PATH/shell/plugins/settings/"
  [ "$(state '[.bar.widgets[].id]')" = '["nova.active-window","nova.microphone"]' ]
}

@test "state: Screen Time's widget is listed by its plain name, with the plugin it shows with" {
  mkdir -p "$NOVA_PATH/shell/plugins/screentime"
  cp "$REPO_ROOT"/src/shell/plugins/screentime/{manifest,Today.manifest}.json "$NOVA_PATH/shell/plugins/screentime/"
  [ "$(state '.bar.widgets')" = '[{"id":"nova.screentime-today","name":"Screen Time","shownWith":"nova.screentime","shownWithName":"Screen Time"}]' ]
}

@test "state: the CPU, Graphics and Memory readouts are listed, by plain names, for Settings' Menu Bar" {
  mkdir -p "$NOVA_PATH/shell/plugins/readouts"
  cp "$REPO_ROOT"/src/shell/plugins/readouts/{Cpu,Graphics,Memory}.manifest.json "$REPO_ROOT/src/shell/plugins/readouts/manifest.json" "$NOVA_PATH/shell/plugins/readouts/"
  [ "$(state '[.bar.widgets[].name]')" = '["CPU","Graphics","Memory"]' ]
  [ "$(state '[.bar.shown[] | select(. == "nova.cpu")] | length')" = 0 ]
}

@test "state: a widget switched off is not shown, and the tray icons hidden are listed" {
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"bar":{"layout":{"left":[{"id":"nova.menu"},{"id":"nova.media","off":true}],"right":[{"id":"nova.tray","hidden":["Telegram","nm-applet"],"names":{"Telegram":"Telegram Desktop","x":7}},{"id":"nova.weather","off":false}]}}}' >"$HOME/.config/nova/shell.json"
  [ "$(state .bar.shown)" = '["nova.menu","nova.privacy","nova.tray","nova.weather"]' ]
  [ "$(state .bar.hiddenTray)" = '["Telegram","nm-applet"]' ]
  [ "$(state .bar.hiddenTrayNames)" = '{"Telegram":"Telegram Desktop"}' ]
  echo '{"version":1,"bar":{"layout":{"right":["nova.tray"]}}}' >"$HOME/.config/nova/shell.json"
  [ "$(state .bar.hiddenTray)" = '[]' ]
  [ "$(state .bar.hiddenTrayNames)" = '{}' ]
}

@test "state: default apps list only what is installed, and screen time and fingerprint follow their commands" {
  stub foot
  stub google-chrome-stable
  stub fprintd-enroll
  stub busctl 'echo "ao 1 \"/net/reactivated/Fprint/Device/0\""'
  stub nova-screentime '[[ $1 == enabled ]]'
  stub nova-cmd-default-browser 'echo google-chrome.desktop'
  [ "$(state '[.apps.browsers, .apps.terminals, .apps.browser, .screenTime, .lock.fingerprint]')" = '[["chrome"],["foot"],"chrome",true,true]' ]
}

@test "state: the browsers installed are the ones to choose, Firefox among them" {
  stub firefox
  stub google-chrome-stable
  stub nova-cmd-default-browser 'echo firefox.desktop'
  [ "$(state '[.apps.browsers, .apps.browser]')" = '[["chrome","firefox"],"firefox"]' ]
}

# After an install that could not build Chrome, the installer's file says it
# comes by itself once online; the welcome does not offer it again.
@test "state: whether Chrome is on its way by itself, as the installer's file says" {
  [ "$(state '.apps.browserPending')" = false ]
  echo ada >"$NOVA_BROWSER_PENDING"
  [ "$(state '.apps.browserPending')" = true ]
}

# Settings kept its own copy of the browsers, editors and terminals to choose
# from, and it lacked Brave Origin, which nova-default-browser sets: the
# choices are the helpers' own lists now.
@test "state: the default apps to choose are the helpers' own lists, Brave Origin and Zed's zeditor among them" {
  stub brave-origin
  stub zeditor
  stub ghostty
  stub nova-cmd-default-browser 'echo brave-origin.desktop'
  [ "$(state '[.apps.browsers, .apps.browser, .apps.editors, .apps.terminals]')" = '[["brave-origin"],"brave-origin",["zed"],["ghostty"]]' ]
  # Every name a helper offers is one it sets, and nova-settings names no
  # app's program of its own.
  local helper name
  for helper in nova-default-browser nova-default-editor nova-default-terminal; do
    while IFS= read -r name; do
      [[ $(sed -n 's/^# nova:args=\[--installed | \(.*\)\]$/|\1|/p' "$REPO_ROOT/src/cli/bin/$helper") == *"|$name|"* ]]
    done < <(PATH=$SAFE_PATH "$SCRATCH/bin/$helper" --installed)
  done
  fails grep -qE 'google-chrome-stable|zen-browser|zeditor|alacritty|sublime_text' "$REPO_ROOT/src/cli/bin/nova-settings"
}

# Settings shows the editor nova-launch-editor opens: on a fresh install, with
# no code editor, Text Editor, which comes with Nova; a code editor once one
# is installed; the one chosen, where it is, and never one that is gone.
@test "state: the editor shown is the one that opens, Text Editor without another" {
  [ "$(state .apps.editor)" = '"nano"' ]
  mkdir -p "$HOME/.local/state/nova/defaults"
  echo helix >"$HOME/.local/state/nova/defaults/editor"
  [ "$(state .apps.editor)" = '"nano"' ]
  stub gnome-text-editor
  [ "$(state '[.apps.editor, .apps.editors]')" = '["gnome-text-editor",["gnome-text-editor"]]' ]
  stub code
  [ "$(state '[.apps.editor, .apps.editors]')" = '["code",["code","gnome-text-editor"]]' ]
  echo gnome-text-editor >"$HOME/.local/state/nova/defaults/editor"
  [ "$(state .apps.editor)" = '"gnome-text-editor"' ]
  # Settings has a name for each editor it can be shown, nano too.
  local name
  for name in nano $(sed -n 's/^# nova:args=\[--installed | \(.*\)\]$/\1/p' "$REPO_ROOT/src/cli/bin/nova-default-editor" | tr '|' ' '); do
    grep -qF "\"$name\": \"" "$REPO_ROOT/src/shell/plugins/settings/Panel.qml"
  done
}

@test "state: no fingerprint setup without a reader, or without fprintd" {
  stub fprintd-enroll
  stub busctl 'echo "ao 0"'
  [ "$(state .lock.fingerprint)" = false ]
  stub busctl 'exit 1'
  [ "$(state .lock.fingerprint)" = false ]
  rm "$SCRATCH/bin/fprintd-enroll"
  stub busctl 'echo "ao 1 \"/net/reactivated/Fprint/Device/0\""'
  [ "$(state .lock.fingerprint)" = false ]
}

@test "state: fprintd is asked once while the same USB devices are plugged in, and again when one comes" {
  stub fprintd-enroll
  stub busctl 'echo asked >>"$SCRATCH/busctl-calls"; echo "ao 1 \"/net/reactivated/Fprint/Device/0\""'
  mkdir -p "$NOVA_USB_PATH/1-1"
  echo 06cb >"$NOVA_USB_PATH/1-1/idVendor"
  echo 00f9 >"$NOVA_USB_PATH/1-1/idProduct"
  [ "$(state .lock.fingerprint)" = true ]
  [ "$(state .lock.fingerprint)" = true ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 1 ]
  touch -d '2 hours ago' "$XDG_RUNTIME_DIR/nova/fingerprint-reader"
  [ "$(state .lock.fingerprint)" = true ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 1 ]
  # A reader taken away: another device list, asked again.
  stub busctl 'echo asked >>"$SCRATCH/busctl-calls"; echo "ao 0"'
  rm -r "$NOVA_USB_PATH/1-1"
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 2 ]
  # None is kept for a minute: fprintd only just started may not have found
  # its reader yet.
  touch -d '2 minutes ago' "$XDG_RUNTIME_DIR/nova/fingerprint-reader"
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 3 ]
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 3 ]
  # No answer from fprintd is not kept.
  stub busctl 'echo asked >>"$SCRATCH/busctl-calls"; exit 1'
  mkdir -p "$NOVA_USB_PATH/1-2"
  echo 1d6b >"$NOVA_USB_PATH/1-2/idVendor"
  echo 0002 >"$NOVA_USB_PATH/1-2/idProduct"
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(state .lock.fingerprint)" = false ]
  [ "$(wc -l <"$SCRATCH/busctl-calls")" -eq 5 ]
}

@test "state: this computer, named the way its maker names it" {
  echo "ThinkPad P1 Gen 4i" >"$NOVA_DMI_PATH/product_version"
  echo 20Y4S0ER00 >"$NOVA_DMI_PATH/product_name"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  [ "$(state '[.about.model, .about.vendor]')" = '["ThinkPad P1 Gen 4i","LENOVO"]' ]
  echo "None" >"$NOVA_DMI_PATH/product_version"
  echo "Legion 5 15ACH6H" >"$NOVA_DMI_PATH/product_name"
  [ "$(state .about.model)" = '"Legion 5 15ACH6H"' ]
  # Another maker keeps a revision in product_version: not the name.
  echo Framework >"$NOVA_DMI_PATH/sys_vendor"
  echo A6 >"$NOVA_DMI_PATH/product_version"
  echo "Laptop 13 (AMD Ryzen 7040Series)" >"$NOVA_DMI_PATH/product_name"
  [ "$(state .about.model)" = '"Laptop 13 (AMD Ryzen 7040Series)"' ]
}

@test "state: About's processor, memory, name and release come from the stand-ins when they are given" {
  # tools/screenshots shows a computer of its own, never the one it runs on.
  mkdir -p "$SCRATCH/proc/sys/kernel"
  printf 'processor\t: 0\nmodel name\t: Example(R) Chip(TM) CPU @ 2.0GHz\n' >"$SCRATCH/proc/cpuinfo"
  printf 'MemTotal:       1024 kB\n' >"$SCRATCH/proc/meminfo"
  echo picture >"$SCRATCH/proc/sys/kernel/hostname"
  echo '# nova-release: v1.0.0-rc.9' >"$SCRATCH/repo"
  echo '# arch-date: 2026/11/01' >"$SCRATCH/mirrorlist"
  export NOVA_PROC=$SCRATCH/proc NOVA_REPOFILE=$SCRATCH/repo NOVA_MIRRORLIST=$SCRATCH/mirrorlist
  [ "$(state '[.about.cpu, .about.memory, .about.hostname, .about.release, .about.archDate]')" = \
    '["Example Chip",1048576,"picture","v1.0.0-rc.9","2026/11/01"]' ]
}

@test "state: a part that stumbles halfway still gives what it has, and the rest is whole" {
  stub df 'exit 1'
  echo "ThinkPad P1 Gen 4i" >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  [ "$(state .about.model)" = '"ThinkPad P1 Gen 4i"' ]
  [ "$(state .bar.transparent)" = true ]
}

@test "state: the radios, once each, switched off or not" {
  [ "$(state .radios)" = '[]' ]
  local i=0 type
  for type in wlan bluetooth bluetooth wwan; do
    mkdir -p "$NOVA_RFKILL_PATH/rfkill$i"
    echo "$type" >"$NOVA_RFKILL_PATH/rfkill$i/type"
    i=$((i + 1))
  done
  [ "$(state .radios)" = '["bluetooth","wlan","wwan"]' ]
}

@test "state: Firmware is offered only where fwupd is" {
  [ "$(state .updates.firmware)" = false ]
  stub fwupdmgr
  [ "$(state .updates.firmware)" = true ]
}

@test "state: Bluetooth LE as nova bluetooth le has it, or null where it cannot say" {
  [ "$(state .bluetooth)" = null ]
  stub nova-bluetooth-le '[[ $* == "--json" ]] && echo "{\"le\":false}"'
  [ "$(state .bluetooth)" = '{"le":false}' ]
}

@test "open: a known page goes to the shell, an unknown one is refused" {
  stub nova-shell 'echo "$*" >"$HOME/summoned"'
  nova-settings battery
  [ "$(<"$HOME/summoned")" = 'shell summon nova.settings {"page":"battery"}' ]
  nova-settings
  [ "$(<"$HOME/summoned")" = 'shell summon nova.settings {"page":""}' ]
  run nova-settings frobnicate
  [ "$status" -eq 2 ]
}

@test "idle lock: reads, sets in minutes, never, and refuses nonsense" {
  stub nova-shell
  [ "$(nova-idle-lock)" = "5 min" ]
  nova-idle-lock 10
  [ "$(jq .idle.lock "$HOME/.config/nova/shell.json")" = 600 ]
  [ "$(nova-idle-lock)" = "10 min" ]
  # Never locks, and so never turns the screen off, which goes by the lock.
  [ "$(nova-idle-lock never)" = "The computer no longer locks by itself, and the screen stays on until you lock it." ]
  [ "$(nova-idle-lock)" = never ]
  for bad in 0 721 abc -5 "1 2"; do
    run nova-idle-lock "$bad"
    [ "$status" -eq 2 ]
  done
  [ "$(jq -c .bar.layout.right "$HOME/.config/nova/shell.json" | jq length)" -gt 0 ]
}

@test "idle: an older shell.json with the screensaver's time in it is read without a word, that time ignored, and dropped at the next change" {
  stub nova-shell
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"idle":{"screensaver":120,"lock":600,"screenOff":240,"screenOffOnBattery":30}}' >"$HOME/.config/nova/shell.json"
  nova-settings state >"$SCRATCH/state" 2>"$SCRATCH/said"
  [ ! -s "$SCRATCH/said" ]
  [ "$(jq -c .lock "$SCRATCH/state")" = '{"seconds":600,"screenOff":240,"screenOffOnBattery":30,"fingerprint":false}' ]
  [ "$(nova-idle-lock 2>&1)" = "10 min" ]
  [ "$(nova-idle-screen-off 2>&1)" = $'plugged in  4 min\non battery  1 min' ]
  # A change drops it, and keeps the rest of the file as it is.
  nova-idle-lock 5 >/dev/null
  [ "$(jq -c .idle "$HOME/.config/nova/shell.json")" = '{"lock":300,"screenOff":240,"screenOffOnBattery":30}' ]
}

# How long the screen stays on under the lock, by the power source.
@test "idle screen-off: Nova's times, five minutes plugged in and one on battery, a user's shell.json without them too" {
  [ "$(nova-idle-screen-off)" = $'plugged in  5 min\non battery  1 min' ]
  mkdir -p "$HOME/.config/nova"
  echo '{"version":1,"idle":{"lock":600}}' >"$HOME/.config/nova/shell.json"
  [ "$(nova-idle-screen-off)" = $'plugged in  5 min\non battery  1 min' ]
}

@test "idle screen-off: each power source's time set alone, said back, and the shell told" {
  stub nova-shell 'echo "$*" >>"$HOME/shell-calls"'
  [ "$(nova-idle-screen-off battery 2)" = "On battery, the screen turns off 2 min after the last key under the lock." ]
  [ "$(jq -c '[.idle.screenOff, .idle.screenOffOnBattery]' "$HOME/.config/nova/shell.json")" = '[300,120]' ]
  grep -qx -- '-q shell reloadConfig' "$HOME/shell-calls"
  [ "$(nova-idle-screen-off plugged-in never)" = "Plugged in, the screen stays on under the lock." ]
  [ "$(jq -c '[.idle.screenOff, .idle.screenOffOnBattery, .idle.lock]' "$HOME/.config/nova/shell.json")" = '[0,120,300]' ]
  [ "$(nova-idle-screen-off)" = $'plugged in  never\non battery  2 min' ]
  [ "$(state '[.lock.screenOff, .lock.screenOffOnBattery]')" = '[0,120]' ]
  nova-idle-screen-off plugged-in 10
  [ "$(nova-idle-screen-off)" = $'plugged in  10 min\non battery  2 min' ]
}

@test "idle screen-off: anything else is refused, and nothing is written" {
  stub nova-shell
  for wrong in "battery" "battery 0" "battery 721" "battery 1.5" "battery abc" "plugged-in 0" "plugged-in 721" \
    "plugged-in abc" "plugged-in -5" "battery 1000" "ac 5" "plugged-in five" "5" "battery 5 6"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run nova-idle-screen-off $wrong
    [ "$status" -eq 2 ]
    [[ $output == "Usage: nova idle screen-off"* ]]
  done
  [ ! -e "$HOME/.config/nova/shell.json" ]
}

@test "idle screen-off: a minute and twelve hours are the ends taken" {
  stub nova-shell
  nova-idle-screen-off battery 1
  nova-idle-screen-off plugged-in 720
  [ "$(jq -c '[.idle.screenOff, .idle.screenOffOnBattery]' "$HOME/.config/nova/shell.json")" = '[43200,60]' ]
  [ "$(nova-idle-screen-off)" = $'plugged in  720 min\non battery  1 min' ]
}
