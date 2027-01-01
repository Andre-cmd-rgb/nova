#!/usr/bin/env bats

# nova report: one file that can be shown to anyone.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin
  export HOME=$SCRATCH/home NOVA_SYS=$SCRATCH/sys PATH="$BIN:$REPO_ROOT/src/cli/bin:$PATH"
  mkdir -p "$BIN" "$HOME/Downloads" "$HOME/.config/nova/hypr"
  for name in nova-version nova-doctor pacman nmcli bluetoothctl hyprctl coredumpctl; do stub "$name" ''; done
  stub id '[[ $* == -un ]] && echo adalove'
  stub getent "echo 'adalove:x:1000:1000:Ada Lovelace,,,:/home/adalove:/bin/bash'"
  stub uname 'echo ada-laptop'
  stub journalctl '[[ $* != *nova-shell* ]] || cat "$SCRATCH/journal"'
  : >"$SCRATCH/journal"
}

teardown() { teardown_scratch; }

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

report() { "$REPO_ROOT/src/doctor/nova-report" "$@"; }

# A line of the journal as the report has it.
masked() { # line
  echo "$1" >"$SCRATCH/journal"
  rm -f "$SCRATCH/report.txt"
  report "$SCRATCH/report.txt" >/dev/null
  sed -n '/^== Nova since the login/,/^== Warnings since/p' "$SCRATCH/report.txt" | sed '1,2d; $d' | sed '/^$/d'
}

expect() { # line what-it-becomes
  local got
  got=$(masked "$1")
  [[ $got == "$2" ]] || { printf 'not %s\nbut %s\n' "$2" "$got"; return 1; }
}

@test "a file in Downloads, its path printed, which only its owner can read" {
  run report
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "$HOME/Downloads/nova-report-"*.txt ]]
  [ "$(stat -c %a "${lines[0]}")" = 600 ]
  # The next one does not take its place.
  run report
  [ "$(ls "$HOME/Downloads" | wc -l)" -eq 2 ]
}

@test "a file named by the person, and none of theirs written over" {
  run report "$SCRATCH/mine.txt"
  [ "$output" = "$SCRATCH/mine.txt" ]
  echo precious >"$SCRATCH/mine.txt"
  run report "$SCRATCH/mine.txt"
  [ "$status" -eq 1 ]
  [ "$(cat "$SCRATCH/mine.txt")" = precious ]
}

@test "what it has: versions, the computer, the findings, the settings and the logs" {
  stub nova-version 'echo "Nova 2.1.0"'
  stub nova-doctor 'echo "The disk is almost full"; exit 1'
  stub pacman 'echo "hyprland 0.57.2-1"; echo "secret-app 1-1"'
  write_file "$NOVA_SYS/class/dmi/id/product_name" $'ThinkPad P1\n'
  write_file "$NOVA_SYS/class/dmi/id/product_serial" $'PF0SERIAL\n'
  write_file "$NOVA_SYS/bus/pci/devices/0000:01:00.0/class" $'0x030000\n'
  echo 0x10de >"$NOVA_SYS/bus/pci/devices/0000:01:00.0/vendor"
  echo 0x28a0 >"$NOVA_SYS/bus/pci/devices/0000:01:00.0/device"
  echo '{"bar":{"height":30},"weather":{"place":"Sometown","latitude":1.5}}' >"$HOME/.config/nova/shell.json"
  printf -- '-- a note to self\nbind("SUPER", "K")\n' >"$HOME/.config/nova/hypr/bindings.lua"
  echo 'nova-shell: started' >"$SCRATCH/journal"
  report "$SCRATCH/report.txt"
  local text
  text=$(cat "$SCRATCH/report.txt")
  [[ $text == *"Nova 2.1.0"* ]]
  [[ $text == *"hyprland 0.57.2-1"* ]]
  [[ $text == *"ThinkPad P1"* ]]
  [[ $text == *"Graphics: 0x10de:0x28a0, driver none"* ]]
  [[ $text == *"The disk is almost full"* ]]
  [[ $text == *'"height": 30'* ]]
  [[ $text == *'bind("SUPER", "K")'* ]]
  [[ $text == *"nova-shell: started"* ]]
  [[ $text != *secret-app* ]]
  [[ $text != *PF0SERIAL* ]]
  [[ $text != *Sometown* ]]
  [[ $text != *1.5* ]]
  [[ $text != *"note to self"* ]]
}

@test "the names of the person, the account and the computer" {
  expect "adalove on ada-laptop: Ada Lovelace, ada's file" "<user> on <computer>: <name>, <name>'s file"
  # Part of another word is none.
  expect "radar and Canada are fine" "radar and Canada are fine"
}

@test "the computer by its short name and its nice one, and everybody with an account" {
  stub uname 'echo ada-laptop.home.example'
  stub hostnamectl '[[ $* == --pretty ]] && echo "Lovelace Station"'
  stub getent "printf 'root:x:0:0:Super Root:/root:/bin/bash\nadalove:x:1000:1000:Ada Lovelace,,,:/home/adalove:/bin/bash\nli:x:1001:1001:Byron Li:/home/li:/bin/bash\n'"
  expect "ada-laptop, Lovelace Station, li and byron, /home/somebody/x" "<computer>, <computer>, <user> and <name>, /home/<user>/x"
}

