#!/usr/bin/env bats

# What the clipboard picker does with an entry: it is pasted, copied or opened;
# and the emoji picker, which pastes. wl-copy, Hyprland, the editor and the
# browser are stubs that write down what they are given.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin" "$HOME"
  stub wl-copy 'printf "wl-copy %s<%s>\n" "$*" "$(cat; echo .)" >>"$CALLS"'
  stub hyprctl '[[ $1 == activewindow ]] && exec cat "${CALLS%/*}/window"; until [[ -s $CALLS ]]; do sleep 0.01; done; sed -E "s/.*mods = \"(.*)\", key = \"(.*)\", state = \"(.*)\".*/\1+\2 \3/" <<<"$2" >>"$CALLS"'
  active 0xa
  stub nova-launch-editor 'printf "editor <%s>\n" "$(cat "$1")" >>"$CALLS"'
  stub nova-launch-browser 'printf "browser %s\n" "$@" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  file=$SCRATCH/run/nova/clipboard/abc.txt
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# The window Hyprland says is active.
active() { # address [tag]
  printf '{"address": "%s", "tags": ["%s"]}' "$1" "${2:-}" >"$SCRATCH/window"
}

# The editor is not waited for.
edited() { # times
  for ((i = 0; i < 100; i++)); do
    [[ $(grep -c '^editor' "$CALLS" 2>/dev/null) != "$1" ]] || return 0
    sleep 0.05
  done
  return 1
}

@test "paste: the text is copied as it is, last newline and all, then pasted" {
  nova-clipboard-paste < <(printf 'two\n lines\n')
  [ "$(<"$CALLS")" = $'wl-copy <two\n lines\n.>\nCTRL+V down\nCTRL+V up' ]
}

@test "paste: a terminal is given its own keys, which paste the clipboard and not what is selected" {
  for tag in terminal 'terminal*'; do
    active 0xa "$tag"
    nova-clipboard-paste <<<"text"
    [ "$(sed 1,2d "$CALLS")" = $'CTRL SHIFT+V down\nCTRL SHIFT+V up' ]
    rm "$CALLS"
  done
}

@test "paste: no key is pressed but in the window the picker was opened over" {
  nova-clipboard-paste --into a <<<"text"
  [ "$(sed 1,2d "$CALLS")" = $'CTRL+V down\nCTRL+V up' ]
  rm "$CALLS"
  nova-clipboard-paste --into b <<<"text"
  echo '{}' >"$SCRATCH/window"
  nova-clipboard-paste <<<"text"
  [ "$(<"$CALLS")" = $'wl-copy <text\n.>\nwl-copy <text\n.>' ]
}

@test "paste: a picture or files are copied as their type, and --copy-only pastes nothing" {
  echo PNG >"$SCRATCH/p.png"
  nova-clipboard-paste --copy-only image/png "$SCRATCH/p.png"
  nova-clipboard-paste --copy-only text/uri-list < <(printf 'file:///a')
  [ "$(<"$CALLS")" = $'wl-copy --type image/png<PNG\n.>\nwl-copy --type text/uri-list<file:///a.>' ]
  run nova-clipboard-paste image/png "$SCRATCH/p.png" more
  [ "$status" -eq 2 ]
}

@test "paste: with no Hyprland to paste with it is copied, and no error" {
  stub hyprctl 'exit 1'
  run nova-clipboard-paste <<<"text"
  [ "$status" -eq 0 ]
  [ "$(<"$CALLS")" = $'wl-copy <text\n.>' ]
}

@test "open: a line with a web address, or that is one, goes to the browser" {
  nova-clipboard-open text "$file" <<<"see https://example.com/a?b=1 and http://two.org"
  nova-clipboard-open text "$file" <<<"  example.org/docs  "
  [ "$(<"$CALLS")" = $'browser https://example.com/a?b=1\nbrowser https://example.org/docs' ]
  [ ! -e "$file" ]
}

