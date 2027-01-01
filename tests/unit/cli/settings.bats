#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$SCRATCH/run"
  export NOVA_PATH="$SCRATCH/share" NOVA_POWER_SUPPLY="$SCRATCH/power_supply" NOVA_DMI_PATH="$SCRATCH/dmi"
  export NOVA_RFKILL_PATH="$SCRATCH/rfkill" NOVA_PROC="$SCRATCH/proc" NOVA_OS_RELEASE="$SCRATCH/os-release"
  export NOVA_PACMAN_LOG="$SCRATCH/pacman.log"
  mkdir -p "$HOME/.config/nova" "$XDG_RUNTIME_DIR" "$NOVA_PATH/default" "$NOVA_PATH/shell/plugins/settings" "$NOVA_POWER_SUPPLY" \
    "$NOVA_DMI_PATH" "$NOVA_PROC/sys/kernel" "$SCRATCH/bin" "$SCRATCH/sys"
  printf 'model name\t: Example(R) Chip(TM) CPU @ 2.0GHz\nmodel name\t: Example(R) Chip(TM) CPU @ 2.0GHz\n' >"$NOVA_PROC/cpuinfo"
  printf 'MemTotal:       1024 kB\n' >"$NOVA_PROC/meminfo"
  echo sundial >"$NOVA_PROC/sys/kernel/hostname"
  printf 'NAME="CachyOS Linux"\nPRETTY_NAME="CachyOS"\n' >"$NOVA_OS_RELEASE"
  : >"$NOVA_PACMAN_LOG"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/"
  cp "$REPO_ROOT/src/shell/plugins/settings/pages.json" "$NOVA_PATH/shell/plugins/settings/"
  echo '[]' >"$NOVA_PATH/shell/plugins/index.json"
  # Only the tools the commands need, so that nothing this computer has
  # (browsers, a real nova) is in the answers.
  local tool
  for tool in bash cat jq sed awk grep df find uname sort head tail cut tr mkdir mv mktemp dirname readlink rm env timeout; do
    ln -s "$(command -v "$tool")" "$SCRATCH/sys/$tool"
  done
  for tool in nova-settings nova-idle-lock nova-idle-screen-off nova-shell-config nova-hw-battery nova-hyprland-toggle-enabled \
    nova-default-browser nova-default-editor nova-default-terminal; do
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

state() { # <section> <jq program on it>
  nova-settings state "$1" | jq -c ".$1 | $2"
}

why() { nova-settings state "$1" | jq -r ".failed.$1"; }

config() { echo "$1" >"$HOME/.config/nova/shell.json"; }

