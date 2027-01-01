#!/usr/bin/env bats

# nova-clipboard-capture (src/shell/clipboard), which wl-paste runs at every
# copy: an entry for a text or a picture, nothing for a password. wl-paste is a
# stub that lists the types in $SCRATCH/types, and says that it was asked.

load ../test_helper

# Built once for these, as `cargo test` builds only its tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-clipboard-capture)
  else
    # Without cargo, one left in target/ would be of other code.
    export NOVA_CAPTURE_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_CAPTURE_UNBUILT:-} ]] || needs "cargo, to build nova-clipboard-capture"
  setup_scratch
  export XDG_STATE_HOME=$SCRATCH/state
  store=$XDG_STATE_HOME/nova/clipboard-images
  mkdir -p "$SCRATCH/bin" "$XDG_STATE_HOME/nova"
  ln -s "${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-clipboard-capture" "$SCRATCH/bin/capture"
  : >"$SCRATCH/types"
  printf '#!/bin/bash\necho "$*" >>"%s/asked"\n[[ $* == --list-types ]] || { printf "file:///home/a%%%%20b.txt\\r\\nfile:///c\\r\\n"; exit; }\ncat "%s/types"\n' "$SCRATCH" "$SCRATCH" >"$SCRATCH/bin/wl-paste"
  chmod +x "$SCRATCH/bin/wl-paste"
  export PATH="$SCRATCH/bin:$PATH" CLIPBOARD_STATE=data
}

teardown() { teardown_scratch; }

png() { printf '\x89PNG\r\n\x1a\n%s' "$1"; }

@test "a text copied is an entry, and no other program is started for it" {
  run capture text <<<$'a "quoted"\ttext'
  [ "$(jq -j .text <<<"$output"; echo .)" = $'a "quoted"\ttext\n.' ]
  [ "$(jq -r .type <<<"$output")" = text ]
  [ "${#lines[@]}" -eq 1 ]
  [ ! -e "$SCRATCH/asked" ]
  run capture text <<<"   "
  [ -z "$output" ]
}

@test "a password is no entry, by wl-paste's word for the copy or by the types offered" {
  CLIPBOARD_STATE=sensitive run capture text <<<"hunter2"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  CLIPBOARD_STATE=sensitive run capture image < <(png secret)
  [ -z "$output" ]
  unset CLIPBOARD_STATE
  printf 'text/plain\nx-kde-passwordManagerHint\n' >"$SCRATCH/types"
  run capture text <<<"hunter2"
  [ -z "$output" ]
  printf 'image/png\nx-kde-passwordManagerHint\n' >"$SCRATCH/types"
  run capture image < <(png secret)
  [ -z "$output" ]
  [ ! -e "$store" ]
  printf 'text/plain\n' >"$SCRATCH/types"
  run capture text <<<"public"
  [ "$(jq -r .text <<<"$output")" = public ]
}

@test "a picture is a file, and its entry names it; what is no PNG is none" {
  printf 'image/png\ntext/html\n' >"$SCRATCH/types"
  run capture image < <(png one)
  path=$(jq -r 'select(.type == "image").path' <<<"$output")
  [[ $path == "$store"/*.png ]]
  cmp "$path" <(png one)
  run capture image < <(png one)
  [ "$(jq -r .path <<<"$output")" = "$path" ]
  run capture image <<<'<svg xmlns="http://www.w3.org/2000/svg"/>'
  [ -z "$output" ]
  [ "$(ls "$store" | wc -l)" -eq 1 ]
}

@test "a copy in two forms is one entry: a browser's picture not its HTML, a spreadsheet's cells not their picture" {
  printf 'text/html\nimage/png\n' >"$SCRATCH/types"
  run capture text <<<'<img src="https://example.org/cat.png">'
  [ -z "$output" ]
  printf 'text/plain;charset=utf-8\ntext/html\nimage/png\n' >"$SCRATCH/types"
  run capture text <<<'<b>HTML copied as text</b>'
  [ -n "$output" ]
  run capture image < <(png cells)
  [ -z "$output" ]
}

@test "files copied in a file manager are files again, however it writes them as text" {
  printf 'text/uri-list\ntext/plain;charset=utf-8\n' >"$SCRATCH/types"
  for text in "/home/a b.txt /c" $'file:///home/a b.txt\nfile:///c'; do
    run capture text < <(printf %s "$text")
    [ "$(jq -r .text <<<"$output")" = $'file:///home/a%20b.txt\nfile:///c' ]
  done
  printf 'text/plain\n' >"$SCRATCH/types"
  run capture text < <(printf /usr/bin/env)
  [ "$(jq -r .text <<<"$output")" = /usr/bin/env ]
}

@test "a text over 1 MiB is no entry, and is read to its end" {
  run bash -c 'head -c 1048576 /dev/zero | tr "\0" a | capture text | jq ".text | length"'
  [ "$output" = 1048576 ]
  # The writer of 4 MiB is never told that the pipe broke.
  run bash -c 'head -c 4194304 /dev/zero | capture text; echo "${PIPESTATUS[*]}"'
  [ "$output" = "0 0" ]
}

@test "tidy deletes the pictures the history does not name" {
  named=$(capture image < <(png named) | jq -r .path)
  capture image < <(png left) >/dev/null
  printf '[{"type":"image","path":"%s"}]\n' "$named" >"$XDG_STATE_HOME/nova/clipboard-history.json"
  run capture tidy
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(ls "$store")" = "${named##*/}" ]
}

@test "what was copied is for its owner alone, what an older Nova kept too" {
  history=$XDG_STATE_HOME/nova/clipboard-history.json
  umask 022
  capture image < <(png one) >/dev/null
  [ "$(stat -c %a "$store")" = 700 ]
  rm -r "$store"
  capture tidy
  [ "$(stat -c %a "$store" "$history" | paste -sd' ')" = "700 600" ]
  chmod 755 "$store"
  echo '[{"type":"text","text":"kept"}]' >"$history"
  chmod 644 "$history"
  capture tidy
  [ "$(stat -c %a "$store" "$history" | paste -sd' ')" = "700 600" ]
  [ "$(jq -r '.[].text' "$history")" = kept ]
}

@test "anything else is a usage error" {
  for words in "" "image/png" "text more"; do
    # shellcheck disable=SC2086 # the words of each case
    run capture $words
    [ "$status" -eq 2 ]
  done
}
