#!/usr/bin/env bats

# nova bar: the see-through look, written to shell.json and read back as the
# menu reads it, and the widgets placed by asking the shell, a stub that
# writes down each call and answers $ANSWER; and a click on a tray icon.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" NOVA_PATH="$SCRATCH/nova" CALLS="$SCRATCH/calls" ANSWER=ok
  mkdir -p "$HOME/.config/nova" "$NOVA_PATH/default" "$SCRATCH/bin"
  cp "$REPO_ROOT/data/defaults/shell.json" "$NOVA_PATH/default/shell.json"
  cat >"$SCRATCH/bin/nova-shell" <<'STUB'
#!/bin/bash
echo "$*" >>"$CALLS"
[[ $1 == -q ]] && exit 0
if [[ $ANSWER == absent ]]; then echo "nova-shell: the shell is not running" >&2; exit 1; fi
if [[ $ANSWER == starting && $(wc -l <"$CALLS") -lt 3 ]]; then echo "not ready"; exit 0; fi
if [[ $ANSWER == starting ]]; then echo ok; else echo "$ANSWER"; fi
STUB
  printf '#!/bin/bash\necho "theme-apply $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-theme-apply"
  chmod +x "$SCRATCH/bin/nova-shell" "$SCRATCH/bin/nova-theme-apply"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

settings() { jq -cS "$1" "$HOME/.config/nova/shell.json"; }

@test "see-through: on by default, toggled and set, and the shell is told" {
  [ "$(nova-bar transparent)" = on ]
  nova-bar transparent toggle
  [ "$(nova-bar transparent)" = off ]
  nova-bar transparent true
  [ "$(nova-bar transparent)" = on ]
  grep -qx -- '-q shell reloadConfig' "$CALLS"
  run nova-bar transparent maybe
  [ "$status" -eq 1 ]
}

@test "settings that cannot be read are never written over, and the menu reads what the shell draws" {
  for broken in 'not json' '{"version":1,"idle":{"lock":600},}' '{"bar":{"transparent":false}}'; do
    echo "$broken" >"$HOME/.config/nova/shell.json"
    [ "$(nova-bar transparent)" = on ]
    run nova-bar transparent true
    [ "$status" -eq 1 ]
    [[ $output == *"is not a config Nova can read"* ]]
    [ "$(<"$HOME/.config/nova/shell.json")" = "$broken" ]
  done
  [ ! -e "$CALLS" ]
}

@test "a change keeps the other settings, and settings without a bar get Nova's widgets" {
  echo '{"version":1,"idle":{"lock":600}}' >"$HOME/.config/nova/shell.json"
  nova-bar transparent true
  [ "$(settings '[.bar.transparent, .idle.lock]')" = '[true,600]' ]
  [ "$(settings .bar.layout)" = "$(jq -cS .bar.layout "$NOVA_PATH/default/shell.json")" ]
}

@test "defaults puts back the bar Nova ships, and the rest of the settings stay" {
  echo '{"version":1,"idle":{"lock":60},"bar":{"transparent":false}}' >"$HOME/.config/nova/shell.json"
  nova-bar defaults
  [ "$(settings .bar)" = "$(jq -cS .bar "$NOVA_PATH/default/shell.json")" ]
  [ "$(settings .idle.lock)" = 60 ]
}

