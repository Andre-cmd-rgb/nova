#!/usr/bin/env bats

# nova-capture-screenshot: where a screenshot goes for each action, the
# notification that opens it to edit, hardware cursors while it is taken, and
# the freeze ended after; and that what it saves into Pictures is never read
# there again by its name, nor written through a link put there.
# nova-capture-region, grim, wl-copy, hyprctl, pidof, nova-session-pgrep and
# the notification are stubs that log; the picker's freeze is a sleep.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$SCRATCH/bin" "$HOME/.config"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  echo 'XDG_PICTURES_DIR="$HOME/Shots"' >"$HOME/.config/user-dirs.dirs"
  echo '10,10 300x200' >"$SCRATCH/region"
  # The freeze writes nowhere, as the picker's does: holding the picker's
  # output open, it would keep the command reading for a region until it ended.
  stub nova-capture-region 'if [[ $1 == --thaw ]]; then echo "thaw" >>"$CALLS"; kill "$2"; exit; fi
sleep 30 >/dev/null 2>&1 & echo $! >"$SCRATCH/freezer"; echo $!; cat "$SCRATCH/region"; echo "region $*" >>"$CALLS"'
  stub grim 'echo "grim $*" >>"$CALLS"; if [[ $3 == - ]]; then echo PNG; else echo PNG >"$3"; fi'
  stub wl-copy 'echo "wl-copy $* $(cat)" >>"$CALLS"'
  stub hyprctl 'case $1 in getoption) echo "{\"int\": 1}" ;; *) echo "hyprctl $*" >>"$CALLS" ;; esac'
  stub pidof '[[ $* == "-q slurp" && -e $SCRATCH/slurp-up ]]'
  stub nova-session-pgrep '[[ -e $SCRATCH/slurp-up ]] && echo "signal $*" >>"$CALLS"'
  # The minute the notification's picture is kept is said, and made short.
  stub sleep 'if [[ $1 == 60 ]]; then echo "linger $1" >>"$CALLS"; set -- 0.1; fi; exec /usr/bin/sleep "$@"'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  if [[ -s $SCRATCH/freezer ]]; then kill "$(cat "$SCRATCH/freezer")" 2>/dev/null || true; fi
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

shot() { "$REPO_ROOT/src/cli/bin/nova-capture-screenshot" "$@"; }

@test "a screenshot is saved to Pictures, put on the clipboard, and said, to edit" {
  run shot
  [ "$status" -eq 0 ]
  [[ $output =~ ^$HOME/Shots/screenshot-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.png$ ]]
  file=$output
  [ "$(cat "$file")" = PNG ]
  grep -qx 'region smart --keep-freeze' "$CALLS"
  # Taken in a folder of its own, which no app sees, and moved into Pictures.
  grep -qx "grim -g 10,10 300x200 $XDG_RUNTIME_DIR/nova-screenshot\.[A-Za-z0-9]\{6\}/${file##*/}" "$CALLS"
  grep -qx 'wl-copy --type image/png PNG' "$CALLS"
  grep -qx "notify --image $XDG_RUNTIME_DIR/nova-screenshot\.[A-Za-z0-9]\{6\}/shown\.png -- Screenshot saved to clipboard and file Edit with Super + Alt + , (or click this) --exec nova-image-edit $file satty" "$CALLS"
  grep -qx "notify Created screenshot directory: $HOME/Shots -t 2000" "$CALLS"
  # The still goes as soon as grim has it, and once.
  [ "$(grep -A1 '^grim' "$CALLS" | tail -1)" = thaw ]
  [ "$(grep -c '^thaw' "$CALLS")" -eq 1 ]
  # The folder goes a minute after, once the shell has surely copied the
  # notification's picture.
  for _ in {1..40}; do [[ -n $(ls -A "$XDG_RUNTIME_DIR") ]] || break; sleep 0.1; done
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
  grep -qx 'linger 60' "$CALLS"
}

# An app given Pictures (an image editor, a chat app's "save to Pictures")
# that swaps the screenshot for a link the moment it is there, or puts links
# at the names it will have: bash/p6 of the path sweep put ~/.ssh's key on
# the clipboard that way. Here it swaps at the thaw, right after grim, and
# again once the file is in Pictures.
plant_swaps() {
  echo 'secret key' >"$SCRATCH/secret"
  # The link setup made, taken away: a stub written there would go through it.
  rm -f "$SCRATCH/bin/nova-user-dir"
  stub nova-capture-region 'if [[ $1 == --thaw ]]; then echo "thaw" >>"$CALLS"; kill "$2"; swap; exit; fi
sleep 30 >/dev/null 2>&1 & echo $! >"$SCRATCH/freezer"; echo $!; cat "$SCRATCH/region"; echo "region $*" >>"$CALLS"'
  stub nova-user-dir '"$REPO_ROOT/src/cli/bin/nova-user-dir" "$@"; status=$?; [[ $1 != --publish ]] || swap; exit $status'
  # The swap the stubs run, as such an app would make it.
  cat >"$SCRATCH/swap" <<'SWAP'
swap() {
  local f
  for f in "$HOME"/Shots/screenshot-*.png; do
    [[ -f $f && ! -L $f ]] || continue
    /usr/bin/ln -sf "$SCRATCH/secret" "$f.l" && /usr/bin/mv -f "$f.l" "$f"
    echo "swapped ${f##*/}" >>"$CALLS"
  done
}
SWAP
  sed -i "2i source $SCRATCH/swap" "$SCRATCH/bin/nova-capture-region" "$SCRATCH/bin/nova-user-dir"
}

