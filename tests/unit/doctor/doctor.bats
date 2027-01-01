#!/usr/bin/env bats

# nova doctor on a made-up computer: silent where all is well, and each thing
# that can be wrong found, in words, with the command that puts it right.

load ../test_helper

setup() {
  setup_scratch
  BIN=$SCRATCH/bin
  export HOME=$SCRATCH/home NOVA_USR=$SCRATCH/usr NOVA_DEV=$SCRATCH/dev NOVA_PATH=$SCRATCH/share
  export HYPRLAND_INSTANCE_SIGNATURE=test NO_COLOR=1 WAYLAND_DISPLAY=test PATH="$BIN:$REPO_ROOT/src/cli/bin:$PATH"
  LOG=$XDG_RUNTIME_DIR/hypr/test/hyprland.log CONFIG=$HOME/.config/nova THEME=$HOME/.local/state/nova/current/theme
  mkdir -p "$BIN" "$CONFIG/hypr" "$SCRATCH/db"
  write_file "$NOVA_DEV/dri/renderD128"
  write_file "$LOG" 'Renderer: AMD Radeon 780M'
  write_file "$NOVA_PATH/templates/kitty.conf.tpl"
  write_file "$THEME/colors.toml" x
  write_file "$THEME/kitty.conf" x
  write_file "$NOVA_USR/share/xdg-desktop-portal/nova-portals.conf" $'[preferred]\ndefault=hyprland;gtk\norg.freedesktop.impl.portal.Secret=gnome-keyring;kwallet\n'
  for portal in hyprland gtk gnome-keyring; do write_file "$NOVA_USR/share/xdg-desktop-portal/portals/$portal.portal"; done
  # All is well.
  for name in nova nova-shell quickshell; do stub "$name" ''; done
  for name in systemd-detect-virt nova-update-restart-needed nova-session-pgrep nova-home pgrep; do stub "$name" 'exit 1'; done
  stub Hyprland 'echo "Hyprland 0.57.2"'
  stub systemctl '[[ $* != *list-units* ]]'
  stub busctl 'printf "PID=5\nComm=quickshell\nUserUnit=app.service\n"'
  stub hyprctl 'echo "[\"\"]"'
  stub df 'echo "Avail 1B-blocks Mounted"; echo "90000000000 100000000000 /"'
  stub pacman-conf "[[ \$1 == DBPath ]] && echo $SCRATCH/db/ || echo $SCRATCH/cache/"
}

teardown() {
  [[ -z ${PROGRAM:-} ]] || kill "$PROGRAM" 2>/dev/null || true
  teardown_scratch
}

stub() { # name script
  printf '#!/bin/bash\n%s\n' "$2" >"$BIN/$1"
  chmod +x "$BIN/$1"
}

doctor() { "$REPO_ROOT/src/doctor/nova-doctor" "$@"; }

# The one problem there is, as "id | title | fix".
only() { doctor --json | jq -r 'if (.problems | length) == 1 then .problems[] | "\(.id) | \(.title) | \((.fix // ["none"]) | join(" "))" else .problems end'; }

expect() { # the line `only` should print
  local got
  got=$(only)
  [[ $got == "$1" ]] || { printf 'not %s\nbut %s\n' "$1" "$got"; return 1; }
}

@test "one short line when nothing is wrong, in under two seconds" {
  local began=$EPOCHREALTIME
  run doctor
  [ "$status" -eq 0 ]
  [ "$output" = "Nova is fine." ]
  ((${EPOCHREALTIME/./} - ${began/./} < 2000000))
  [ "$(doctor --json | jq -c .)" = '{"problems":[]}' ]
}

@test "outside a Nova session its parts are not missed" {
  unset HYPRLAND_INSTANCE_SIGNATURE
  rm "$LOG"
  stub nova-shell 'exit 1'
  stub busctl 'printf "PID=5\nComm=plasmashell\n"'
  run doctor
  [ "$output" = "Nova is fine." ]
}

@test "a finding for a person: what, why, and the fix; for a program: as JSON" {
  stub nova-shell 'exit 1'
  stub nova-session-pgrep '[[ $* == "-f nova-launch-shell" ]]'
  run doctor
  [ "$status" -eq 1 ]
  [ "$output" = $'The bar and the menus are not running\n  The Nova shell does not answer.\n  Fix: nova restart shell\n\nnova doctor --fix does what can be done without a question.' ]
  run doctor --json
  [ "$status" -eq 0 ]
  [ "$(jq -c . <<<"$output")" = '{"problems":[{"id":"shell","title":"The bar and the menus are not running","detail":"The Nova shell does not answer.","fix":["nova","restart","shell"]}]}' ]
}

