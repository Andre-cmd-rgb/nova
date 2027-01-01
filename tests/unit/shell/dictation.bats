#!/usr/bin/env bats

# `nova dictation`: the speech model's download, its checksums and removal,
# the last dictation's words and the user's spellings. The model is two small
# files of the test's own, which a stand-in for curl serves.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" SERVED="$SCRATCH/served" CALLS="$SCRATCH/calls"
  MODEL=$HOME/.local/state/nova/dictation/model
  mkdir -p "$HOME" "$SCRATCH/bin" "$SERVED"
  echo "the words" >"$SERVED/vocab.txt"
  echo "the numbers, more of them" >"$SERVED/encoder.onnx"
  # The command, with the test's model in place of Parakeet's.
  local files
  files=$(cd "$SERVED" && for f in vocab.txt encoder.onnx; do
    echo "$(sha256sum "$f" | cut -d' ' -f1) $(stat -c %s "$f") $f"
  done)
  awk -v files="$files" '
    /^FILES=/ { print "FILES=\047" files "\047"; skip = 1 }
    !skip { print }
    skip && /\047$/ { skip = 0 }' \
    "$REPO_ROOT/src/shell/plugins/dictation/bin/dictation" >"$SCRATCH/bin/nova-dictation"
  # Each file asked for, after the part already there (-C -).
  stub curl 'while (($#)); do
    if [[ $1 == -o ]]; then
      have=$(stat -c %s "$2" 2>/dev/null || echo 0)
      tail -c +$((have + 1)) "$SERVED/${3##*/}" >>"$2"
      shift 2
    fi
    shift
  done'
  chmod +x "$SCRATCH/bin/nova-dictation"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

@test "setup downloads every file, says how far it is, and puts the model in place" {
  run nova-dictation status
  [[ $output == *"not downloaded yet"* ]]
  run nova-dictation setup
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^[0-9]+%$ ]]
  [ "${lines[-1]}" = Checking ]
  diff -r "$SERVED" "$MODEL"
  [ ! -e "$MODEL.part" ]
  run nova-dictation status
  [[ $output == Ready* ]]
  # Once.
  nova-dictation setup
  [ "$(grep -c '^curl' "$CALLS")" -eq 1 ]
}

@test "setup carries on from where a download stopped" {
  mkdir -p "$MODEL.part"
  cp "$SERVED/vocab.txt" "$MODEL.part"
  head -c 7 "$SERVED/encoder.onnx" >"$MODEL.part/encoder.onnx"
  nova-dictation setup
  diff -r "$SERVED" "$MODEL"
  fails grep vocab.txt "$CALLS"
}

@test "a download that fails keeps its part, and says so" {
  stub curl 'while [[ $1 != -o ]]; do shift; done; echo part >"$2"; exit 18'
  run nova-dictation setup
  [ "$status" -ne 0 ]
  [[ $output == *"carries on from there"* ]]
  [ ! -e "$MODEL" ]
  [ "$(cat "$MODEL.part/vocab.txt")" = part ]
}

@test "a file that is not the one Nova knows is deleted, and no model is there" {
  tr a-z A-Z <"$SERVED/encoder.onnx" >"$SERVED/other"
  mv "$SERVED/other" "$SERVED/encoder.onnx"
  run nova-dictation setup
  [ "$status" -ne 0 ]
  [[ $output == *"encoder.onnx is not the file Nova knows"* ]]
  [ ! -e "$MODEL" ]
  [ ! -e "$MODEL.part/encoder.onnx" ]
  [ -e "$MODEL.part/vocab.txt" ]
}

@test "stopped, the download ends with it and a second can carry on" {
  stub curl 'echo $$ >"$SCRATCH/curl"; exec sleep 30'
  nova-dictation setup >"$SCRATCH/said" &
  for _ in $(seq 100); do [[ -s $SCRATCH/curl && -s $SCRATCH/said ]] && break; sleep 0.05; done
  run nova-dictation setup
  [ "$status" -ne 0 ]
  [[ $output == *"being downloaded already"* ]]
  kill "$!"
  fails wait "$!"
  fails kill -0 "$(cat "$SCRATCH/curl")"
}

@test "remove deletes the model and what a download left" {
  mkdir -p "$MODEL" "$MODEL.part"
  nova-dictation remove
  [ ! -e "$MODEL" ]
  [ ! -e "$MODEL.part" ]
}

@test "last prints the last dictation's words, and says when there are none" {
  run nova-dictation last
  [ "$status" -ne 0 ]
  [[ $output == *"no dictation yet"* ]]
  mkdir -p "$XDG_RUNTIME_DIR/nova/dictation"
  printf 'Meet me at six. ' >"$XDG_RUNTIME_DIR/nova/dictation/last"
  [ "$(nova-dictation last; echo .)" = "Meet me at six. ." ]
}

@test "vocab opens a file of examples the first time, and the user's after" {
  stub nova-launch-editor 'exit 0'
  file=$HOME/.config/nova/dictation/vocab.toml
  nova-dictation vocab
  grep -qx "nova-launch-editor $file" "$CALLS"
  fails grep -v '^#' "$file"
  echo '"quick shell" = "Quickshell"' >>"$file"
  nova-dictation vocab
  grep -qx '"quick shell" = "Quickshell"' "$file"
}

# The package: Nova's has nothing of dictation, which adds only its own.
@test "make install leaves dictation out, and install-dictation puts all of it in" {
  grep -q 'install-dictation' < <(make -s -C "$REPO_ROOT" --eval='print-%: ; @echo $($*)' print-INSTALL_TARGETS)
  fails grep -q 'dictation' < <(make -n -C "$REPO_ROOT" DESTDIR=/nowhere CARGO_TARGET_DIR=/nowhere install | grep nova-dictate)
  mkdir -p "$SCRATCH/target/release"
  touch "$SCRATCH/target/release/nova-dictate"
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" CARGO_TARGET_DIR="$SCRATCH/target" install-dictation
  run find "$SCRATCH/root" ! -type d -printf '/%P\n'
  [ "$(sort <<<"$output")" = "/usr/lib/nova/bin/nova-dictation
/usr/lib/nova/nova-dictate
/usr/share/nova/default/hypr/keys/dictation.lua
/usr/share/nova/shell/plugins/dictation/Dictation.qml
/usr/share/nova/shell/plugins/dictation/bin/dictation
/usr/share/nova/shell/plugins/dictation/manifest.json
/usr/share/nova/shell/plugins/settings/DictationView.qml" ]
  [ -x "$SCRATCH/root/usr/lib/nova/bin/nova-dictation" ]
}