battery() { # <name> [<file> <value>]...
  local folder=$NOVA_POWER_SUPPLY/$1
  shift
  mkdir -p "$folder"
  echo Battery >"$folder/type"
  while (($#)); do
    echo "$2" >"$folder/$1"
    shift 2
  done
}

# ---- the answer

@test "state: every section answers with no helper there, and says what it could not read" {
  run nova-settings state
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.appearance.theme, .appearance.fonts, .appearance.textSize, .displays, .bar.transparent, .lock.seconds]' <<<"$output")" = '["",[],12,null,true,300]' ]
  [ "$(jq -r '.failed.displays' <<<"$output")" = "the displays: nova-monitor is not installed" ]
  [[ $(jq -r '.failed.appearance' <<<"$output") == *"the fonts: nova-font-list is not installed"* ]]
  [ "$(jq -c '[.failed.bar, .failed.lock, .failed.has]' <<<"$output")" = '[null,null,null]' ]
}

@test "state <section>...: those alone; one it has not is refused" {
  [ "$(nova-settings state lock bar | jq -c 'keys')" = '["bar","failed","lock"]' ]
  run nova-settings state bar wallpaper
  [ "$status" -eq 2 ]
  [[ $output == *"no section 'wallpaper' of the state; the sections are: has appearance "* ]]
}

@test "state: every section a page names is one" {
  local sections
  sections=$(jq -r 'map(.sections[]) | unique | .[]' "$NOVA_PATH/shell/plugins/settings/pages.json")
  # shellcheck disable=SC2086 # a word each
  nova-settings state $sections >/dev/null
}

@test "state: a command that fails is said, with its own words, and takes nothing else away" {
  stub nova-font-list 'echo "nova-font-list: fontconfig is broken" >&2; exit 1'
  stub nova-font-current 'echo Hack'
  [ "$(state appearance .font)" = '"Hack"' ]
  [[ $(why appearance) == *"the fonts: fontconfig is broken"* ]]
}

@test "state: a command that prints no JSON, or more than one value, is no answer, and the rest is whole" {
  stub nova-monitor 'echo "not json"'
  stub nova-input 'echo "5 {}"'
  run nova-settings state displays input bar
  [ "$(jq -c '[.displays, .input, .bar.transparent]' <<<"$output")" = '[null,null,true]' ]
  [ "$(jq -c '[.failed.displays, .failed.input]' <<<"$output")" = '["it gave no answer","it gave no answer"]' ]
}

@test "state: a command that hangs is given up" {
  export NOVA_SETTINGS_PATIENCE=0.2
  stub nova-monitor 'exec sleep 30'
  ln -s "$(command -v sleep)" "$SCRATCH/sys/sleep"
  [ "$(why displays)" = "the displays: nova-monitor took too long" ]
}

@test "state: displays, keyboard, time, locale and Bluetooth are their commands' own answers" {
  stub nova-monitor '[[ $* == "list --json" ]] && echo "{\"displays\":[{\"name\":\"eDP-1\"}]}"'
  stub nova-input '[[ $* == --json ]] && echo "{\"layouts\":[\"us\"]}"'
  stub nova-time '[[ $* == --json ]] && echo "{\"zone\":\"Europe/Rome\"}"'
  stub nova-locale '[[ $* == --json ]] && echo "{\"language\":\"it\"}"'
  stub nova-bluetooth-le '[[ $* == --json ]] && echo "{\"le\":false}"'
  [ "$(nova-settings state displays input time locale bluetooth | jq -c '[.displays.displays[0].name, .input.layouts, .time.zone, .locale.language, .bluetooth.le, .failed]')" = \
    '["eDP-1",["us"],"Europe/Rome","it",false,{}]' ]
}

@test "state: what this computer has" {
  [ "$(state has .)" = '{"wifi":false,"bluetooth":false,"battery":false,"firmware":false}' ]
  mkdir -p "$NOVA_RFKILL_PATH/rfkill0" "$NOVA_RFKILL_PATH/rfkill1"
  echo wlan >"$NOVA_RFKILL_PATH/rfkill0/type"
  echo bluetooth >"$NOVA_RFKILL_PATH/rfkill1/type"
  stub fwupdmgr
  battery BAT0
  [ "$(state has .)" = '{"wifi":true,"bluetooth":true,"battery":true,"firmware":true}' ]
  [ "$(state radios .)" = '["bluetooth","wlan"]' ]
}

# ---- the look

@test "state: the themes with their colors, and the one in use" {
  stub nova-theme 'case "$*" in
    "list --colors") printf "white\t#ffffff\t#000000\t#6e6e6e\nnord\t#2e3440\t#d8dee9\t#88c0d0\n" ;;
    current) echo white ;;
    "bg list") printf "/a.svg\n/b.jpg\n" ;;
    "bg current") echo /a.svg ;;
    *) echo "nova-theme: the theme in use is not adaptive" >&2; exit 1 ;;
  esac'
  [ "$(state appearance '[.theme, .adaptive, .background, .backgrounds]')" = '["white","","/a.svg",2]' ]
  [ "$(state appearance '.themes[1]')" = '{"name":"nord","background":"#2e3440","foreground":"#d8dee9","accent":"#88c0d0"}' ]
  # A theme that is not adaptive is no failure.
  [[ $(why appearance) != *adaptive* ]]
}

