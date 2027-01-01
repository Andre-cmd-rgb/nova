#!/usr/bin/env bats

# nova-system-sleep and nova-system-logout: a sleep waits for the lock, goes
# past what apps hold, and stops, saying so, for what logind would refuse it
# for; one of an unused computer goes past nothing that is at work, and says so
# to who asked alone; a log out says which apps hold the session's end off, with a button that
# goes on anyway.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR/nova"
  # What logind holds, from a file: none to start with.
  echo '{"type":"a(ssssuu)","data":[[]]}' >"$SCRATCH/inhibitors"
  stub busctl 'cat "$SCRATCH/inhibitors"'
  stub systemctl
  stub nova-system-sleep-lock
  stub nova-notification-send
  stub nova-osd
  stub nova-hyprland-window-close-all
  stub nohup
  stub sleep
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

bin() { "$REPO_ROOT/src/cli/bin/$1" "${@:2}"; }

@test "nothing holding sleep off, the computer sleeps" {
  run bin nova-system-sleep
  [ "$status" -eq 0 ]
  # Locked first.
  [ "$(tail -n 2 "$CALLS")" = "nova-system-sleep-lock 20
systemctl sleep" ]
  fails grep -q nova-notification-send "$CALLS"
  run bin nova-system-sleep hibernate
  [ "$(tail -n 1 "$CALLS")" = "systemctl hibernate" ]
  run bin nova-system-sleep now
  [ "$status" -eq 2 ]
}

@test "a screen that cannot be locked keeps the computer awake, and says so" {
  stub nova-system-sleep-lock 'exit 1'
  run bin nova-system-sleep
  [ "$status" -eq 1 ]
  grep -q "^nova-notification-send .*The computer stays awake" "$CALLS"
  fails grep -q systemctl "$CALLS"
}

@test "an app holding sleep off through the portal does not stop a sleep the user asks for" {
  printf 'logout\tFiles\tCopying files\nsuspend\tFiles\tCopying files\nidle\tVideos\tPlaying\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  run bin nova-system-sleep
  [ "$status" -eq 0 ]
  grep -qx "systemctl sleep" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "a program with logind's sleep lock is said, its markup as text; one that only delays, or holds something else, holds nothing off" {
  echo '{"type":"a(ssssuu)","data":[[["sleep:idle:handle-lid-switch","Nova","Shutting <b>down</b> & off","block",1000,4242],["shutdown:sleep","NetworkManager","Saving state","delay",0,7],["handle-lid-switch","nova-caffeine","Keeping the screen on","block",1000,2928]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-sleep
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰒲 -- The computer will not sleep yet Nova: Shutting &lt;b>down&lt;/b> &amp; off" "$CALLS"
  echo '{"type":"a(ssssuu)","data":[[["shutdown:sleep","NetworkManager","Saving state","delay",0,7],["handle-lid-switch","nova-caffeine","Keeping the screen on","block",1000,2928]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-sleep
  [ "$status" -eq 0 ]
  grep -qx "systemctl sleep" "$CALLS"
}

@test "another user's block-weak sleep lock is said; the user's own, and an update's lock, hold nothing off" {
  echo '{"type":"a(ssssuu)","data":[[["sleep","Files","Copying files","block-weak",'"$UID"',77],["shutdown:handle-lid-switch","nova update","Installing Nova v1.0.1","block",0,4242]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-sleep
  [ "$status" -eq 0 ]
  grep -qx "systemctl sleep" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"

  : >"$CALLS"
  echo '{"type":"a(ssssuu)","data":[[["sleep","Files","Copying files","block-weak",'"$UID"',77],["sleep","Text <Editor>","Unsaved & open","block-weak",'"$((UID + 1))"',78]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-sleep
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰒲 -- The computer will not sleep yet Text &lt;Editor>: Unsaved &amp; open" "$CALLS"
  fails grep -q systemctl "$CALLS"
}

# An unused computer: nothing at work, until a test says otherwise.
unused() {
  stub nova-caffeine 'exit 1'
  stub loginctl 'case $1 in
    list-sessions) echo "[{\"session\":\"2\"},{\"session\":\"c7\"}]" ;;
    show-session) printf "Remote=no\nState=active\n\nRemote=%s\nState=%s\n" "$(cat "$SCRATCH/remote" 2>/dev/null || echo no)" "$(cat "$SCRATCH/state" 2>/dev/null || echo active)" ;;
  esac'
  stub pw-dump 'cat "$SCRATCH/devices"'
  device Audio/Sink suspended
  stub systemctl '[[ $* != *is-active* ]] || [[ -e $SCRATCH/updating ]]'
}

device() { # class state
  echo '[{"id":0,"info":null},{"id":1,"info":{"state":"running","props":{}}},{"id":2,"info":{"state":"'"$2"'","props":{"media.class":"'"$1"'"}}}]' >"$SCRATCH/devices"
}

