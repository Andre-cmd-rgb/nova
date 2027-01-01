#!/usr/bin/env bats

# nova-session-start, what the login screen runs (nova.desktop): Hyprland
# under uwsm, after the last desktop has gone, with what an account needs made
# at its first login. uwsm, systemctl and loginctl are stand-ins that write
# down what they were asked; uwsm's own reading of the command is asked too.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls NOVA_PATH=$SCRATCH/share
  unset XDG_SESSION_ID
  mkdir -p "$HOME" "$SCRATCH/bin" "$NOVA_PATH/first-login/hypr"
  cp "$REPO_ROOT"/data/skel/.config/nova/hypr/*.lua "$NOVA_PATH/first-login/hypr/"
  : >"$CALLS"
  stub uwsm 'printf "%s\n" "$@" >"$SCRATCH/args"'
  # The targets of the last desktop: a line each look, the last one for good.
  printf 'inactive\n' >"$SCRATCH/states"
  stub systemctl '
if [[ $* == *" show "* ]]; then
  state=$(head -n 1 "$SCRATCH/states")
  [[ $(wc -l <"$SCRATCH/states") -eq 1 ]] || sed -i 1d "$SCRATCH/states"
  printf "%s\ninactive\n" "$state"
else
  echo "systemctl $*" >>"$CALLS"
fi'
  stub loginctl 'exit 1'
  stub sleep 'echo sleep >>"$CALLS"'
  stub logger 'cat >>"$SCRATCH/journal"'
  # The script puts Nova's own folder first, where this computer may have one.
  sed "s|/usr/lib/nova/bin:|$SCRATCH/bin:|" "$REPO_ROOT/data/session/bin/nova-session-start" >"$SCRATCH/bin/nova-session-start"
  chmod +x "$SCRATCH/bin/nova-session-start"
  config=$HOME/.config/nova
  state=$HOME/.local/state/nova
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

start() { "$SCRATCH/bin/nova-session-start" </dev/null; }

# The journal's lines, which a process of its own writes.
journal() { # text
  local tries
  for ((tries = 0; tries < 50; tries++)); do
    ! grep -qF "$1" "$SCRATCH/journal" 2>/dev/null || return 0
    /usr/bin/sleep 0.1
  done
  return 1
}

@test "Hyprland starts under uwsm as Nova, with Nova's configuration, and nothing reaches the console" {
  stub uwsm 'printf "%s\n" "$@" >"$SCRATCH/args"; echo "Starting..."; echo "exited with RC 129" >&2'
  run start
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(paste -sd' ' "$SCRATCH/args")" = "start -e -t -g -1 -N Nova -D Nova:Hyprland -- /usr/bin/Hyprland --config $NOVA_PATH/default/hypr/hyprland.lua" ]
}

@test "uwsm takes the command as it is meant" {
  [[ -x /usr/bin/uwsm && -x /usr/bin/Hyprland ]] || needs "uwsm and hyprland"
  start
  mapfile -t args <"$SCRATCH/args"
  # A dry run, which says what it read and then finds no session bus here.
  run /usr/bin/uwsm start -n "${args[@]:1}"
  [[ $output =~ "compositor ID: Hyprland"$'\n' ]] || { echo "$output"; false; }
  [[ $output =~ "Desktop Names: Nova:Hyprland"$'\n' ]]
  [[ $output =~ "Name: Nova"$'\n' ]]
}

@test "the session's end is uwsm's: its exit status comes back" {
  stub uwsm 'exit 3'
  run start
  [ "$status" -eq 3 ]
}

@test "the first login makes the account's files in Nova's own folders, and nothing else in the home" {
  start
  [ "$(cd "$HOME" && find . -type f | LC_ALL=C sort)" = "$(
    cd "$NOVA_PATH/first-login/hypr"
    printf './.config/nova/hypr/%s\n' *.lua | LC_ALL=C sort
  )" ]
  diff -r "$NOVA_PATH/first-login/hypr" "$config/hypr"
}

@test "the first login sets Nova's font, where Nova's files were there before it too, and no login after it" {
  stub nova-font-set 'echo "$1" >>"$SCRATCH/font"; mkdir -p "$HOME/.local/state/nova/look"; : >"$HOME/.local/state/nova/look/fonts.conf"'
  mkdir -p "$config/hypr"
  start
  start
  [ "$(cat "$SCRATCH/font")" = "JetBrainsMono Nerd Font" ]
}

# What is left for the session to do: default/hypr/autostart.lua.
@test "the theme is made before Hyprland starts, and one that hangs costs no login" {
  stub nova-theme 'echo "nova-theme $*" >>"$CALLS"'
  stub uwsm 'echo uwsm >>"$CALLS"'
  start
  [ "$(cat "$CALLS")" = $'nova-theme refresh --files\nuwsm' ]
  stub timeout '[[ $1 == -k && $3 -le 5 ]] && echo "timeout: ${*:4}" >>"$CALLS"; exit 124'
  start
  [ "$(tail -n 2 "$CALLS")" = $'timeout: nova-theme refresh --files\nuwsm' ]
}

@test "a login after that changes nothing: a file taken away stays away" {
  start
  rm "$config/hypr/monitors.lua"
  echo '-- mine' >"$config/hypr/input.lua"
  start
  [ ! -e "$config/hypr/monitors.lua" ]
  [ "$(cat "$config/hypr/input.lua")" = '-- mine' ]
}

@test "a home that cannot be written to still gets its desktop, and the journal says why" {
  chmod 500 "$HOME"
  run start
  chmod 700 "$HOME"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -s "$SCRATCH/args" ]
  journal "Permission denied"
}

# uwsm refuses to start beside them, and the login screen came back.
@test "the last desktop is waited for while it ends" {
  printf 'active\ndeactivating\ninactive\n' >"$SCRATCH/states"
  start
  [ "$(cat "$CALLS")" = $'sleep\nsleep' ]
  [ -s "$SCRATCH/args" ]
}

@test "what a crashed desktop left running is stopped" {
  printf 'active\n' >"$SCRATCH/states"
  start
  [[ "$(grep -v '^sleep$' "$CALLS")" == "systemctl --user stop "*graphical-session.target* ]]
}

# Its environment goes last, and would take the new session's file with it.
@test "a Hyprland still ending is waited for after its session's targets are down" {
  stub systemctl '
[[ $* == *" show "* ]] || exit 1
for unit; do
  [[ $unit == *.* ]] || continue
  if [[ $unit == wayland-wm-env@Hyprland.service && $(wc -l <"$CALLS") -lt 3 ]]; then
    echo deactivating
  else
    echo inactive
  fi
done'
  start
  [ "$(cat "$CALLS")" = $'sleep\nsleep\nsleep' ]
  [ -s "$SCRATCH/args" ]
}

# A login with a console of its own, where <keys> are typed.
on_a_console() { # keys
  printf "$1" | XDG_SESSION_ID=4 script -qec "$SCRATCH/bin/nova-session-start" /dev/null
}

still_open() { # the other session's properties
  printf 'active\n' >"$SCRATCH/states"
  stub systemctl '
case $* in
  *" show "*) printf "active\ninactive\n" ;;
  *show-environment) echo XDG_CURRENT_DESKTOP=KDE ;;
  *) echo "systemctl $*" >>"$CALLS" ;;
esac'
  stub loginctl "
case \$* in
  show-user*) echo '4 7 9' ;;
  'show-session 9 '*) printf '$1' ;;
esac"
}

@test "a desktop still open in another console is left alone, and the black console says so until Enter" {
  still_open 'Type=wayland\nState=online\nVTNr=3\n'
  run on_a_console '\n'
  [ "$status" -eq 0 ]
  [[ $output == *"You are still logged in to KDE Plasma."* ]]
  [[ $output == *"Ctrl+Alt+F3 "*"Log out there to start Nova."* ]]
  [[ $output == *"Return "*"goes back to the login screen."* ]]
  [ ! -e "$SCRATCH/args" ]
  fails grep -q stop "$CALLS"
  journal "log out of it first"
}

# Plasma's login screen ends five seconds after the login and leaves its last
# picture on the screen, over whatever the console says.
@test "the login screen's last picture does not stay over what the console says" {
  still_open 'Type=wayland\nState=online\nVTNr=3\n'
  stub python3 'echo "python3 $*" >>"$CALLS"; echo drawn >&3'
  run on_a_console '\n'
  [[ $output == *"goes back to the login screen."*drawn* ]]
  grep -q 'ioctl(3, 0x4B3A, 1); ioctl(3, 0x4B3A, 0)' "$CALLS"
}

# logind calls that a text login, and Nova ended the desktop as one that had
# crashed: with everything open in it.
@test "a desktop that was typed into a console is left alone too" {
  still_open 'Type=tty\nState=online\nVTNr=5\n'
  flock "$XDG_RUNTIME_DIR/wayland-0.lock" /usr/bin/sleep 20 &
  until [[ -e $XDG_RUNTIME_DIR/wayland-0.lock ]]; do /usr/bin/sleep 0.1; done
  run on_a_console '\n'
  kill %1
  [[ $output == *"still logged in to KDE Plasma"*"Ctrl+Alt+F5 "* ]]
  [ ! -e "$SCRATCH/args" ]
  fails grep -q stop "$CALLS"
}

@test "Nova starts once the other desktop is logged out of" {
  { yes active | head -n 20; echo inactive; } >"$SCRATCH/states"
  stub loginctl '
case $* in
  show-user*) echo "4 9" ;;
  "show-session 9 "*)
    if [[ -e $SCRATCH/asked ]]; then printf "Type=wayland\nState=closing\n"; else printf "Type=wayland\nState=online\n"; fi
    : >"$SCRATCH/asked" ;;
esac'
  run on_a_console ''
  [[ $output == *"still logged in to"* ]]
  [ -s "$SCRATCH/args" ]
  fails grep -q stop "$CALLS"
}

@test "without a console to say it on, the login screen comes back and the journal says what to do" {
  still_open 'Type=wayland\nState=online\nVTNr=3\n'
  XDG_SESSION_ID=4 run setsid --wait "$SCRATCH/bin/nova-session-start" </dev/null
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/args" ]
  fails grep -q stop "$CALLS"
  journal "log out of it first"
}

@test "the session that has only just closed is no desktop in use" {
  printf 'active\n' >"$SCRATCH/states"
  stub loginctl '
case $* in
  show-user*) echo "4 9" ;;
  "show-session 9 "*) printf "Type=wayland\nState=closing\n" ;;
esac'
  XDG_SESSION_ID=4 start
  grep -q stop "$CALLS"
}

@test "the laptop's own panel, turned off for a display that may have gone, is looked at before Hyprland starts" {
  stub nova-hw-recover-internal-monitor 'echo recover >>"$CALLS"'
  start
  fails grep -q recover "$CALLS"
  mkdir -p "$state/toggles/hypr"
  : >"$state/toggles/hypr/internal-monitor-disable.lua"
  start
  grep -qx recover "$CALLS"
}

@test "nova.desktop runs it, and login screens see one Nova" {
  local entry=$REPO_ROOT/data/session/nova.desktop
  grep -qx 'Exec=/usr/lib/nova/bin/nova-session-start' "$entry"
  grep -qx 'DesktopNames=Nova;Hyprland' "$entry"
}