@test "put, move, set and remove ask the shell, with only the place given; the login screen takes the clock's hours" {
  nova-bar put nova.weather left --index 2
  nova-bar put nova.weather --after nova.clock
  nova-bar move nova.tray right
  nova-bar set nova.clock format HH:mm
  nova-bar set nova.tray hidden '["discord"]' --json
  nova-bar remove nova.weather
  [ "$(cat "$CALLS")" = 'shell putBarWidget nova.weather {"section":"left","index":2}
shell putBarWidget nova.weather {"after":"nova.clock"}
shell moveBarWidget nova.tray {"section":"right"}
shell setBarWidget nova.clock format "HH:mm" {}
theme-apply greeter
shell setBarWidget nova.tray hidden ["discord"] {}
shell setPluginEnabled nova.weather false' ]
}

@test "what cannot be is refused before the shell is asked: 2 for the words, 1 for a value" {
  for each in "2 put" "2 put nova.weather middle" "2 put nova.weather --before a --after b" "2 put nova.weather --after" \
    "1 move nova.tray --index -1" "2 move nova.tray" "2 set nova.clock" "1 set nova.clock format {bad --json" "2 remove a b" "2 bogus"; do
    # shellcheck disable=SC2086 # the words of each case
    run nova-bar ${each#* }
    [ "$status" -eq "${each%% *}" ] || { echo "$each: $status"; false; }
  done
  [ ! -e "$CALLS" ]
}

@test "a shell still starting is waited for; a widget it does not know, or no shell, is said" {
  ANSWER=starting nova-bar put nova.weather
  ANSWER=unknown run nova-bar put nova.nothing
  [ "$status" -eq 1 ]
  [ "$output" = "nova-bar: nova.nothing is no widget the shell knows" ]
  ANSWER=absent run nova-bar remove nova.weather
  [ "$status" -eq 1 ]
  [ "$output" = "nova-bar: the shell is not running" ]
}

@test "a click on a tray icon: taken, answered by none, or on one that is gone" {
  cat >"$SCRATCH/bin/busctl" <<'STUB'
#!/bin/bash
case "$*" in
  *RegisteredStatusNotifierItems) echo '{"type":"as","data":[":1.7/org/ayatana/applet",":1.8",":1.9",":1.10"]}' ;;
  *":1.7 /org/ayatana/applet org.kde.StatusNotifierItem Id Title ToolTip") printf '{"type":"s","data":"%s"}\n' applet "Net work" ;;
  *":1.8 /StatusNotifierItem org.kde.StatusNotifierItem Id Title ToolTip") printf '{"type":"s","data":"%s"}\n' chat "" ;;
  # Two of Electron's.
  *":1.9 "*" Id Title ToolTip") printf '{"data":%s}\n' '"chrome_status_icon_1"' '""' '["",[],"Mail",""]' ;;
  *":1.10 "*" Id Title ToolTip") printf '{"data":%s}\n' '"chrome_status_icon_1"' '""' '["",[],"Calls",""]' ;;
  *":1.10 "*" IconName IconThemePath") printf '{"data":%s}\n' '"status_icon_0"' '"/run/calls"' ;;
esac
STUB
  cat >"$SCRATCH/bin/dbus-send" <<'STUB'
#!/bin/bash
echo "$*" >>"$CALLS"
[[ $ANSWER != ok ]] || exit 0
echo "Error org.freedesktop.DBus.Error.$ANSWER: said by the app" >&2
exit 1
STUB
  chmod +x "$SCRATCH/bin/busctl" "$SCRATCH/bin/dbus-send"
  click() { run "$REPO_ROOT/src/shell/plugins/bar/widgets/tray/click.sh" "$@"; }

  click chat ""
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == *"--dest=:1.8 /StatusNotifierItem org.kde.StatusNotifierItem.Activate int32:0 int32:0" ]]
  ANSWER=NoReply click applet "Net work"
  [ "$status" -eq 0 ]
  ANSWER=UnknownMethod click applet "Net work"
  [ "$status" -eq 1 ]
  [[ $(tail -n 1 "$CALLS") == *"--dest=:1.7 /org/ayatana/applet "* ]]
  ANSWER=ok click chrome_status_icon_1 Calls
  [[ $(tail -n 1 "$CALLS") == *"--dest=:1.10 /StatusNotifierItem "* ]]
  ANSWER=ok click chrome_status_icon_1 Mail
  [[ $(tail -n 1 "$CALLS") == *"--dest=:1.9 /StatusNotifierItem "* ]]
  [ "$("$REPO_ROOT/src/shell/plugins/bar/widgets/tray/folder.sh" chrome_status_icon_1 Calls)" = $'status_icon_0\n/run/calls' ]
  click gone ""
  [ "$status" -eq 2 ]
  # Another app hangs, and is asked first.
  sed -i 's#^case .*#[[ $* != *" :1.7 "* ]] || sleep 20\n&#' "$SCRATCH/bin/busctl"
  ANSWER=ok
  SECONDS=0
  click chat ""
  [ "$status" -eq 0 ]
  ((SECONDS < 2))
}