@test "state: window borders and gaps are on until their Hyprland toggles take them away" {
  ln -s "$REPO_ROOT/data/hypr" "$NOVA_PATH/default/hypr"
  stub hyprctl
  toggle() { PATH=$SCRATCH/bin:/usr/bin "$REPO_ROOT/src/cli/bin/nova-hyprland-toggle" "$@"; }
  [ "$(state appearance '[.windowBorders, .windowGaps]')" = '[true,true]' ]
  toggle window-no-borders on
  [ "$(state appearance '[.windowBorders, .windowGaps]')" = '[false,true]' ]
  toggle window-no-gaps on
  toggle window-no-borders off
  [ "$(state appearance '[.windowBorders, .windowGaps]')" = '[true,false]' ]
}

@test "state: less motion is a choice where Hyprland's toggle for it is" {
  [ "$(state appearance .reduceMotion)" = null ]
  mkdir -p "$NOVA_PATH/default/hypr/toggles"
  touch "$NOVA_PATH/default/hypr/toggles/reduce-motion.lua"
  [ "$(state appearance .reduceMotion)" = false ]
  mkdir -p "$HOME/.local/state/nova/toggles/hypr"
  touch "$HOME/.local/state/nova/toggles/hypr/reduce-motion.lua"
  [ "$(state appearance .reduceMotion)" = true ]
}

# ---- the battery

@test "state: the battery's health, cycles, charge limit, lid and power button" {
  battery BAT0 energy_full 81000000 energy_full_design 100000000 cycle_count 586
  # A mouse's is not the computer's.
  battery hidpp_battery_0 scope Device cycle_count 9
  stub nova-battery-limit 'echo "{\"kind\":\"threshold\",\"limit\":80,\"on\":true}"'
  stub nova-battery '[[ $* == "empty --json" ]] && echo "{\"percent\":11}"'
  stub nova-power-lid 'echo lock'
  stub nova-power-button 'echo sleep'
  stub nova-power-hibernate 'echo 4h'
  [ "$(nova-settings state battery | jq -c '[.battery, .failed]')" = \
    '[{"present":true,"health":81,"cycles":[586],"limit":{"kind":"threshold","limit":80,"on":true},"empty":{"percent":11},"lid":"lock","powerButton":"sleep","hibernate":"4h"},{}]' ]
}

@test "state: two batteries' health together, and each one's cycles" {
  battery BAT0 energy_full 20000000 energy_full_design 24000000 cycle_count 312
  battery BAT1 energy_full 45600000 energy_full_design 57000000 cycle_count 120
  [ "$(state battery '[.health, .cycles]')" = '[80,[312,120]]' ]
  # One that counts charge, alone.
  rm -r "$NOVA_POWER_SUPPLY"/BAT*
  battery CMB0 charge_full 4000000 charge_full_design 5000000
  [ "$(state battery '[.health, .cycles]')" = '[80,[]]' ]
}

@test "state: a computer that cannot hibernate has no such choice, and none without a battery has a lid's" {
  battery BAT0
  stub nova-power-hibernate 'echo "nova-power-hibernate: this computer cannot hibernate" >&2; exit 1'
  [ "$(state battery '[.health, .hibernate]')" = '[null,""]' ]
  [[ $(why battery) != *hibernate* ]]
  rm -r "$NOVA_POWER_SUPPLY/BAT0"
  stub nova-power-button 'echo menu'
  [ "$(nova-settings state battery | jq -c '[.battery.present, .battery.powerButton, .battery.lid, .failed]')" = '[false,"menu","",{}]' ]
}

# ---- the shell's settings

@test "state: the user's shell.json, and Nova's where theirs is broken or says nothing" {
  config '{"version":1,"idle":{"lock":600,"screenOffOnBattery":0},"bar":{"transparent":false,"layout":{"left":[{"id":"nova.menu"}]}}}'
  [ "$(state lock '[.seconds, .screenOff, .screenOffOnBattery]')" = '[600,300,0]' ]
  [ "$(state bar '[.transparent, .shown[0]]')" = '[false,"nova.menu"]' ]
  config '{broken'
  [ "$(state lock .seconds)" = 300 ]
  [ "$(state bar .transparent)" = true ]
}

