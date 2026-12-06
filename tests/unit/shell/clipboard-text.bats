#!/usr/bin/env bats

# Clipboard text as the history keeps it: nova-clipboard-capture
# (src/shell/clipboard), which the text watcher runs at every copy and
# capture.sh hands text to, prints an entry for what was copied, the same
# line, byte for byte, as the Perl that did it before (clipboard-capture.pl,
# its reference, on a corpus of copies); none for text too big to hold, nor
# for a password an app marks. wl-paste is a stub that lists the types in
# $SCRATCH/types, and says when it was asked.

load ../test_helper

plugin="$REPO_ROOT/src/shell/plugins/clipboard"
reference="$BATS_TEST_DIRNAME/clipboard-capture.pl"

# Built once for these, as `cargo test` builds only its tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-clipboard-capture)
  else
    # Without cargo, a nova-clipboard-capture left in target/ would be of
    # other code.
    export NOVA_CAPTURE_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_CAPTURE_UNBUILT:-} ]] || needs "cargo, to build nova-clipboard-capture"
  setup_scratch
  export XDG_STATE_HOME=$SCRATCH/state
  mkdir -p "$SCRATCH/bin"
  ln -s "${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-clipboard-capture" "$SCRATCH/bin/nova-clipboard-capture"
  : >"$SCRATCH/types"
  cat >"$SCRATCH/bin/wl-paste" <<STUB
#!/bin/bash
echo "\$*" >>"$SCRATCH/asked"
[[ \$* == --list-types ]] && /usr/bin/cat "$SCRATCH/types"
exit 0
STUB
  chmod +x "$SCRATCH/bin/wl-paste"
  export PATH="$SCRATCH/bin:$PATH"
  unset CLIPBOARD_STATE
}

teardown() { teardown_scratch; }

@test "text copied is an entry" {
  run "$plugin/capture.sh" text <<<"hello"
  [ "$output" = '{"type":"text","text":"hello\n"}' ]
  CLIPBOARD_STATE=data run nova-clipboard-capture text <<<"hello"
  [ "$output" = '{"type":"text","text":"hello\n"}' ]
}

@test "text over 1 MiB is no entry, and 1 MiB itself still is; the copy is read to its end either way" {
  run bash -c "head -c \$((1 << 20)) /dev/zero | tr '\\0' a | '$plugin/capture.sh' text"
  [ "$(jq -r '.text | length' <<<"$output")" = $((1 << 20)) ]
  run bash -c "head -c \$(((1 << 20) + 1)) /dev/zero | tr '\\0' a | '$plugin/capture.sh' text"
  [ -z "$output" ]
  # Read to its end, so that the app it is copied from is not cut off: the
  # writer of 4 MiB is never told the pipe broke.
  run bash -c "head -c \$((4 << 20)) /dev/zero | CLIPBOARD_STATE=data nova-clipboard-capture text; echo \"\${PIPESTATUS[*]}\""
  [ "$output" = "0 0" ]
}

# Perl is Nova's own dependency (nova-menu-select), so is never missing.
@test "the entry is the Perl's, byte for byte, for every copy of the corpus" {
  mkdir "$SCRATCH/copies" "$SCRATCH/perl" "$SCRATCH/rust"
  perl "$reference" corpus "$SCRATCH/copies"
  perl "$reference" lines "$SCRATCH/perl" "$SCRATCH"/copies/*
  local copy name differing=()
  for copy in "$SCRATCH"/copies/*; do
    name=${copy##*/}
    CLIPBOARD_STATE=data nova-clipboard-capture text <"$copy" >"$SCRATCH/rust/$name"
    cmp -s "$SCRATCH/perl/$name" "$SCRATCH/rust/$name" || differing+=("$name")
  done
  # The corpus is the one meant: every kind of copy, and some no entry.
  [ "$(find "$SCRATCH/copies" -type f | wc -l)" -gt 500 ]
  [ "$(find "$SCRATCH/perl" -type f -empty | wc -l)" -eq 2 ]
  for name in "${differing[@]:0:5}"; do
    printf 'copy %s, %s bytes: %s\n  Perl: %s\n  Rust: %s\n' "$name" "$(stat -c %s "$SCRATCH/copies/$name")" \
      "$(head -c 48 "$SCRATCH/copies/$name" | od -An -tx1 | tr -s ' \n' ' ')" \
      "$(head -c 200 "$SCRATCH/perl/$name")" "$(head -c 200 "$SCRATCH/rust/$name")"
  done
  [ "${#differing[@]}" -eq 0 ]
}

@test "a password an app marks is no entry, by wl-paste's word for the copy or, without one, the types offered" {
  # wl-paste's watch says "sensitive" for a copy offering the hint.
  CLIPBOARD_STATE=sensitive run nova-clipboard-capture text <<<"hunter2"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$SCRATCH/asked" ]
  # Without its word (capture.sh as the shell starts, an older wl-paste),
  # the types on the clipboard.
  printf 'text/plain\nx-kde-passwordManagerHint\n' >"$SCRATCH/types"
  run nova-clipboard-capture text <<<"hunter2"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$SCRATCH/asked")" = "--list-types" ]
  run "$plugin/capture.sh" text <<<"hunter2"
  [ -z "$output" ]
  printf 'text/plain\nx-kde-passwordManagerHint-not\n' >"$SCRATCH/types"
  run nova-clipboard-capture text <<<"public"
  [ "$output" = '{"type":"text","text":"public\n"}' ]
}

@test "with wl-paste's word for the copy, nothing else is started" {
  printf 'text/plain\nx-kde-passwordManagerHint\n' >"$SCRATCH/types"
  for state in data nil clear; do
    CLIPBOARD_STATE=$state run nova-clipboard-capture text <<<"copied"
    [ "$output" = '{"type":"text","text":"copied\n"}' ]
  done
  [ ! -e "$SCRATCH/asked" ]
}

@test "anything but one word, text, is a usage error" {
  run nova-clipboard-capture
  [ "$status" -eq 2 ]
  run nova-clipboard-capture image/png
  [ "$status" -eq 2 ]
  run nova-clipboard-capture text more
  [ "$status" -eq 2 ]
}

# A shell ends the watchers the shell before it left (History.qml's reap,
# through nova-session-pgrep, which hands the pattern to pgrep -f, an
# extended regular expression): an older Nova's, which ran capture.sh for
# text too, and this one's; never the reap itself, whose own command line
# holds the pattern. One left running would add every copy twice.
@test "the watchers a shell before left are found, an older Nova's too, and the search is not" {
  local pattern line
  pattern=$(sed -n 's|^ *command: \["nova-session-pgrep", "--signal", "TERM", "-f", "\(.*\)"\]$|\1|p' "$plugin/History.qml")
  pattern=${pattern//\\\\/\\}
  [ -n "$pattern" ]
  for line in "wl-paste --type text --watch nova-clipboard-capture text" \
    "wl-paste --type text --watch /usr/share/nova/shell/plugins/clipboard/capture.sh text" \
    "wl-paste --type image/png --watch /usr/share/nova/shell/plugins/clipboard/capture.sh image/png"; do
    grep -qE -- "$pattern" <<<"$line" || { echo "not found: $line"; false; }
  done
  for line in "nova-session-pgrep --signal TERM -f $pattern" "wl-paste --type text --watch nova-clipboard-capturer text" \
    "wl-paste --type text nova-clipboard-capture text"; do
    if grep -qE -- "$pattern" <<<"$line"; then
      echo "found: $line"
      false
    fi
  done
}
