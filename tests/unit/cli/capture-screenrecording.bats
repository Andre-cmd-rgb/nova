#!/usr/bin/env bats

# A recording from its start to Videos. gpu-screen-recorder is ffmpeg making a
# picture and a tone until it is told to stop; systemd-run runs what it is
# given, and the shell and the notification log. ffmpeg is the real one.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls
  mkdir -p "$SCRATCH/bin" "$HOME"
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  videos=$HOME/Videos/Recordings work=$HOME/.local/state/nova/recordings
  # Ends at SIGINT with a whole file, as the recorder does; told to hang, it
  # does not. A script started in the background has SIGINT ignored past any
  # trap, where the recorder takes it back, so it starts itself again, and
  # under the name it is looked for by.
  stub gpu-screen-recorder '[[ -n ${AGAIN-} ]] || AGAIN=1 exec env --default-signal=INT --argv0=gpu-screen-recorder bash "$0" "$@"
echo "recorder $*" >>"$CALLS"; echo $$ >"$SCRATCH/pid"
[[ ! -e $SCRATCH/broken ]] || { echo "gsr error: no such monitor" >&2; exit 1; }
trap "touch $SCRATCH/stop" INT TERM
ffmpeg -v error -f lavfi -i testsrc2=size=64x48:rate=30:duration=1 -f lavfi -i sine=duration=1 -c:v mpeg4 -c:a aac -f matroska "${!#}"
echo "ended its pictures" >>"$CALLS"
while [[ ! -e $SCRATCH/stop || -e $SCRATCH/hangs ]]; do sleep 0.05; done'
  stub nova-session-pgrep '[[ $1 != --signal ]] || echo "signal $2" >>"$CALLS"
exec "$REPO_ROOT/src/cli/bin/nova-session-pgrep" "$@"'
  stub systemd-run 'echo "systemd-run $*" >>"$CALLS"; while [[ $1 != -- ]]; do shift; done; shift; exec "$@"'
  stub stat 'if [[ $1 == -f && -e $SCRATCH/full ]]; then echo "65536*4096"; else exec /usr/bin/stat "$@"; fi'
  stub nova-shell 'echo "shell $*" >>"$CALLS"'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  rm -f "$SCRATCH/hangs"
  touch "$SCRATCH/stop"
  if [[ -s $SCRATCH/pid ]]; then kill -KILL "$(cat "$SCRATCH/pid")" 2>/dev/null || true; fi
  chmod -R u+w "$SCRATCH"
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

recording() { "$REPO_ROOT/src/cli/bin/nova-capture-screenrecording" "$@"; }

# Waits up to ten seconds for a command to hold.
until_() { for _ in {1..100}; do if "$@"; then return 0; fi; sleep 0.1; done; return 1; }

# A recording started and under way, its service in the background.
begin() {
  "$REPO_ROOT/src/cli/bin/nova-capture-screenrecording" "$@" >"$SCRATCH/said" 2>&1 3>&- &
  service=$!
  until_ grep -qs 'nova.indicators refresh' "$CALLS"
}

streams() { ffprobe -v error -show_entries stream=codec_type -of csv=p=0 "$1" | xargs; }

@test "a region with sound: recorded, stopped, and an MP4 in Videos and in the corner" {
  begin --start HDMI-A-1 '-1920,40 300x200' --with-desktop-audio --with-microphone-audio
  # Lit in the bar while it runs, and dark after.
  [ "$(grep -c 'nova.indicators refresh' "$CALLS")" -eq 1 ]
  recording --stop-recording
  wait "$service"
  [ "$(grep -c 'nova.indicators refresh' "$CALLS")" -eq 2 ]
  grep -q '^recorder -w region -region 300x200+-1920+40 -a default_output|default_input -ac aac -c mkv ' "$CALLS"
  file=$(echo "$videos"/Recording*.mp4)
  [ "$(streams "$file")" = 'video audio' ]
  [ "$(ffprobe -v error -select_streams a -show_entries stream=sample_rate -of csv=p=0 "$file")" = 48000 ]
  grep -q "^shell -q nova.capture show $XDG_RUNTIME_DIR/nova/capture\.[A-Za-z0-9]*/shown\.png $file$" "$CALLS"
  [ -s "$(echo "$XDG_RUNTIME_DIR"/nova/capture.*/shown.png)" ]
  [ -z "$(ls -A "$work")" ]
  fails grep '^notify' "$CALLS"
  # A service that leaving the desktop ends.
  grep -q '^systemd-run --user .*--unit=nova-recording-.* --property=PartOf=nova-session.target ' "$CALLS"
}