awake_for() { # what it says: it does not sleep, and nothing comes up
  : >"$CALLS"
  run bin nova-system-sleep unused
  [ "$status" -eq 1 ]
  [ "$output" = "$1" ]
  fails grep -qE "^(systemctl sleep|nova-notification-send|nova-system-sleep-lock)" "$CALLS"
}

asleep() {
  : >"$CALLS"
  run bin nova-system-sleep unused
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(tail -n 1 "$CALLS")" = "systemctl sleep" ]
}

@test "an unused computer sleeps, locked first, when nothing is at work" {
  unused
  asleep
  grep -qx "nova-system-sleep-lock 20" "$CALLS"
  # Locks that only delay, and Nova's own on the lid.
  echo '{"type":"a(ssssuu)","data":[[["sleep","Nova","Locking the screen first","delay",1000,1],["handle-lid-switch","Nova","Its own lid","block",1000,1]]]}' >"$SCRATCH/inhibitors"
  asleep
  # PipeWire, logind's list and the like not there.
  rm "$SCRATCH/devices" "$SCRATCH/inhibitors"
  stub loginctl 'exit 1'
  asleep
}

@test "an unused computer stays awake for Caffeine, for a lock on sleep or idle, and for what apps asked of Nova" {
  unused
  stub nova-caffeine '[[ $1 == armed ]]'
  awake_for "Caffeine"
  stub nova-caffeine 'exit 1'
  # The user's own weak lock too, which a sleep they ask for goes past.
  echo '{"type":"a(ssssuu)","data":[[["sleep","An editor","Agents are working","block",1000,1],["idle:handle-lid-switch","A <b>film</b>","Playing","block-weak",'"$UID"',2]]]}' >"$SCRATCH/inhibitors"
  awake_for $'An editor: Agents are working\nA <b>film</b>: Playing'
  echo '{"type":"a(ssssuu)","data":[[]]}' >"$SCRATCH/inhibitors"
  printf 'logout\tText Editor\tUnsaved\nsuspend\tFiles\tCopying files\nidle\tVideos\tPlaying\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  printf 'Videos\tPlaying\n' >"$XDG_RUNTIME_DIR/nova/idle-inhibitors"
  awake_for $'Files: Copying files\nVideos: Playing'
  rm "$XDG_RUNTIME_DIR/nova/"*-inhibitors
  asleep
}

@test "an unused computer stays awake for an update, somebody logged in over the network, and a device in use" {
  unused
  touch "$SCRATCH/updating"
  awake_for "nova update"
  rm "$SCRATCH/updating"

  echo yes >"$SCRATCH/remote"
  awake_for "somebody logged in over the network"
  # Logged out again, with something left running.
  echo closing >"$SCRATCH/state"
  asleep

  local class
  for class in Audio/Sink Audio/Source Video/Source; do
    device "$class" running
    awake_for "sound, a microphone, a camera or a shared screen"
  done
  device Audio/Sink idle
  asleep
}

@test "an unused computer whose screen is not locked stays awake, and nothing comes up" {
  unused
  stub nova-system-sleep-lock 'exit 1'
  run bin nova-system-sleep unused
  [ "$status" -eq 1 ]
  fails grep -qE "^(systemctl sleep|nova-notification-send)" "$CALLS"
}

@test "nothing holding the session's end off, log out closes the windows" {
  printf 'suspend\tFiles\tCopying files\nidle\tVideos\tPlaying\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  run bin nova-system-logout
  [ "$status" -eq 0 ]
  grep -q "^nova-hyprland-window-close-all" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "an app holding the session's end off is said before any window closes" {
  printf 'logout\tFiles\tCopying files\nidle\tVideos\tPlaying\nlogout\tText Editor\t\nlogout\tA <b>bold</b> app\tSaving & quitting\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  run bin nova-system-logout
  [ "$status" -eq 1 ]
  # The notice's body, a line for each app, logged as lines of their own.
  grep -qx "nova-notification-send -u critical -g 󰍃 -- Not logging out yet Files: Copying files" "$CALLS"
  # The second app's line, then the button, which a click on the notice
  # does not press.
  local self
  self=$(readlink -f "$REPO_ROOT/src/cli/bin/nova-system-logout")
  grep -qx "Text Editor" "$CALLS"
  # The notice's text is markup: an app's name and reason shown as they are.
  grep -qxF "A &lt;b>bold&lt;/b> app: Saving &amp; quitting --buttons [{\"says\":\"Log Out Anyway\",\"argv\":[\"$self\",\"--anyway\"]}]" "$CALLS"
  fails grep -q "window-close-all\|nohup" "$CALLS"

  # The button: the windows close all the same.
  : >"$CALLS"
  run bin nova-system-logout --anyway
  [ "$status" -eq 0 ]
  grep -q "^nova-hyprland-window-close-all" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "log out takes no word but --anyway" {
  run bin nova-system-logout --now
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-system-logout [--anyway]" ]
}
