#!/usr/bin/env bats

# The clipboard's paste and open helpers take the history entry the shell
# picked: by its index, and only while the md5 of its key is the one sent. A
# copy made in between moves every entry down one. wl-copy and the editor are
# stubs that record what they were given.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin" "$HOME/.local/state/nova"
  stub wl-copy 'printf "wl-copy %s\n" "$(cat)" >>"$CALLS"'
  stub nova-launch-editor 'printf "editor %s\n" "$(cat "$1")" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$PATH"
  # The shell picked "picked" at index 0; a copy since put "newer" before it.
  jq -n '[{type: "text", text: "newer"}, {type: "text", text: "picked"}]' \
    >"$HOME/.local/state/nova/clipboard-history.json"
  picked=$(printf 'text:picked' | md5sum | cut -d' ' -f1)
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "paste: an entry moved since it was picked is not taken" {
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-paste-text" --copy-only --history-index 0 --history-md5 "$picked"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "paste: the entry picked, where it still is" {
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-paste-text" --copy-only --history-index 1 --history-md5 "$picked"
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = 'wl-copy picked' ]
}

paste() { "$REPO_ROOT/src/cli/bin/nova-clipboard-paste-text" "$@"; }

@test "paste: a history entry is copied and pasted with Shift+Insert, and --copy-only only copies" {
  stub wtype 'printf "wtype %s\n" "$*" >>"$CALLS"'
  paste --history-index 1
  paste --copy-only --history-index 0
  [ "$(cat "$CALLS")" = "$(printf '%s\n' 'wl-copy picked' 'wtype -M shift -k Insert -m shift' 'wl-copy newer')" ]
}

@test "paste: no entry named, no text entry there, or a word it does not know fails with nothing copied" {
  stub wtype 'printf "wtype %s\n" "$*" >>"$CALLS"'
  jq -n '[{type: "image", path: "/tmp/x.png"}, {type: "text", text: 3}]' \
    >"$HOME/.local/state/nova/clipboard-history.json"
  for args in "" "--copy-only" "some text" "--history-index x" "--history-index 0" "--history-index 1" "--history-index 5" "--history-index"; do
    # shellcheck disable=SC2086 # the words of each case
    run paste $args
    [ "$status" -eq 1 ]
  done
  [ ! -e "$CALLS" ]
}

@test "paste: pasting into nothing is no error" {
  stub wtype 'exit 1'
  run paste --history-index 1
  [ "$status" -eq 0 ]
}

@test "open: an entry moved since it was picked is not opened, the one picked is" {
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0 --history-md5 "$picked"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 1 --history-md5 "$picked"
  [ "$(cat "$CALLS")" = 'editor picked' ]
}

@test "open: of a text with web addresses, the first is opened in the browser" {
  stub nova-launch-browser 'printf "browser %s|" "$@" >>"$CALLS"'
  # Two on one line: the browser was once given both, as one argument.
  jq -n '[{type: "text", text: "see https://example.com/a?b=1 and http://two.org"}]' \
    >"$HOME/.local/state/nova/clipboard-history.json"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = 'browser https://example.com/a?b=1|' ]
}

@test "open: a text that is only a domain and a path is opened as https" {
  stub nova-launch-browser 'printf "browser %s|" "$@" >>"$CALLS"'
  jq -n '[{type: "text", text: "  example.org/docs  "}]' >"$HOME/.local/state/nova/clipboard-history.json"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0
  [ "$(cat "$CALLS")" = 'browser https://example.org/docs|' ]
}

# The image's own folder is the history's, whose files go with their entries:
# an edit saved goes into Pictures, under the time it was opened.
@test "open: an image is edited, an edit saved going into Pictures" {
  stub nova-image-edit 'printf "edit %s|" "$@" >>"$CALLS"'
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  echo PNG >"$SCRATCH/abc.png"
  jq -n --arg path "$SCRATCH/abc.png" '[{type: "image", path: $path}]' >"$HOME/.local/state/nova/clipboard-history.json"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") =~ ^edit\ $SCRATCH/abc\.png\|edit\ \|edit\ $HOME/Pictures\|edit\ clipboard-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.png\|$ ]]
}