@test "the names of files and drives, but not Nova's own paths" {
  expect "cannot open $HOME/Pictures/Anna and Tom.jpg: no such file" "cannot open ~/<file>: no such file"
  expect "'$HOME/Divorce papers/a.pdf' file://$HOME/Music/x%20y.ogg" "'~/<file>' file://~/<file>"
  expect "$HOME/.config/nova/shell.json $HOME/.local/state/nova/current/theme" "~/.config/nova/shell.json ~/.local/state/nova/current/theme"
  expect "$HOME/.config/nova/backgrounds/anna.jpg" "~/.config/nova/backgrounds/<file>"
  expect "mounted at /run/media/adalove/ANNA-USB, /mnt/Anna/backup" "mounted at /run/media/<drive>, /mnt/<drive>"
  expect "file:///usr/share/nova/shell/plugins/media/Bar.qml:98" "file:///usr/share/nova/shell/plugins/media/Bar.qml:98"
}

@test "servers, and the keys to them" {
  expect "eDP-1: 2880x1800@120.00 at 0x0" "eDP-1: 2880x1800@120.00 at 0x0"
  expect "GET https://cloud.lovelace.example/dav/ada?key=abc failed" "GET <url> failed"
  expect "see https://github.com/Andre-cmd-rgb/nova/issues" "see https://github.com/Andre-cmd-rgb/nova/issues"
  expect "printer.lan and nas.local, ssh ada@nas" "<host> and <host>, ssh <email>"
  expect 'hl.env("OPENAI_API_KEY", "abc123def")' 'hl.env("OPENAI_API_KEY", "<secret>")'
  expect "password=hunter2, Authorization: Bearer abc.def" "password=<secret>, Authorization: Bearer <secret>"
  expect "using ghp_0123456789abcdefABCDEF0123" "using <secret>"
  expect "org.freedesktop.secrets is running" "org.freedesktop.secrets is running"
}

@test "a monitor's serial number, in its rule too" {
  stub hyprctl '[[ $* == *-j* ]] && echo "[{\"serial\":\"7XK2F33\"}]"'
  write_file "$HOME/.config/nova/hypr/monitors.lua" $'hl.monitor({ output = "desc:Dell Inc. DELL U2720Q 7XK2F33" })\nhl.monitor({ output = "desc:LG Electronics LG HDR 4K 0x0004A1B2", scale = 2 })\n'
  report "$SCRATCH/report.txt"
  grep -qxF 'hl.monitor({ output = "desc:Dell Inc. DELL U2720Q <serial>" })' "$SCRATCH/report.txt"
  grep -qxF 'hl.monitor({ output = "desc:LG Electronics LG HDR 4K <serial>", scale = 2 })' "$SCRATCH/report.txt"
}

@test "the networks and devices known here" {
  stub nmcli '[[ $* == *connection* ]] && printf "Ada'"'"'s (5 GHz)\\nlo\\n"; [[ $* == "-e no "*SSID* ]] && echo "Cafe:Blue"; exit 0'
  stub bluetoothctl 'echo "Device AA:BB:CC:DD:EE:FF Lovelace Buds"'
  expect "joined Ada's (5 GHz), saw Cafe:Blue" "joined <network>, saw <network>"
  expect "lovelace buds are on; ssid=Elsewhere" "<device> are on; ssid=<network>"
  # NetworkManager's words, of a network since forgotten.
  expect "Config: added 'ssid' value 'Old Home'; connection 'Old Home' has security" "Config: added 'ssid' value '<network>'; connection '<network>' has security"
}

@test "a network saved under another name than its own" {
  stub nmcli 'case "$*" in
    *"NAME connection"*) echo "Work" ;;
    *"UUID connection"*) echo "0a1b2c3d-1111-2222-3333-0123456789ab" ;;
    *"802-11-wireless.ssid connection show 0a1b2c3d-1111-2222-3333-0123456789ab"*) echo "Lovelace Fiber" ;;
  esac'
  expect "no secrets for Lovelace Fiber (Work)" "no secrets for <network> (<network>)"
}

@test "addresses, ids and serial numbers, but not versions and times" {
  expect "from 192.168.1.20 and fe80::1a2b:3c4d to 2001:db8:1:2:3:4:5:6" "from <ip> and <ip> to <ip>"
  expect "aa:bb:cc:dd:ee:ff dev_AA_BB_CC_DD_EE_FF wlx001122334455" "<mac> dev_<mac> wlx<mac>"
  expect "mail ada.b@mail.example.org, serial: XY12345" "mail <email>, serial: <serial>"
  expect "to ada.b@lovelace.family and b@web.info" "to <email> and <email>"
  expect "ID_SERIAL_SHORT=S4EVNX0M iSerial: 99AB SerialNumber: 4C53" "ID_SERIAL_SHORT=<serial> iSerial: <serial> SerialNumber: <serial>"
  expect "/dev/disk/by-id/nvme-Samsung_980_S5GXNX0T dev-disk-by\\x2did-ata\\x2dWD_X1.device" "/dev/disk/by-id/<id> dev-disk-by\\x2did-<id>"
  expect "dev-disk-by\\x2duuid-0a1b2c3d\\x2d1111\\x2d2222\\x2d3333\\x2d0123456789ab.swap" "dev-disk-by\\x2duuid-<id>"
  expect "latitude: 45.46, longitude: 9.19" "latitude: <place>, longitude: <place>"
  expect "disk 0a1b2c3d-1111-2222-3333-0123456789ab boot 0123456789abcdef0123456789abcdef" "disk <id> boot <id>"
  expect "2026-12-31T12:34:56+01:00 quickshell 0.3.1 Qt 6.11.0 app@1000.service, app-foot@autostart.service" "2026-12-31T12:34:56+01:00 quickshell 0.3.1 Qt 6.11.0 app@1000.service, app-foot@autostart.service"
}
