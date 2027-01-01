#!/usr/bin/env bats

# The sound and brightness commands: the step each hands to the shell, and the
# outputs with something to play into. nova-shell and pactl are stubs.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho "$*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-shell"
  chmod +x "$SCRATCH/bin"/*
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

@test "the volume's steps, and mute" {
  nova-audio-output-volume raise
  nova-audio-output-volume lower
  nova-audio-output-volume +10
  nova-audio-output-volume -08
  nova-audio-output-volume mute-toggle
  nova-audio-input-mute
  nova-audio-output-switch
  [ "$(cat "$CALLS")" = $'keys volume 5\nkeys volume -5\nkeys volume 10\nkeys volume -8\nkeys mute\nkeys microphone\nkeys nextOutput' ]
}

@test "the brightness's steps, and a level" {
  nova-brightness-display up
  nova-brightness-display min
  nova-brightness-display 40%
  [ "$(cat "$CALLS")" = $'keys brightness up\nkeys brightness min\nkeys brightness 40' ]
}

@test "anything else is refused, and the shell is asked nothing" {
  for words in "" up 5 +x "+5%" +5000; do
    run nova-audio-output-volume $words
    [ "$status" -eq 2 ]
    [[ $output == Usage:* ]]
  done
  for words in "" 0% 101% 40 "--monitor DP-1"; do
    # shellcheck disable=SC2086 # the words are the arguments
    run nova-brightness-display $words
    [ "$status" -eq 2 ]
    [[ $output == Usage:* ]]
  done
  [ ! -e "$CALLS" ]
}

@test "an output plays unless every jack it has is empty" {
  cat >"$SCRATCH/bin/pactl" <<'STUB'
#!/bin/sh
cat <<'JSON'
[{"name": "speakers", "ports": [{"availability": "availability unknown"}]},
 {"name": "hdmi", "ports": [{"availability": "not available"}]},
 {"name": "both", "ports": [{"availability": "not available"}, {"availability": "available"}]},
 {"name": "effects", "ports": []}]
JSON
STUB
  chmod +x "$SCRATCH/bin/pactl"
  [ "$(nova-audio-sink-availability)" = $'speakers\t1\nhdmi\t0\nboth\t1\neffects\t1' ]
}
