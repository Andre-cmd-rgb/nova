#!/usr/bin/env bats

# nova-image-edit: satty works on a copy that no app sees, and what it saves
# goes beside the image under a name of its own. satty, nova-launch, setsid
# and the notification are stubs.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls SHOTS=$SCRATCH/home/Shots
  mkdir -p "$SCRATCH/bin" "$SHOTS"
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  echo PNG >"$SHOTS/shot.png"
  stub setsid 'exec "$@"'
  stub nova-launch 'shift; exec "$@"'
  stub satty 'echo "satty $*" >>"$CALLS"; [[ ! -e $SCRATCH/edits ]] || echo EDITED >"$4"'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  chmod -R u+w "$SCRATCH"
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

edit() { "$REPO_ROOT/src/cli/bin/nova-image-edit" "$@"; }

@test "an edit is saved beside the image, which stays as it is" {
  touch "$SCRATCH/edits"
  edit "$SHOTS/shot.png"
  [ "$(cat "$SHOTS/shot.png" "$SHOTS/shot-2.png")" = $'PNG\nEDITED' ]
  grep -q "^satty --filename $XDG_RUNTIME_DIR/nova-image-edit\." "$CALLS"
  grep -qx "notify -- Edited image saved shot-2.png --exec nova-capture-reveal $SHOTS/shot-2.png" "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "closed with nothing saved, nothing is" {
  edit "$SHOTS/shot.png"
  [ "$(ls "$SHOTS")" = shot.png ]
  fails grep -q '^notify' "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "into a folder and under a name given, made if it is not there" {
  touch "$SCRATCH/edits"
  edit "$SHOTS/shot.png" '' "$HOME/New folder" 'a clipping.png'
  [ "$(cat "$HOME/New folder/a clipping.png")" = EDITED ]
}

@test "an image that is a link is not opened" {
  ln -s "$SHOTS/shot.png" "$SHOTS/link.png"
  run edit "$SHOTS/link.png"
  [ "$status" -eq 1 ]
  fails grep -q '^satty' "$CALLS"
  grep -q '^notify -u critical -- The image was not opened link.png is gone, or is a link' "$CALLS"
}

@test "an edit that cannot be saved is kept, and where is said" {
  touch "$SCRATCH/edits"
  chmod a-w "$SHOTS"
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 1 ]
  kept=$(echo "$XDG_RUNTIME_DIR"/nova-image-edit.*)
  [ "$(cat "$kept/shot.png")" = EDITED ]
  grep -q "^notify -u critical -- The edited image could not be saved in $SHOTS It is in $kept" "$CALLS"
}

@test "without satty, what to install is said" {
  rm "$SCRATCH/bin/satty"
  PATH=$SCRATCH/bin:/usr/bin edit "$SHOTS/shot.png"
  grep -q 'sudo pacman -S satty$' "$CALLS"
}