@test "state: the night light's and Do Not Disturb's schedules, or nothing set" {
  [ "$(nova-settings state nightlight doNotDisturb | jq -c '[.nightlight, .doNotDisturb]')" = '[{},{}]' ]
  config '{"version":1,"nightlight":{"schedule":"hours","from":"21:00"},"doNotDisturb":"no"}'
  [ "$(nova-settings state nightlight doNotDisturb | jq -c '[.nightlight, .doNotDisturb]')" = '[{"schedule":"hours","from":"21:00"},{}]' ]
}

@test "state: the bar clock's format, on the bar before off it, and its hours where the format has none" {
  [ "$(state clock .format)" = '"dddd HH:mm"' ]
  config '{"version":1,"bar":{"layout":{"left":[{"id":"nova.clock","format":"d MMMM","hours":12,"off":true}]}}}'
  [ "$(state clock '[.format, .hours]')" = '["d MMMM",12]' ]
  [ "$(state bar '.shown | index("nova.clock")')" = null ]
  config '{"version":1,"bar":{"layout":{"left":[{"id":"nova.clock","format":"HH","off":true}],"right":["nova.clock"]}}}'
  [ "$(state clock '[.format, .hours]')" = '["",24]' ]
}

@test "state: the widgets with a switch, by name, from the plugins' index" {
  (cd "$REPO_ROOT" && tools/plugin-index src/shell/plugins) >"$NOVA_PATH/shell/plugins/index.json"
  [ "$(state bar '[.widgets[].name] | [index("CPU") != null, index("Memory") != null, . == sort_by(ascii_downcase)]')" = '[true,true,true]' ]
  # The tray and the menu are always on the bar.
  [ "$(state bar '[.widgets[].id] | index("nova.tray", "nova.menu")')" = $'null\nnull' ]
}

@test "state: a widget switched off is not shown, and the tray icons hidden are listed" {
  config '{"version":1,"bar":{"layout":{"left":[{"id":"nova.media","off":true}],"right":[{"id":"nova.tray","hidden":["Telegram"],"names":{"Telegram":"Telegram Desktop","x":7}},"nova.weather"]}}}'
  [ "$(state bar '.shown | [index("nova.media"), index("nova.weather") != null]')" = '[null,true]' ]
  [ "$(state bar '[.hiddenTray, .hiddenTrayNames]')" = '[["Telegram"],{"Telegram":"Telegram Desktop"}]' ]
  config '{"version":1,"bar":{"layout":{"right":["nova.tray"]}}}'
  [ "$(state bar '[.hiddenTray, .hiddenTrayNames]')" = '[[],{}]' ]
}

# ---- the lock, the apps, this computer

@test "state: fingerprints where fprintd has a reader, asked until it says yes, and then once a boot" {
  [ "$(state lock .fingerprint)" = false ]
  stub fprintd-enroll
  stub busctl 'echo asked >>"$HOME/asked"; echo "ao 0"'
  [ "$(state lock .fingerprint)" = false ]
  stub busctl 'echo asked >>"$HOME/asked"; echo "ao 1 \"/net/reactivated/Fprint/Device/0\""'
  [ "$(state lock .fingerprint)" = true ]
  [ "$(state lock .fingerprint)" = true ]
  [ "$(wc -l <"$HOME/asked")" -eq 2 ]
}

@test "state: the default apps, and the installed ones to choose from" {
  stub firefox
  stub zeditor
  stub foot
  stub nova-cmd-default-browser 'echo firefox.desktop'
  [ "$(state apps '[.browser, .browsers, .editor, .editors, .terminals]')" = '["firefox",["firefox"],"zeditor",["zed"],["foot"]]' ]
}