@test "--fix runs what needs no question, and looks again" {
  stub nova-shell '[[ -e $SCRATCH/restarted ]]'
  stub nova-session-pgrep '[[ $* == "-f nova-launch-shell" ]]'
  stub nova '[[ $* == "restart shell" ]] && touch "$SCRATCH/restarted"'
  run doctor --fix
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "The bar and the menus are not running: nova restart shell" ]
  [ "${lines[1]}" = "Nova is fine." ]
  # A restart of the computer is the person's to do.
  stub nova-update-restart-needed 'echo "The kernel was updated"'
  stub nova 'touch "$SCRATCH/ran"'
  run doctor --fix
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/ran" ]
}

@test "a shell that was given up on is not just started again" {
  stub nova-shell 'exit 1'
  expect 'shell | The bar and the menus cannot start | nova update'
  stub nova 'touch "$SCRATCH/ran"'
  run doctor --fix
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/ran" ]
}

@test "another program shows the notifications" {
  stub busctl 'printf "PID=5\nComm=dunst\nUserUnit=dunst.service\n"'
  expect "notifications | Notifications are shown by dunst, not by Nova | systemctl --user stop dunst.service"
  stub busctl 'printf "PID=5\nComm=mako\nUserUnit=app-mako.scope\n"'
  expect "notifications | Notifications are shown by mako, not by Nova | kill 5"
}

@test "a second bar, wallpaper or idle lock beside Nova's" {
  bash -c 'exec -a /usr/bin/waybar sleep 60' 3>&- &
  PROGRAM=$!
  timeout 5 bash -c "until tr '\\0' ' ' </proc/$PROGRAM/cmdline | grep '^/usr/bin/waybar' >/dev/null; do sleep 0.05; done"
  stub nova-session-pgrep "echo $PROGRAM"
  stub ps 'echo -'
  expect "other-waybar | waybar is running beside Nova | kill $PROGRAM"
  stub ps 'echo waybar.service'
  expect "other-waybar | waybar is running beside Nova | systemctl --user stop waybar.service"
}

@test "another program asks for passwords: stopping it now would leave nobody to ask" {
  bash -c 'exec -a /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 sleep 60' 3>&- &
  PROGRAM=$!
  timeout 5 bash -c "until tr '\\0' ' ' </proc/$PROGRAM/cmdline | grep '^/usr/lib/polkit' >/dev/null; do sleep 0.05; done"
  stub nova-session-pgrep "echo $PROGRAM"
  stub ps 'echo -'
  expect "other-polkit-gnome-authentication-agent-1 | polkit-gnome-authentication-agent-1 asks for passwords, not Nova | none"
}

@test "a mistake in the person's own settings, by its line" {
  printf '{\n  "bar": {,\n}\n' >"$CONFIG/shell.json"
  expect "settings-shell | A mistake in shell.json, line 2 | nova launch editor $CONFIG/shell.json"
  rm "$CONFIG/shell.json"
  touch "$CONFIG/hypr/bindings.lua"
  stub hyprctl "echo '[\"...home/.config/nova/hypr/bindings.lua:12: unexpected symbol near }\"]'"
  expect "settings-bindings.lua | A mistake in bindings.lua, line 12 | nova launch editor $CONFIG/hypr/bindings.lua"
  stub hyprctl 'echo "[\"no such monitor\"]"'
  expect "settings-hyprland | Hyprland did not take all of its settings | none"
}

@test "drawn by the processor, but not where there is no card to use" {
  echo 'DEBUG: Renderer: llvmpipe (LLVM 21)' >"$LOG"
  expect "graphics | The graphics card is not used | none"
  stub systemd-detect-virt 'exit 0'
  run doctor
  [ "$status" -eq 0 ]
  stub systemd-detect-virt 'exit 1'
  echo 'Renderer: Mesa Intel' >"$LOG"
  rm "$NOVA_DEV/dri/renderD128"
  expect "graphics | The graphics card is not used | none"
}

@test "a unit that failed, by what is missed without it; one nobody misses is left out" {
  stub systemctl '[[ $* == *"--user list-units"* ]] && echo "pipewire.service loaded failed failed PipeWire"; exit 0'
  expect "unit-pipewire.service | There is no sound | systemctl --user restart pipewire.service"
  stub systemctl '[[ $* == "list-units"* ]] && echo "bluetooth.service loaded failed failed Bluetooth"; exit 0'
  expect "unit-bluetooth.service | Bluetooth does not work | systemctl restart bluetooth.service"
  stub systemctl '[[ $* == *list-units* ]] && echo "man-db.service loaded failed failed Manual"; exit 0'
  run doctor
  [ "$output" = "Nova is fine." ]
}

