#!/usr/bin/env bats

# nova-image-edit: the editor works on a copy of the image in a folder of its
# own, and an edit saved there is moved beside the image under a name of its
# own; nothing is read or written in Pictures by its name, where an app that
# may write Pictures could have put a link. satty, the other editor,
# nova-launch, setsid and the notification are stubs; nova-user-dir is
# Nova's own.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls XDG_RUNTIME_DIR=$SCRATCH/run SHOTS=$SCRATCH/home/Shots
  mkdir -p "$SCRATCH/bin" "$SHOTS"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  echo PNG >"$SHOTS/shot.png"
  echo 'my notes' >"$SCRATCH/victim"
  stub setsid 'exec "$@"'
  stub nova-launch '[[ $1 == -- ]] && shift; echo "launch $*" >>"$CALLS"; exec "$@"'
  # satty saves its edit to --output-filename when $SCRATCH/edits is there,
  # after running $SCRATCH/meanwhile, what an app does while it is open.
  stub satty 'echo "satty $*" >>"$CALLS"; [[ ! -e $SCRATCH/meanwhile ]] || source "$SCRATCH/meanwhile"
args=("$@"); for i in "${!args[@]}"; do [[ ${args[i]} == --output-filename && -e $SCRATCH/edits ]] && echo EDITED >"${args[i + 1]}"; done; true'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  chmod -R u+w "$SCRATCH" 2>/dev/null || true
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

edit() { "$REPO_ROOT/src/cli/bin/nova-image-edit" "$@"; }

@test "an edit is saved beside the image under the next free name, the image left as it is" {
  touch "$SCRATCH/edits"
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 0 ]
  [ "$(cat "$SHOTS/shot.png")" = PNG ]
  [ "$(cat "$SHOTS/shot-2.png")" = EDITED ]
  # In a scope of its own, and satty on a copy which no app sees.
  grep -qx "launch $REPO_ROOT/src/cli/bin/nova-image-edit --in-scope $SHOTS/shot.png" "$CALLS"
  grep -qx "satty --filename $XDG_RUNTIME_DIR/nova-image-edit\.[A-Za-z0-9]\{6\}/edit/shot\.png --output-filename $XDG_RUNTIME_DIR/nova-image-edit\.[A-Za-z0-9]\{6\}/edit/shot\.png --copy-command wl-copy --disable-notifications" "$CALLS"
  grep -qx "notify -- Edited image saved $SHOTS/shot-2.png --exec nautilus --select $SHOTS/shot-2.png" "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "satty closed unsaved: nothing moved" {
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 0 ]
  [ "$(ls "$SHOTS")" = shot.png ]
  fails grep -q '^notify' "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# GIMP or Krita already open: the editor hands the file to its window over