@test "open: any other text is edited, in the file named, where what was made of it before stays" {
  nova-clipboard-open text "$file" <<<$'a note\nwith https://example.com in it'
  edited 1
  echo changed >>"$file"
  nova-clipboard-open text "$file" <<<$'a note\nwith https://example.com in it'
  edited 2
  [ "$(<"$CALLS")" = $'editor <a note\nwith https://example.com in it>\neditor <a note\nwith https://example.com in it\nchanged>' ]
  [ "$(stat -c %a "${file%/*}")" = 700 ]
}

@test "open: it ends while the text is still open, or nothing could be pasted until then" {
  stub nova-launch-editor 'echo "editor $$" >>"$CALLS"; exec sleep 60'
  timeout 10 nova-clipboard-open text "$file" <<<"a note" 3>&-
  edited 1
  kill "$(sed -n 's/^editor //p' "$CALLS")"
}

# The picture is the history's, and goes with its entry.
@test "open: a picture is edited, what is made of it going into Pictures" {
  stub nova-image-edit 'printf "edit %s|" "$@" >>"$CALLS"'
  echo PNG >"$SCRATCH/abc.png"
  nova-clipboard-open image "$SCRATCH/abc.png"
  [[ $(<"$CALLS") =~ ^edit\ $SCRATCH/abc\.png\|edit\ \|edit\ $HOME/Pictures\|edit\ clipboard-[0-9-]{10}_[0-9-]{8}\.png\|$ ]]
  run nova-clipboard-open image "$SCRATCH/gone.png"
  [ "$status" -eq 1 ]
}

@test "open: anything else is a usage error" {
  run nova-clipboard-open "$file"
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-clipboard-open "* ]]
}

# ---------------------------------------------------------------- an emoji

# A clipboard with <types> on it, whose contents are "kept <type>".
holds() { # type...
  printf '%s\n' "$@" >"$SCRATCH/types"
  stub wl-paste 'if [[ $* == *--list-types* ]]; then cat "${CALLS%/*}/types"; else echo "asked $*" >>"$CALLS.asked"; printf "kept %s" "${@: -1}"; fi'
  stub wl-copy 'printf "wl-copy %s<%s>\n" "$*" "$(cat; echo .)" >>"$CALLS"; if [[ $* == *--foreground* ]]; then exec sleep 60; fi'
}

@test "emoji: it is pasted, and what was on the clipboard is there again" {
  emoji=$'wl-copy --type text/plain --sensitive --foreground<😺.>\nCTRL SHIFT+V down\nCTRL SHIFT+V up'
  active 0xa 'terminal*'
  holds text/html text/plain UTF8_STRING
  nova-menu-emoji-insert 😺 a
  [ "$(<"$CALLS")" = "$emoji"$'\nwl-copy --type text/plain<kept text/plain.>' ]
  rm "$CALLS"
  holds text/plain 'text/plain;charset=utf-8' text/uri-list
  nova-menu-emoji-insert 😺
  [ "$(<"$CALLS")" = "$emoji"$'\nwl-copy --type text/uri-list<kept text/uri-list.>' ]
  rm "$CALLS"
  holds text/html image/png
  nova-menu-emoji-insert 😺
  [ "$(<"$CALLS")" = "$emoji"$'\nwl-copy --type image/png<kept image/png.>' ]
  [ -z "$(ls "$XDG_RUNTIME_DIR")" ]
}

@test "emoji: no key is pressed but in the window the picker was opened over" {
  holds text/plain
  nova-menu-emoji-insert 😺 b
  [ "$(grep -c '^CTRL' "$CALLS")" -eq 0 ]
}

@test "emoji: a password on the clipboard is neither read nor put back" {
  holds text/plain x-kde-passwordManagerHint
  nova-menu-emoji-insert 😺
  [ "$(grep -c '^wl-copy' "$CALLS")" -eq 1 ]
  [ ! -e "$CALLS.asked" ]
}