@test "a whole screen, silent; asked again, it stops" {
  begin --start eDP-1 ''
  recording --start eDP-1 ''
  wait "$service"
  [ "$(grep -c '^recorder' "$CALLS")" -eq 1 ]
  grep -q '^recorder -w eDP-1 -c mkv ' "$CALLS"
  [ -f "$(echo "$videos"/Recording*.mp4)" ]
}

@test "with nothing recorded there is nothing to stop, and the shell asks what to record" {
  run recording --stop-recording
  [ "$status" -eq 1 ]
  recording --with-desktop-audio --with-microphone-audio
  [ "$(grep -v '^signal' "$CALLS")" = 'shell nova.capture pick record sound microphone' ]
}

# A replay buffer of their own was taken for Nova's recording, and stopped.
@test "a recorder the user runs themselves is left alone" {
  bash -c 'exec -a gpu-screen-recorder sleep 60' 3>&- &
  theirs=$!
  until_ nova-session-pgrep -f '^gpu-screen-recorder 60'
  run recording --stop-recording
  [ "$status" -eq 1 ]
  recording
  grep -qx 'shell nova.capture pick record' "$CALLS"
  kill "$theirs"
  # The bar's light and the capture bar's Stop go by the same words.
  words=$(sed -n "s/^ours='\(.*\)'$/\1/p" "$REPO_ROOT/src/cli/bin/nova-capture-screenrecording")
  for file in bar/widgets/RecorderSearch.qml capture/Capture.qml; do
    grep -qF -- "$words" "$REPO_ROOT/src/shell/plugins/$file"
  done
}

# It said nothing, and the bar stayed dark.
@test "a recorder that fails is said, in its own words" {
  touch "$SCRATCH/broken"
  run recording --start eDP-1 ''
  [ "$status" -eq 1 ]
  grep -qx 'notify -u critical -- The screen was not recorded gpu-screen-recorder said: gsr error: no such monitor' "$CALLS"
  [ -z "$(ls -A "$work")" ]
}

@test "without a recorder, it can be installed from the notice" {
  rm "$SCRATCH/bin/gpu-screen-recorder"
  PATH=$SCRATCH/bin:/usr/bin run recording
  [ "$status" -eq 1 ]
  grep -qx 'notify .* Recording the screen needs gpu-screen-recorder .*--exec nova-apps-job install gpu-screen-recorder .* repo gpu-screen-recorder' "$CALLS"
}

@test "a recorder that does not end is killed, and what it recorded is saved" {
  sed 's/tenths < 100/tenths < 5/' "$REPO_ROOT/src/cli/bin/nova-capture-screenrecording" >"$SCRATCH/quick"
  touch "$SCRATCH/hangs"
  begin --start eDP-1 ''
  bash "$SCRATCH/quick" --stop-recording
  wait "$service"
  grep -q '^signal KILL' "$CALLS"
  [ -f "$(echo "$videos"/Recording*.mp4)" ]
}

# The recorder only said so to itself, and went on with nothing written.
@test "a disk that fills up ends it, and what there is, is saved" {
  begin --start eDP-1 ''
  touch "$SCRATCH/full"
  wait "$service"
  grep -q '^notify -u critical -- The recording ended: the disk is nearly full' "$CALLS"
  # An MP4 of it would need as much room again.
  [ -f "$(echo "$videos"/Recording*.mkv)" ]
  [ -z "$(ls -A "$work")" ]
}