@test "a mistyped password is no fault of polkit's" {
  stub systemctl '[[ $* == "list-units"* ]] && echo "polkit-agent-helper@1-4113-929_4305-0.service loaded failed failed Helper"; exit 0'
  run doctor
  [ "$output" = "Nova is fine." ]
  stub systemctl '[[ $* == "list-units"* ]] && echo "polkit.service loaded failed failed Authorization Manager"; exit 0'
  expect "unit-polkit.service | Nothing can ask for the administrator's password | systemctl restart polkit.service"
}

@test "a portal that is not installed" {
  rm "$NOVA_USR/share/xdg-desktop-portal/portals/hyprland.portal"
  expect "portal-hyprland | xdg-desktop-portal-hyprland is missing | pkexec pacman -S --needed --noconfirm xdg-desktop-portal-hyprland"
}

@test "no store for passwords is a fault, and KWallet is one" {
  local portals=$NOVA_USR/share/xdg-desktop-portal/portals
  rm "$portals/gnome-keyring.portal"
  expect "portal-gnome-keyring | gnome-keyring is missing | pkexec pacman -S --needed --noconfirm gnome-keyring"
  : >"$portals/kwallet.portal"
  run doctor
  [ "$output" = "Nova is fine." ]
}

@test "Quickshell or Hyprland built for another version of a library" {
  stub quickshell $'printf "\\e[33mCOMPATIBILITY WARNING: Quickshell was built against Qt 6.10.0 but the system has updated to Qt 6.11.0 without rebuilding the package.\\n"; exit 1'
  stub pacman '[[ $* != "-Qu quickshell" ]]'
  [ "$(only)" = "[]" ]
  stub pacman ''
  expect "quickshell | The bar and the menus may crash | nova update run"
  doctor --json | jq -e '.problems[0].detail == "Quickshell was built against Qt 6.10.0 but the system has updated to Qt 6.11.0. An update brings the two together again."'
  stub quickshell ''
  stub Hyprland 'echo "Hyprland: error while loading shared libraries: libaquamarine.so.9" >&2; exit 127'
  expect "hyprland | Hyprland will not start the next time | nova update run"
}

@test "a restart that is due" {
  stub nova-update-restart-needed 'echo "The kernel was updated"'
  expect "restart | The computer needs a restart | nova system reboot"
}

@test "an update that was cut off, but not one that runs" {
  touch "$SCRATCH/db/db.lck"
  # A pacman that only asks something, as the doctor itself does, is none.
  stub pgrep '[[ " $* " != *" -u 0 "* ]] && echo 5'
  expect "update | An update was cut off | nova update run"
  stub pgrep 'echo 5'
  run doctor
  [ "$output" = "Nova is fine." ]
}

@test "nor the lock that a snapshot was taken with" {
  touch "$SCRATCH/db/db.lck"
  stub nova-in-snapshot ''
  run doctor
  [ "$output" = "Nova is fine." ]
}

@test "one that was cut off, where the start of the computer took pacman's lock away" {
  export NOVA_UPDATE_UNFINISHED=$SCRATCH/unfinished
  echo linux-cachyos >"$NOVA_UPDATE_UNFINISHED"
  expect "update | An update was cut off | nova update run"
}

@test "a theme cut off half way" {
  stub nova-theme 'echo white'
  : >"$THEME/kitty.conf"
  expect "theme | The theme is incomplete | nova theme set white"
}

@test "a full disk, with the old packages to clear where there are any" {
  stub df 'echo "Avail 1B-blocks Mounted"; echo "900000000 100000000000 /"; echo "1500000000 20000000000 /home"'
  expect "disk-/ | The disk is almost full | none"
  mkdir "$SCRATCH/cache"
  truncate -s 2G "$SCRATCH/cache/old.pkg.tar.zst"
  stub paccache ''
  expect "disk-/ | The disk is almost full | pkexec paccache -rk1"
  # On a text console pkexec would turn the password down.
  unset WAYLAND_DISPLAY
  expect "disk-/ | The disk is almost full | sudo paccache -rk1"
}

@test "one disk with the system and the homes on it is full once" {
  stub df 'echo "Avail 1B-blocks Mounted"; echo "900000000 100000000000 /"; echo "900000000 100000000000 /home"'
  expect "disk-/ | The disk is almost full | none"
}

@test "a change to a settings file that was cut off" {
  mkdir -p "$HOME/.config/foot/.nova-home.Ab12Cd"
  stub nova-home 'echo "changed ~/.config/foot/foot.ini"'
  expect "home | A change to ~/.config/foot/foot.ini was cut off | rm -r -- $HOME/.config/foot/.nova-home.Ab12Cd"
}

@test "nova doctor takes one word at most" {
  run doctor --json --fix
  [ "$status" -eq 2 ]
}
