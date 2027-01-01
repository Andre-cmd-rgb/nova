#!/usr/bin/env bats

# What the clipboard picker does with an entry: it is pasted, copied or opened.
# wl-copy, the editor and the browser are stubs that write down what they are
# given.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin" "$HOME"
  stub wl-copy 'printf "wl-copy %s<%s>\n" "$*" "$(cat; echo .)" >>"$CALLS"'
  stub wtype 'printf "wtype %s\n" "$*" >>"$CALLS"'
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
  [ "$(<"$CALLS")" = $'wl-copy <two\n lines\n.>\nwtype -M shift -k Insert -m shift' ]
}

@test "paste: a picture or files are copied as their type, and --copy-only pastes nothing" {
  echo PNG >"$SCRATCH/p.png"
  nova-clipboard-paste --copy-only image/png "$SCRATCH/p.png"
  nova-clipboard-paste --copy-only text/uri-list < <(printf 'file:///a')
  [ "$(<"$CALLS")" = $'wl-copy --type image/png<PNG\n.>\nwl-copy --type text/uri-list<file:///a.>' ]
  run nova-clipboard-paste image/png "$SCRATCH/p.png" more
  [ "$status" -eq 2 ]
}

@test "paste: pasting into nothing is no error" {
  stub wtype 'exit 1'
  run nova-clipboard-paste <<<"text"
  [ "$status" -eq 0 ]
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
  stub wtype 'until [[ -s $CALLS ]]; do sleep 0.01; done; printf "wtype %s\n" "$*" >>"$CALLS"'
}

@test "emoji: it is pasted, and what was on the clipboard is there again" {
  emoji=$'wl-copy --type text/plain --sensitive --foreground<😺.>\nwtype -M shift -k Insert -m shift'
  holds text/html text/plain UTF8_STRING
  nova-menu-emoji-insert 😺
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

@test "emoji: a password on the clipboard is neither read nor put back" {
  holds text/plain x-kde-passwordManagerHint
  nova-menu-emoji-insert 😺
  [ "$(grep -c '^wl-copy' "$CALLS")" -eq 1 ]
  [ ! -e "$CALLS.asked" ]
}