# It was saved as though the desktop was being left, without a word.
@test "a recorder that is killed, as when memory runs out, is said, and what there is, is saved" {
  begin --start eDP-1 ''
  grep -q -- '^systemd-run .* --property=OOMPolicy=continue ' "$CALLS"
  until_ grep -q '^ended' "$CALLS"
  kill -KILL "$(cat "$SCRATCH/pid")"
  wait "$service"
  grep -q '^notify -u critical -- The recording was cut short ' "$CALLS"
  [ -f "$(echo "$videos"/Recording*.mp4)" ]
}

@test "the desktop left: what there is, is saved at once" {
  begin --start eDP-1 ''
  kill -TERM "$service"
  wait "$service"
  [ -f "$(echo "$videos"/Recording*.mkv)" ]
  [ -z "$(ls -A "$work")" ]
}

# It was killed 20 seconds later, and not saved before the next recording.
@test "the desktop left while a recording is made an MP4: it is saved as it is" {
  mv "$SCRATCH/bin/systemd-run" "$SCRATCH/bin/run"
  stub systemd-run '[[ $* != *--scope* ]] || { touch "$SCRATCH/making"; exec sleep 60; }
exec "$SCRATCH/bin/run" "$@"'
  begin --start eDP-1 ''
  recording --stop-recording
  until_ test -e "$SCRATCH/making"
  kill -TERM "$service"
  wait "$service"
  [ -f "$(echo "$videos"/Recording*.mkv)" ]
  [ -z "$(ls -A "$work")" ]
}

@test "one a crash cut short is saved at the next login, and where is said" {
  mkdir -p "$work/aaaaaa"
  ffmpeg -v error -f lavfi -i testsrc2=size=64x48:rate=30:duration=1 -c:v mpeg4 "$work/aaaaaa/Recording 1.mkv"
  recording --save-left
  [ -f "$videos/Recording 1.mp4" ]
  [ -z "$(ls -A "$work")" ]
  grep -qx "notify -- A recording that was cut short is saved Recording 1.mp4 --exec nova-capture-reveal $videos/Recording 1.mp4" "$CALLS"
  # As the login runs it.
  grep -qx 'ExecStart=/usr/lib/nova/bin/nova-capture-screenrecording --save-left' "$REPO_ROOT/data/systemd/user/nova-recordings.service"
}

@test "one a crash cut short is saved after the next, and one still held is left" {
  mkdir -p "$work/aaaaaa" "$work/bbbbbb" "$work/cccccc" "$SCRATCH/elsewhere"
  ffmpeg -v error -f lavfi -i testsrc2=size=64x48:rate=30:duration=1 -c:v mpeg4 "$work/aaaaaa/Recording 1.mkv"
  cp "$work/aaaaaa/Recording 1.mkv" "$work/bbbbbb/Recording 2.mkv"
  echo mine >"$SCRATCH/elsewhere/Recording 3.mkv"
  ln -s "$SCRATCH/elsewhere" "$work/dddddd"
  exec 9<"$work/bbbbbb"
  flock 9
  begin --start eDP-1 ''
  recording --stop-recording
  wait "$service"
  exec 9<&-
  [ -f "$videos/Recording 1.mp4" ]
  # cccccc held nothing.
  [ "$(ls "$work")" = $'bbbbbb\ndddddd' ]
  [ -f "$SCRATCH/elsewhere/Recording 3.mkv" ]
}

@test "one that cannot be saved stays where it is, and that is said" {
  mkdir -p "$videos"
  chmod a-w "$videos"
  begin --start eDP-1 ''
  recording --stop-recording
  wait "$service"
  [ -f "$(echo "$work"/*/Recording*.mkv)" ]
  grep -q "^notify -u critical -- The recording could not be saved in $videos It is in $work/" "$CALLS"
}