# D-Bus and ends at once, and the copy was gone before the window opened it.
@test "an editor that ends at once and edits later: the copy is kept for it, and its edit moved in" {
  stub gimp 'echo "gimp $*" >>"$CALLS"; (/usr/bin/sleep 1.5; [[ -f $1 ]] && echo LATER >"$1") </dev/null >/dev/null 2>&1 & exit 0'
  NOVA_IMAGE_EDIT_WAIT=5 run timeout 30 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" gimp
  [ "$status" -eq 0 ]
  [ "$(cat "$SHOTS/shot-2.png")" = LATER ]
  grep -qx "notify -- Edited image saved $SHOTS/shot-2.png --exec nautilus --select $SHOTS/shot-2.png" "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# Its window keeps the image open once the first save is moved in: a second
# Overwrite wrote into a folder already gone, and was not saved.
@test "an editor that ends at once and saves twice: each save is moved in, under a name of its own" {
  stub gimp 'echo "gimp $*" >>"$CALLS"; (/usr/bin/sleep 0.5; echo FIRST >"$1"
for ((i = 0; i < 100; i++)); do [[ -e $1 ]] || break; /usr/bin/sleep 0.1; done
/usr/bin/sleep 0.5; echo SECOND >"$1") </dev/null >/dev/null 2>&1 & exit 0'
  NOVA_IMAGE_EDIT_WAIT=8 run timeout 30 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" gimp
  [ "$status" -eq 0 ]
  [ "$(cat "$SHOTS/shot-2.png")" = FIRST ]
  [ "$(cat "$SHOTS/shot-3.png")" = SECOND ]
  grep -qx "notify -- Edited image saved $SHOTS/shot-3.png --exec nautilus --select $SHOTS/shot-3.png" "$CALLS"
  [ "$(cat "$SHOTS/shot.png")" = PNG ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# Into a folder on another disk an edit is copied, and then removed by its
# name: a save the window made meanwhile, at the copy's name, went with it.
@test "a save made while the last one is moved to another disk is not lost" {
  # nova-user-dir --publish to another disk: a copy, then the file removed
  # by its name; the window saves again in between, once.
  rm "$SCRATCH/bin/nova-user-dir"
  stub nova-user-dir '[[ $1 == --publish ]] || exit 2
to=$3/$4 n=2
while [[ -e $to ]]; do to=$3/${4%.*}-$n.${4##*.} n=$((n + 1)); done
/usr/bin/cp -- "$2" "$to"
if [[ -e $SCRATCH/meanwhile ]]; then
  /usr/bin/rm -- "$SCRATCH/meanwhile"
  for edit in "$XDG_RUNTIME_DIR"/nova-image-edit.*/edit; do echo SECOND >"$edit/shot.png"; done
fi
/usr/bin/rm -f -- "$2"
echo "$to"'
  touch "$SCRATCH/meanwhile"
  stub gimp '(/usr/bin/sleep 0.5; echo FIRST >"$1") </dev/null >/dev/null 2>&1 & exit 0'
  NOVA_IMAGE_EDIT_WAIT=8 run timeout 30 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" gimp
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/meanwhile" ]
  [ "$(cat "$SHOTS/shot-2.png")" = FIRST ]
  [ "$(cat "$SHOTS/shot-3.png")" = SECOND ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "another editor that has not saved yet: the copy is kept, waited for" {
  stub gimp 'echo "gimp $*" >>"$CALLS"'
  # The stubs exec, so this is its process all along.
  "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" gimp >"$SCRATCH/out" 2>&1 &
  local pid=$! n alive=0 copy=''
  for ((n = 0; n < 50; n++)); do grep -q '^gimp' "$CALLS" 2>/dev/null && break; /usr/bin/sleep 0.1; done
  /usr/bin/sleep 1.5
  kill -0 "$pid" 2>/dev/null && alive=1
  copy=$(cat "$XDG_RUNTIME_DIR"/nova-image-edit.*/edit/shot.png 2>/dev/null) || true
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  [ "$alive" -eq 1 ]
  [ "$copy" = PNG ]
  [ "$(ls "$SHOTS")" = shot.png ]
}

# pinta, or GIMP not yet running: open until it is closed, and closed with
# nothing saved. Waited for, each such Edit left a process, the copy and the
# image in the runtime folder, until logout (recheck187).
@test "an editor open past the hand-off time, closed with nothing saved: nothing waited for" {
  stub pinta 'echo "pinta $*" >>"$CALLS"; /usr/bin/sleep 1.2'
  NOVA_IMAGE_EDIT_HANDOFF=0 run timeout 20 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" pinta
  [ "$status" -eq 0 ]
  grep -q '^pinta' "$CALLS"
  [ "$(ls "$SHOTS")" = shot.png ]
  fails grep -q '^notify' "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "an editor that hands the file on and never saves is waited for a while, not until logout" {
  stub gimp 'echo "gimp $*" >>"$CALLS"'
  NOVA_IMAGE_EDIT_WAIT=2 run timeout 20 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" gimp
  [ "$status" -eq 0 ]
  [ "$(ls "$SHOTS")" = shot.png ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# A name mistyped, or an editor since removed: nothing opened, and that was
# never said.
@test "an editor that is not there: nothing opened, and that said" {
  run timeout 20 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" no-such-editor
  [ "$status" -eq 1 ]
  grep -qx "notify -u critical -- The image was not opened The editor no-such-editor was not found, or cannot be run." "$CALLS"
  [ "$(ls "$SHOTS")" = shot.png ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# An app given Pictures that swaps the screenshot for a link before Edit is
# clicked: satty wrote its edit through it, over the file it led to.
@test "a link swapped in before Edit leaves its target intact" {
  touch "$SCRATCH/edits"
  ln -sf "$SCRATCH/victim" "$SHOTS/shot.png"
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 1 ]
  [ "$(cat "$SCRATCH/victim")" = 'my notes' ]
  fails grep -q '^satty' "$CALLS"
  grep -qx "notify -u critical -- The image was not opened $SHOTS/shot.png is not a file of its own: a link, or gone." "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "a link swapped in while it is edited is not written through" {
  touch "$SCRATCH/edits"
  echo '/usr/bin/ln -sf "$SCRATCH/victim" "$SHOTS/shot.png"' >"$SCRATCH/meanwhile"
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/victim")" = 'my notes' ]
  [ "$(cat "$SHOTS/shot-2.png")" = EDITED ]
  [[ -f $SHOTS/shot-2.png && ! -L $SHOTS/shot-2.png ]]
}

@test "an edit that cannot be moved in is kept, and where it is said" {
  touch "$SCRATCH/edits"
  chmod a-w "$SHOTS"
  run edit "$SHOTS/shot.png"
  [ "$status" -eq 1 ]
  copy=$(echo "$XDG_RUNTIME_DIR"/nova-image-edit.*/out/shot.png)
  [ "$(cat "$copy")" = EDITED ]
  grep -qx "notify -u critical -- The edited image was not saved It could not be put into $SHOTS; it is kept in $copy until you log out." "$CALLS"
}

@test "another editor gets the copy; a folder and a name given are where the edit goes" {
  stub pinta 'echo "pinta $*" >>"$CALLS"; echo PINTA >"$1"'
  mkdir "$SCRATCH/Pictures"
  run edit "$SHOTS/shot.png" pinta "$SCRATCH/Pictures" clip.png
  [ "$status" -eq 0 ]
  grep -qx "pinta $XDG_RUNTIME_DIR/nova-image-edit\.[A-Za-z0-9]\{6\}/edit/clip\.png" "$CALLS"
  [ "$(cat "$SCRATCH/Pictures/clip.png")" = PINTA ]
  [ "$(ls "$SHOTS")" = shot.png ]
  NOVA_SCREENSHOT_EDITOR=pinta run edit "$SHOTS/shot.png" ""
  [ "$(cat "$SHOTS/shot-2.png")" = PINTA ]
}

# A clipboard image goes into Pictures (nova-clipboard-open), which a new
# home does not have yet.
@test "a folder given that is not there yet is made, as Pictures for a clipboard image" {
  stub pinta 'echo PINTA >"$1"'
  run edit "$SHOTS/shot.png" pinta "$HOME/Pictures" clipboard.png
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/Pictures/clipboard.png")" = PINTA ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

# A Flatpak editor (its exported wrapper, as Flathub installs GIMP) whose
# sandbox has no $XDG_RUNTIME_DIR: it was handed a path it cannot open, and
# nothing was said.
@test "a Flatpak editor is shown the copy through the document portal, to it alone" {
  # flatpak: the app is installed, and document-export shows the file at a
  # path of the portal's, the same file.
  stub flatpak 'echo "flatpak $*" >>"$CALLS"
case $1 in
info) [[ $2 == org.example.Editor ]] ;;
document-export) f=${*: -1}; mkdir -p "$SCRATCH/doc/a1b2"; /usr/bin/ln -- "$f" "$SCRATCH/doc/a1b2/${f##*/}" && echo "$SCRATCH/doc/a1b2/${f##*/}" ;;
*) exit 1 ;;
esac'
  # The app, in its sandbox: it reaches what the portal shows it, and
  # nothing else.
  stub org.example.Editor 'echo "editor $*" >>"$CALLS"; [[ $1 == "$SCRATCH"/doc/* && -f $1 ]] || exit 1; echo FLATPAK >"$1"'
  run timeout 20 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" org.example.Editor
  [ "$status" -eq 0 ]
  [ "$(cat "$SHOTS/shot-2.png")" = FLATPAK ]
  grep -qx "flatpak document-export --transient --allow-read --allow-write --app=org.example.Editor $XDG_RUNTIME_DIR/nova-image-edit\.[A-Za-z0-9]\{6\}/edit/shot\.png" "$CALLS"
  grep -qx "editor $SCRATCH/doc/a1b2/shot.png" "$CALLS"
  # The grant goes with the copy, not at the end of the session.
  [ "$(grep '^flatpak' "$CALLS" | tail -n 1)" = "flatpak document-unexport --doc-id a1b2" ]
  # A host editor named as an app is, which Flatpak does not know, gets the
  # copy itself.
  stub org.example.Host 'echo "host $*" >>"$CALLS"; echo HOST >"$1"'
  run edit "$SHOTS/shot.png" org.example.Host
  [ "$(cat "$SHOTS/shot-3.png")" = HOST ]
  grep -qx "host $XDG_RUNTIME_DIR/nova-image-edit\.[A-Za-z0-9]\{6\}/edit/shot\.png" "$CALLS"
  [ "$(grep -c 'document-unexport' "$CALLS")" -eq 1 ]
}

@test "a Flatpak editor the portal cannot show the copy to: nothing opened, and that said" {
  stub flatpak 'echo "flatpak $*" >>"$CALLS"; [[ $1 == info ]]'
  stub org.example.Editor 'echo "editor $*" >>"$CALLS"'
  run timeout 20 "$REPO_ROOT/src/cli/bin/nova-image-edit" "$SHOTS/shot.png" org.example.Editor
  [ "$status" -eq 1 ]
  fails grep -q '^editor' "$CALLS"
  grep -qx "notify -u critical -- The image was not opened org.example.Editor could not be shown the image: the document portal did not answer." "$CALLS"
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "no image, or a name with a folder in it, is a usage error" {
  for args in "" "$SCRATCH/none.png" "--in-scope" "--in-scope $SHOTS/shot.png satty $SHOTS a/b.png"; do
    # shellcheck disable=SC2086 # the words of each case
    run edit $args
    [ "$status" -eq 2 ]
  done
  fails grep -q '^satty' "$CALLS"
}
