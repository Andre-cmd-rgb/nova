#!/usr/bin/env bats

# nova-tray-quit: the app behind a tray icon, found by the icon, named and
# ended; what is part of the session is not an app to quit.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  export NOVA_PROC_PATH="$SCRATCH/proc" XDG_DATA_HOME="$SCRATCH/share" XDG_DATA_DIRS="$SCRATCH/none"
  mkdir -p "$SCRATCH/bin"
  : >"$CALLS"
  # With a parent that waits for it, as an app has.
  bash -c 'sleep 60 & echo "$!" >"$SCRATCH/pid"; wait' 3>&- &
  until [[ -s $SCRATCH/pid ]]; do sleep 0.05; done
  app=$(<"$SCRATCH/pid")
  export app
  # Two icons of one Id, and a Title each; the second is the app's.
  cat >"$SCRATCH/bin/busctl" <<'STUB'
#!/bin/bash
case "$*" in
  *RegisteredStatusNotifierItems) echo '{"data":[":1.7/StatusNotifierItem",":1.9/org/ayatana/item"]}' ;;
  *":1.7 /StatusNotifierItem "*" Id" | *":1.9 /org/ayatana/item "*" Id") echo '{"data":"electron"}' ;;
  *":1.7 "*" Title") echo "{\"data\":\"${TITLE-Mail}\"}" ;;
  *":1.9 "*" Title") echo "{\"data\":\"${TITLE-Chat}\"}" ;;
  *":1.7 "*" ToolTip") echo '{"data":["",[],"Mail",""]}' ;;
  *":1.9 "*" ToolTip") echo '{"data":["",[],"Chat",""]}' ;;
  *"GetConnectionUnixProcessID s :1.9") echo "{\"data\":[$app]}" ;;
  *) exit 1 ;;
esac
STUB
  for name in flatpak nova-notification-send; do
    printf '#!/bin/sh\necho "%s $*" >>"$CALLS"\n' "$name" >"$SCRATCH/bin/$name"
  done
  chmod +x "$SCRATCH/bin/"*
  write_file "$XDG_DATA_HOME/applications/org.example.Chat-App.desktop" $'[Desktop Entry]\nName=Chat\n[Desktop Action new]\nName=New\n'
}

teardown() {
  kill "$app" 2>/dev/null || true
  teardown_scratch
}

in_unit() { write_file "$NOVA_PROC_PATH/$app/cgroup" "0::/user.slice/user-1000.slice/user@1000.service/$1"$'\n'; }

@test "an app is named by its entry, and asked to end" {
  in_unit 'app.slice/app-graphical.slice/app-Hyprland-org.example.Chat\x2dApp-1a2b.scope'
  [ "$(nova-tray-quit check electron Chat)" = Chat ]
  kill -0 "$app"
  nova-tray-quit quit electron Chat
  fails kill -0 "$app"
}

# Discord and Slack, as Chromium makes their icons: one Id, and no Title.
@test "of two apps with one Id and no title, the one of the tooltip is meant" {
  in_unit 'app.slice/app-flatpak-org.example.Chat\x2dApp-4242.scope'
  TITLE='' nova-tray-quit quit electron Chat
  [ "$(cat "$CALLS")" = "flatpak kill org.example.Chat-App" ]
  TITLE='' run nova-tray-quit check electron Calls
  [ "$status" -eq 1 ]
}

@test "another app that hangs does not hold it up" {
  in_unit 'app.slice/app-graphical.slice/app-Hyprland-org.example.Chat\x2dApp-1a2b.scope'
  sed -i 's#^case .*#[[ $* != *" :1.7 "* ]] || sleep 20\n&#' "$SCRATCH/bin/busctl"
  [ "$(timeout 5 nova-tray-quit check electron Chat)" = Chat ]
}

@test "a Flatpak is ended whole, by Flatpak" {
  in_unit 'app.slice/app-flatpak-org.example.Chat\x2dApp-4242.scope/sub'
  nova-tray-quit quit electron Chat
  [ "$(cat "$CALLS")" = "flatpak kill org.example.Chat-App" ]
}

@test "one of the session's own, and an icon that has gone, cannot be quit; a quit says so" {
  in_unit 'session.slice/nova-sessiond.service'
  run nova-tray-quit check electron Chat
  [ "$status" -eq 1 ]
  run nova-tray-quit quit electron Elsewhere
  [ "$status" -eq 1 ]
  [ "$(cat "$CALLS")" = "nova-notification-send -- The app did not quit Its icon has gone." ]
  run nova-tray-quit quit
  [ "$status" -eq 2 ]
}