@test "open: a text goes to the editor from a file of its own, which --forget takes away, and nothing else" {
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 1
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "editor picked" ]
  local dir=$HOME/.local/state/nova/clipboard-open
  # Named for its text's md5.
  [ "$(find "$dir" -name "clipboard.$(printf picked | md5sum | cut -d' ' -f1).??????.txt" -type f | wc -l)" -eq 1 ]
  # Beside it, what is not its own: kept, and a link's target untouched.
  printf mine >"$dir/notes.txt"
  printf mine >"$SCRATCH/elsewhere.txt"
  ln -s "$SCRATCH/elsewhere.txt" "$dir/clipboard.abcdef.txt"
  # An older Nova's, with no md5 in its name, goes too.
  printf old >"$dir/clipboard.ghijkl.txt"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --forget
  [ "$status" -eq 0 ]
  [ "$(ls -A "$dir")" = notes.txt ]
  [ "$(cat "$SCRATCH/elsewhere.txt")" = mine ]
  # None made yet, or the folder gone: nothing to do.
  rm -r "$dir"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --forget
  [ "$status" -eq 0 ]
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --forget --history-index 0
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-clipboard-open "* ]]
}

@test "open: a Clear history while the text's file is written leaves no file, and nothing is opened" {
  local dir=$HOME/.local/state/nova/clipboard-open
  # The shell's Clear comes as the file is made: the history emptied, and
  # --forget run, before the text is written.
  stub mktemp '/usr/bin/printf "[]\n" >"$XDG_STATE_HOME/nova/clipboard-history.json"
"$REPO_ROOT/src/cli/bin/nova-clipboard-open" --forget
exec /usr/bin/mktemp "$@"'
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 1 --history-md5 "$picked"
  [ "$status" -ne 0 ]
  [ ! -e "$CALLS" ]
  [ -z "$(ls -A "$dir")" ]
  # A copy meanwhile only moves the entry down: it is opened.
  jq -n '[{type: "text", text: "picked\n\n"}]' >"$XDG_STATE_HOME/nova/clipboard-history.json"
  stub mktemp '/usr/bin/jq -c "[{type: \"text\", text: \"newest\"}] + ." "$XDG_STATE_HOME/nova/clipboard-history.json" >"$XDG_STATE_HOME/nova/h.json"
/usr/bin/mv -f "$XDG_STATE_HOME/nova/h.json" "$XDG_STATE_HOME/nova/clipboard-history.json"
exec /usr/bin/mktemp "$@"'
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "editor picked" ]
  [ "$(jq -r '.[0].text' "$XDG_STATE_HOME/nova/clipboard-history.json")" = newest ]
  [ "$(find "$dir" -name 'clipboard.*.??????.txt' -type f | wc -l)" -eq 1 ]
}

@test "open: --prune takes away the texts of entries the history no longer holds, but one made in the last minute" {
  local dir=$HOME/.local/state/nova/clipboard-open
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 0
  [ "$status" -eq 0 ]
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --history-index 1
  [ "$status" -eq 0 ]
  local newer picked_sum
  newer=$(printf newer | md5sum | cut -d' ' -f1) picked_sum=$(printf picked | md5sum | cut -d' ' -f1)
  touch -d '2 minutes ago' "$dir"/clipboard.*.txt
  # Beside them: a link to a file not Nova's, what is not its own, and a
  # text made this minute, which an Open may be writing still.
  printf mine >"$SCRATCH/elsewhere.txt"
  ln -s "$SCRATCH/elsewhere.txt" "$dir/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt"
  touch -h -d '2 minutes ago' "$dir/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt"
  printf mine >"$dir/notes.txt"
  touch -d '2 minutes ago' "$dir/notes.txt"
  printf fresh >"$dir/clipboard.fedcba9876543210fedcba9876543210.abcdef.txt"
  # "newer" deleted from the history: the shell names "picked" alone.
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --prune "$picked_sum" 'not-an-md5'
  [ "$status" -eq 0 ]
  [ -z "$(find "$dir" -name "clipboard.$newer.*")" ]
  [ "$(find "$dir" -name "clipboard.$picked_sum.??????.txt" -type f | wc -l)" -eq 1 ]
  [ ! -L "$dir/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt" ]
  [ "$(cat "$SCRATCH/elsewhere.txt")" = mine ]
  [ -e "$dir/notes.txt" ]
  [ -e "$dir/clipboard.fedcba9876543210fedcba9876543210.abcdef.txt" ]
  # None held: every text but this minute's goes.
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --prune
  [ "$status" -eq 0 ]
  [ "$(ls -A "$dir" | sort | tr '\n' ' ')" = "clipboard.fedcba9876543210fedcba9876543210.abcdef.txt notes.txt " ]
  # No folder, or a link in its place: nothing to do, nothing followed.
  rm -r "$dir"
  mkdir "$SCRATCH/other"
  printf mine >"$SCRATCH/other/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt"
  touch -d '2 minutes ago' "$SCRATCH/other/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt"
  ln -s "$SCRATCH/other" "$dir"
  run "$REPO_ROOT/src/cli/bin/nova-clipboard-open" --prune
  [ "$status" -eq 0 ]
  [ -e "$SCRATCH/other/clipboard.0123456789abcdef0123456789abcdef.abcdef.txt" ]
}