@test "a screenshot swapped for a link in Pictures: the clipboard and the notification have the screenshot" {
  plant_swaps
  run shot
  [ "$status" -eq 0 ]
  grep -q '^swapped screenshot-' "$CALLS"
  grep -qx 'wl-copy --type image/png PNG' "$CALLS"
  fails grep -q 'secret key' "$CALLS"
  fails grep -q "^notify --image $HOME/" "$CALLS"
}

@test "a link at the name a screenshot will have is not written through: it gets another name" {
  echo 'my notes' >"$SCRATCH/victim"
  mkdir -p "$HOME/Shots"
  # The clock stood still: the name it will have is known, not raced on a
  # busy machine.
  stub date 'if [[ $* == "+%Y-%m-%d_%H-%M-%S" ]]; then echo 2026-12-05_10-00-00; else exec /usr/bin/date "$@"; fi'
  ln -s "$SCRATCH/victim" "$HOME/Shots/screenshot-2026-12-05_10-00-00.png"
  run shot region save
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/victim")" = 'my notes' ]
  [[ $output == "$HOME"/Shots/screenshot-2026-12-05_10-00-00-2.png && -f $output && ! -L $output ]]
  [ "$(cat "$output")" = PNG ]
}

# A full disk, or a folder it cannot write: the screenshot was taken and
# removed with its folder.
@test "a screenshot that cannot be put into Pictures is kept, on the clipboard, and where is said" {
  mkdir -p "$HOME/Shots"
  chmod a-w "$HOME/Shots"
  run shot
  chmod u+w "$HOME/Shots"
  [ "$status" -eq 1 ]
  kept=$(echo "$XDG_RUNTIME_DIR"/nova-screenshot.*/screenshot-*.png)
  [ "$(cat "$kept")" = PNG ]
  grep -qx 'wl-copy --type image/png PNG' "$CALLS"
  grep -qx "notify -u critical -- The screenshot could not be saved in $HOME/Shots It is on the clipboard, and kept in $kept until you log out. --exec nautilus --select $kept" "$CALLS"
  fails grep -q -- '--exec nova-image-edit' "$CALLS"
  # save alone says the same, without the clipboard.
  : >"$CALLS"
  chmod a-w "$HOME/Shots"
  run shot region save
  chmod u+w "$HOME/Shots"
  [ "$status" -eq 1 ]
  grep -q "^notify -u critical -- The screenshot could not be saved in $HOME/Shots It is kept in $XDG_RUNTIME_DIR/nova-screenshot\.[A-Za-z0-9]\{6\}/screenshot-.*\.png until you log out\. --exec nautilus --select " "$CALLS"
  fails grep -q '^wl-copy' "$CALLS"
}

@test "hardware cursors while it is taken, the setting put back after, and the freeze ended" {
  shot region save
  [ "$(grep '^hyprctl' "$CALLS")" = 'hyprctl eval hl.config({ cursor = { no_hardware_cursors = 0 } })
hyprctl eval hl.config({ cursor = { no_hardware_cursors = 1 } })' ]
  # Ended: gone, or dead and not collected yet. The freeze is no child of the
  # command's, so it cannot wait for it, and in a container nothing may ever
  # collect it: a process that is dead still answers kill -0.
  local pid state=running
  pid=$(cat "$SCRATCH/freezer")
  for _ in {1..50}; do
    state=$(awk '{ print $3 }' "/proc/$pid/stat" 2>/dev/null || true)
    [[ -n $state && $state != Z ]] || break
    sleep 0.1
  done
  [[ -z $state || $state == Z ]]
}

@test "copy puts it on the clipboard only; save saves it only" {
  run shot windows copy
  [ -z "$output" ]
  grep -qx 'region windows --keep-freeze' "$CALLS"
  grep -qx 'wl-copy --type image/png PNG' "$CALLS"
  fails grep -q '^notify Screenshot' "$CALLS"
  [ -z "$(ls -A "$HOME/Shots" 2>/dev/null)" ]
  : >"$CALLS"
  run shot fullscreen save
  [ -f "$output" ]
  fails grep -q -e '^wl-copy' -e '^notify Screenshot' "$CALLS"
}

@test "--editor names the editor the notification opens, wherever it is" {
  shot --editor=pinta region
  grep -q -- '--exec nova-image-edit .* pinta$' "$CALLS"
  grep -qx 'region region --keep-freeze' "$CALLS"
}

@test "a pick given up takes nothing" {
  : >"$SCRATCH/region"
  run shot
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  fails grep -q -e '^grim' -e '^notify Screenshot' "$CALLS"
}

@test "PRINT again while the picker is up puts it away" {
  touch "$SCRATCH/slurp-up"
  run shot
  [ "$status" -eq 0 ]
  grep -qx 'signal --signal TERM -x slurp' "$CALLS"
  fails grep -q '^region' "$CALLS"
}
