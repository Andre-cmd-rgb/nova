#!/usr/bin/env bats

# nova-system-shutdown, nova-system-reboot and nova-recovery: what holds a shutdown up is
# said before any window closes, and each step hands on the restart; what
# only apps hold off is offered "… Anyway". logind, systemd and the
# notifications are stubs, and nova-sessiond's listing a file.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls"
  mkdir -p "$SCRATCH/bin"
  # What logind holds, from a file: none to start with.
  echo '{"type":"a(ssssuu)","data":[[]]}' >"$SCRATCH/inhibitors"
  # And whether the boot loader can be told to open its menu: it can.
  echo 's "yes"' >"$SCRATCH/menu"
  stub busctl 'if [[ $* == *CanRebootToBootLoaderMenu* ]]; then cat "$SCRATCH/menu"; else cat "$SCRATCH/inhibitors"; fi'
  stub systemd-run
  stub nova-notification-send
  stub nova-hyprland-window-close-all
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# nova-recovery is the boot's, and finds nova-system-shutdown on the PATH:
# this one's, not one installed.
bin() {
  case $1 in
    nova-recovery)
      ln -sf "$REPO_ROOT/src/cli/bin/nova-system-shutdown" "$SCRATCH/bin/"
      "$REPO_ROOT/data/boot/bin/$1" "${@:2}"
      ;;
    *) "$REPO_ROOT/src/cli/bin/$1" "${@:2}" ;;
  esac
}

@test "nothing holding it up, the rest runs in the user's systemd" {
  run bin nova-system-shutdown
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --inhibit$" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

@test "a restart hands --restart on to the next step" {
  run bin nova-system-reboot
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --restart --inhibit$" "$CALLS"
}

@test "a restart to recovery hands --recovery on, where the boot loader can open its menu" {
  run bin nova-recovery
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --recovery --inhibit$" "$CALLS"
}

@test "a boot loader that cannot open its menu is said before any window closes" {
  echo 's "na"' >"$SCRATCH/menu"
  run bin nova-recovery
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰁯 The boot menu cannot be opened from here Restart, then press any key in the first second to open it." "$CALLS"
  fails grep -q "systemd-run\|window-close-all" "$CALLS"
}

@test "an update holding shutdowns up is said before any window closes" {
  echo '{"type":"a(ssssuu)","data":[[["handle-lid-switch","nova-caffeine","Keeping the screen on","block",1000,2928],["shutdown","nova update","Installing Nova v1.0.1","block",0,4242],["sleep","Nova","Shutting down","delay",1000,1]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-reboot
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰐥 -- The computer will not restart yet nova update: Installing Nova v1.0.1" "$CALLS"
  fails grep -q "systemd-run\|window-close-all" "$CALLS"
}

# What an app holds off through the portal (nova-sessiond's listing): said
# with a button that shuts down anyway, which the notice's click does not do.
@test "an app holding the session's end off is said, with a button to go on anyway" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  printf 'logout\tFiles\tCopying files\nidle\tVideos\tPlaying\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  # nova-sessiond's lock for it, block-weak, holds nothing up by itself.
  echo '{"type":"a(ssssuu)","data":[[["shutdown","Files","Copying files","block-weak",1000,77]]]}' >"$SCRATCH/inhibitors"
  local self
  self=$(readlink -f "$REPO_ROOT/src/cli/bin/nova-system-shutdown")
  run bin nova-system-shutdown
  [ "$status" -eq 1 ]
  grep -qxF "nova-notification-send -u critical -g 󰐥 -- The computer will not shut down yet Files: Copying files --buttons [{\"says\":\"Shut Down Anyway\",\"argv\":[\"$self\",\"--anyway\"]}]" "$CALLS"
  fails grep -q "systemd-run\|window-close-all" "$CALLS"

  : >"$CALLS"
  run bin nova-system-reboot
  [ "$status" -eq 1 ]
  grep -qF -- "--buttons [{\"says\":\"Restart Anyway\",\"argv\":[\"$self\",\"--restart\",\"--anyway\"]}]" "$CALLS"

  # The button: past the apps, and on.
  : >"$CALLS"
  run bin nova-system-shutdown --restart --anyway
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --restart --inhibit$" "$CALLS"
  fails grep -q nova-notification-send "$CALLS"
}

# Another user's app's block-weak lock holds this user's shutdown in logind:
# said up front, with no button, as an update's is. This user's own is not
# logind's to hold (the listing has it, above).
@test "another user's app's lock is said before any window closes; the user's own is not logind's" {
  echo '{"type":"a(ssssuu)","data":[[["shutdown","Files","Copying files","block-weak",'"$UID"',77],["shutdown","Text <Editor>","Unsaved & open","block-weak",4242,78]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-shutdown --anyway
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰐥 -- The computer will not shut down yet Text &lt;Editor>: Unsaved &amp; open" "$CALLS"
  fails grep -q "Files\|systemd-run\|--buttons" "$CALLS"
}

@test "anyway goes past apps, never past an update" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  printf 'logout\tFiles\tCopying files\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  echo '{"type":"a(ssssuu)","data":[[["shutdown","nova update","Installing Nova v1.0.1","block",0,4242]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-shutdown --anyway
  [ "$status" -eq 1 ]
  grep -qx "nova-notification-send -u critical -g 󰐥 -- The computer will not shut down yet nova update: Installing Nova v1.0.1" "$CALLS"
  fails grep -q "systemd-run\|--buttons" "$CALLS"
}

@test "an inhibitor that only delays, or holds up something else, holds nothing up" {
  echo '{"type":"a(ssssuu)","data":[[["shutdown:sleep","NetworkManager","Saving state","delay",0,7],["handle-lid-switch","nova-caffeine","Keeping the screen on","block",1000,2928]]]}' >"$SCRATCH/inhibitors"
  run bin nova-system-shutdown
  [ "$status" -eq 0 ]
  grep -q "^systemd-run " "$CALLS"
}

@test "the words go in any order, each once; another word, or one twice, is a usage error" {
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  printf 'logout\tFiles\tCopying files\n' >"$XDG_RUNTIME_DIR/nova/session-inhibitors"
  run bin nova-system-shutdown --anyway --restart
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --restart --inhibit$" "$CALLS"
  : >"$CALLS"
  run bin nova-system-shutdown --anyway --recovery
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .*/nova-system-shutdown --recovery --inhibit$" "$CALLS"
  local words
  for words in "--now" "--restart --now" "--restart --restart" "--restart --recovery" "--anyway --anyway" "--anyway --inhibit" "restart"; do
    : >"$CALLS"
    # shellcheck disable=SC2086 # the words, a word each
    run bin nova-system-shutdown $words
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: nova-system-shutdown [--restart|--recovery] [--anyway]" ]
    fails grep -q "systemd-run\|systemctl\|nova-notification-send" "$CALLS"
  done
}

@test "the last step powers off, or restarts" {
  stub nova-osd
  stub systemctl
  stub sleep
  run bin nova-system-shutdown --restart --inhibited
  [ "$status" -eq 0 ]
  grep -qx "systemctl reboot --no-wall" "$CALLS"
  run bin nova-system-shutdown --inhibited
  grep -qx "systemctl poweroff --no-wall" "$CALLS"
  run bin nova-system-shutdown --recovery --inhibited
  grep -qx "systemctl reboot --no-wall --boot-loader-menu=10" "$CALLS"
}