@test "state: this computer, named the way its maker names it" {
  name() { # <vendor> <name> <version>
    echo "$1" >"$NOVA_DMI_PATH/sys_vendor"
    echo "$2" >"$NOVA_DMI_PATH/product_name"
    echo "$3" >"$NOVA_DMI_PATH/product_version"
    state about .computer
  }
  [ "$(name LENOVO 20Y4S0ER00 "ThinkPad P1 Gen 4i")" = '"Lenovo ThinkPad P1 Gen 4i"' ]
  [ "$(name Framework "Laptop 13 (AMD Ryzen 7040Series)" A6)" = '"Framework Laptop 13 (AMD Ryzen 7040Series)"' ]
  [ "$(name HP "HP EliteBook 840 G8" "")" = '"HP EliteBook 840 G8"' ]
  [ "$(name "Dell Inc." "XPS 13 9310" "")" = '"Dell XPS 13 9310"' ]
  [ "$(name "ASUSTeK COMPUTER INC." "ROG Zephyrus G14" "1.0")" = '"ASUS ROG Zephyrus G14"' ]
  # One put together at home.
  echo "Gigabyte Technology Co., Ltd." >"$NOVA_DMI_PATH/board_vendor"
  echo "B650 AORUS ELITE" >"$NOVA_DMI_PATH/board_name"
  [ "$(name "To Be Filled By O.E.M." "To Be Filled By O.E.M." "")" = '"Gigabyte B650 AORUS ELITE"' ]
}

@test "state: About's versions, processor, graphics and memory" {
  stub pacman '[[ $1 == -Q ]] && printf "nova 2.0.0rc.1-1\nhyprland 1:0.57.2-3.1\n"; exit 1'
  stub lspci 'cat <<LIST
00:02.0 "VGA compatible controller" "Intel Corporation" "TigerLake-H GT1 [UHD Graphics]" -r01 "Lenovo" "Device 22e4"
01:00.0 "3D controller" "NVIDIA Corporation" "TU117GLM [T1200 Laptop GPU]" -ra1 "Lenovo" "Device 22e4"
03:00.0 "VGA compatible controller" "Advanced Micro Devices, Inc. [AMD/ATI]" "Phoenix1 [Radeon 780M]" -rdd "Lenovo" "Device 50d0"
00:1f.3 "Audio device" "Intel Corporation" "Tiger Lake-H HD Audio Controller" -r11 "Lenovo" "Device 22e4"
LIST'
  cat >"$NOVA_PACMAN_LOG" <<'LOG'
[2026-11-01T10:00:00+0100] [PACMAN] starting full system upgrade
[2026-12-30T10:00:00+0100] [PACMAN] starting full system upgrade
[2026-12-31T10:00:00+0100] [ALPM] installed foot (1.0-1)
LOG
  [ "$(state about '[.version, .packages, .system, .updated]')" = '["2.0.0rc.1",{"hyprland":"0.57.2"},"CachyOS","2026-12-30"]' ]
  [ "$(state about '[.cpu, .memory, .hostname]')" = '["Example Chip",1048576,"sundial"]' ]
  [ "$(state about .gpu)" = '["Intel UHD Graphics","NVIDIA T1200 Laptop GPU","AMD Radeon 780M"]' ]
}

# ---- opening

@test "open: a page goes to the shell, an unknown one is refused, naming those there are" {
  stub nova-shell 'echo "$*" >"$HOME/summoned"'
  nova-settings battery
  [ "$(<"$HOME/summoned")" = 'shell summon nova.settings {"page":"battery"}' ]
  nova-settings
  [ "$(<"$HOME/summoned")" = 'shell summon nova.settings {"page":""}' ]
  run nova-settings frobnicate
  [ "$status" -eq 2 ]
  [[ $output == *"the pages are: wifi bluetooth "* ]]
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
  [ "$(state lock '[.screenOff, .screenOffOnBattery]')" = '[0,120]' ]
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
