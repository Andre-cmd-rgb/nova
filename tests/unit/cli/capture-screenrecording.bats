#!/usr/bin/env bats

# nova-capture-screenrecording: what gpu-screen-recorder is asked to record
# (the region or monitor picked, its size, the sound), and the stop that
# finishes the file and says so; and that it is made and finished in a folder
# of its own, so that no link put in Videos is written through. Every
# program it runs is a stub: the
# recorder writes its file and runs until it is sent SIGINT, as the real one
# does, and nova-session-pgrep sees and signals it alone.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls XDG_RUNTIME_DIR=$SCRATCH/run XDG_STATE_HOME=$SCRATCH/state
  mkdir -p "$SCRATCH/bin" "$HOME" "$XDG_RUNTIME_DIR"
  export NOVA_SCREENRECORD_DIR=$SCRATCH/videos WORK=$SCRATCH/state/nova/recordings
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  echo '10,20 300x200' >"$SCRATCH/picked"
  echo '[{"focused":true,"width":2560,"height":1440}]' >"$SCRATCH/monitors"
  # Started in the background by a script, a bash program has SIGINT ignored,
  # past any trap, so the stub takes it back: it runs itself again through
  # env, which puts SIGINT's default back, as the real recorder has it.
  cat >"$SCRATCH/bin/gpu-screen-recorder" <<'STUB'
#!/bin/bash
if [[ -z ${GSR_REEXEC:-} ]]; then
  GSR_REEXEC=1 exec env --default-signal=INT "$0" "$@"
fi
echo "gsr $*" >>"$CALLS"
echo $$ >"$SCRATCH/gsr.pid"
if [[ -e $SCRATCH/gsr-fails ]]; then
  echo "gsr error: no encoder" >&2
  exit 1
fi
args=("$@")
for i in "${!args[@]}"; do
  [[ ${args[i]} == -o ]] && echo VIDEO >"${args[i + 1]}"
done
stop() { rm -f "$SCRATCH/gsr.pid"; exit 0; }
trap stop INT
while true; do sleep 0.05; done
STUB
  chmod +x "$SCRATCH/bin/gpu-screen-recorder"
  # Finds the recorder, as nova-session-pgrep does, and with --signal sends it
  # the signal, saying so. Its process ID is read once, quietly: the stop
  # asks while the recorder ends and takes its file away, and a cat that
  # found none said so into the output a test compares.
  stub nova-session-pgrep 'pid=$(cat "$SCRATCH/gsr.pid" 2>/dev/null) || pid=""; if [[ $1 == --signal ]]; then echo "signal $*" >>"$CALLS"; [[ -n $pid ]] || exit 1; kill -s "$2" "$pid" 2>/dev/null; true; else [[ $* == "-f ^gpu-screen-recorder" && -n $pid ]] && kill -0 "$pid" 2>/dev/null; fi'
  stub nova-capture-region 'echo "region $*" >>"$CALLS"; [[ -s $SCRATCH/picked ]] || exit 1; cat "$SCRATCH/picked"'
  stub nova-hyprland-monitor-focused 'echo DP-1'
  stub hyprctl 'cat "$SCRATCH/monitors"'
  stub nova-shell 'echo "shell $*" >>"$CALLS"'
  # The minute the notification's picture is kept is said, and made short.
  stub sleep 'if [[ $1 == 60 ]]; then echo "linger $1" >>"$CALLS"; set -- 0.1; fi; exec /usr/bin/sleep "$@"'
  stub nova-notification-send 'echo "notify $*" >>"$CALLS"'
  stub ffprobe 'case $* in *packet=flags*) cat "$SCRATCH/flags" 2>/dev/null ;; *codec_type*) [[ ! -e $SCRATCH/sound ]] || echo audio ;; esac; true'
  stub ffmpeg 'echo "ffmpeg $*" >>"$CALLS"; out=""; for a; do [[ $a == -loglevel ]] && break; out=$a; done; echo DONE >"$out"'
  # A user manager's scope: what it was asked, then the command, as
  # systemd-run --scope runs it; none at all with $SCRATCH/no-manager.
  stub systemd-run '[[ ! -e $SCRATCH/no-manager ]] || exit 1; args=(); while [[ $1 != -- ]]; do args+=("$1"); shift; done; shift; [[ $1 == true ]] || echo "scope ${args[*]}" >>"$CALLS"; exec "$@"'
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  if [[ -s $SCRATCH/gsr.pid ]]; then kill -9 "$(cat "$SCRATCH/gsr.pid")" 2>/dev/null || true; fi
  teardown_scratch
}

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

record() { "$REPO_ROOT/src/cli/bin/nova-capture-screenrecording" "$@"; }

asked() { sed -n 's/^gsr //p' "$CALLS"; }

# The videos go too: one started in the same second would have the same name,
# and be taken for started before the recorder had begun.
stop_it() {
  record --stop-recording >"$SCRATCH/stopped"
  rm -rf "$NOVA_SCREENRECORD_DIR"
}

@test "a region picked is recorded as gpu-screen-recorder takes one, at its own size" {
  record
  [[ $(asked) =~ ^-w\ 300x200\+10\+20\ -k\ auto\ -f\ 60\ -fm\ cfr\ -fallback-cpu-encoding\ yes\ -v\ no\ -o\ $WORK/[A-Za-z0-9]{6}/screenrecording-[0-9_-]+\.mp4$ ]]
  [ "$(stat -c %a "$WORK")" = 700 ]
  grep -qx 'region smart --match-monitor' "$CALLS"
  grep -qx 'shell -q nova.indicators refresh' "$CALLS"
  [ "$(cat "$XDG_RUNTIME_DIR/nova/screenrecord-filename")" = "$(asked | sed 's/.* -o \([^ ]*\).*/\1/')" ]
  stop_it
}

@test "a monitor is recorded as itself, at most at 4K, or at the resolution asked for" {
  echo monitor:HDMI-A-1 >"$SCRATCH/picked"
  record
  [[ $(asked) == '-w HDMI-A-1 -s 0x0 -k auto '* ]]
  stop_it
  : >"$CALLS"
  echo '[{"focused":true,"width":5120,"height":2880}]' >"$SCRATCH/monitors"
  record
  [[ $(asked) == '-w HDMI-A-1 -s 3840x2160 -k auto '* ]]
  stop_it
  : >"$CALLS"
  record --resolution=1920x1080
  [[ $(asked) == '-w HDMI-A-1 -s 1920x1080 -k auto '* ]]
  stop_it
  : >"$CALLS"
  echo '10,20 300x200' >"$SCRATCH/picked"
  record --resolution=1280x720
  [[ $(asked) == '-w 300x200+10+20 -s 1280x720 -k auto '* ]]
  stop_it
}

@test "--fullscreen records the focused monitor, with nothing to pick" {
  record --fullscreen
  [[ $(asked) == '-w DP-1 -s 0x0 -k auto '* ]]
  fails grep -q '^region' "$CALLS"
  stop_it
}

@test "the desktop and the microphone are recorded in one track" {
  record --with-desktop-audio
  [[ $(asked) == *' -a default_output -ac aac' ]]
  stop_it
  : >"$CALLS"
  record --with-desktop-audio --with-microphone-audio
  [[ $(asked) == *' -a default_output|default_input -ac aac' ]]
  stop_it
}

@test "a pick given up records nothing, and is no failure" {
  : >"$SCRATCH/picked"
  run record
  [ "$status" -eq 0 ]
  fails grep -q '^gsr' "$CALLS"
}

@test "a recorder that ends at once leaves nothing to stop" {
  touch "$SCRATCH/gsr-fails"
  record
  [ ! -e "$XDG_RUNTIME_DIR/nova/screenrecord-filename" ]
  fails grep -q '^shell' "$CALLS"
}

@test "what the recorder says goes where the script's errors go, into no file of its own" {
  touch "$SCRATCH/gsr-fails"
  run record
  [ "$status" -eq 0 ]
  [[ $output == *"gsr error: no encoder"* ]]
}

@test "the stop finishes the file, its first frame cut, and says it is saved" {
  record
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  : >"$CALLS"
  run record --stop-recording
  [ "$status" -eq 0 ]
  saved=$SCRATCH/videos/${file##*/}
  [ "$output" = "$saved" ]
  grep -qx 'signal --signal INT -f ^gpu-screen-recorder' "$CALLS"
  # Finished in its own folder, then moved into Videos.
  grep -qx "ffmpeg -y -ss 0.1 -i $file -c:v copy ${file%.mp4}-processed.mp4 -loglevel quiet" "$CALLS"
  [ "$(cat "$saved")" = DONE ]
  [ "$(ls "$SCRATCH/videos")" = "${file##*/}" ]
  grep -qx "notify -t 10000 --image ${file%.mp4}-preview.png -- Screen recording saved Show in Files with Super + Alt + , (or click this) --exec nautilus --select $saved" "$CALLS"
  grep -qx 'shell -q nova.indicators refresh' "$CALLS"
  [ ! -e "$XDG_RUNTIME_DIR/nova/screenrecord-filename" ]
  # Its folder goes a minute after, once the shell has surely read the still.
  for _ in {1..40}; do [[ -e ${file%/*} ]] || break; sleep 0.1; done
  [ ! -e "${file%/*}" ]
  grep -qx 'linger 60' "$CALLS"
}

# An app given Videos (OBS, a video editor or player) that puts links at the
# names the recording and what is made of it will have: bash/p4 of the path
# sweep had ~/.ssh/authorized_keys written over with the video that way.
@test "links at the names in Videos are not written through: the recording gets another name" {
  record
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  base=${file##*/} videos=$SCRATCH/videos
  mkdir -p "$videos"
  for one in victim-video victim-ready victim-still; do echo "$one" >"$SCRATCH/$one"; done
  ln -s "$SCRATCH/victim-video" "$videos/$base"
  ln -s "$SCRATCH/victim-ready" "$videos/${base%.mp4}-processed.mp4"
  ln -s "$SCRATCH/victim-still" "$videos/${base%.mp4}-preview.png"
  run record --stop-recording
  [ "$status" -eq 0 ]
  for one in victim-video victim-ready victim-still; do [ "$(cat "$SCRATCH/$one")" = "$one" ]; done
  [ "$output" = "$videos/${base%.mp4}-2.mp4" ]
  [[ -f $output && ! -L $output ]]
  [ "$(cat "$output")" = DONE ]
}

@test "a recording that cannot be put into Videos is kept, said, and moved in as the next starts" {
  record
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  mkdir -p "$SCRATCH/videos"
  chmod a-w "$SCRATCH/videos"
  run record --stop-recording
  chmod u+w "$SCRATCH/videos"
  [ "$status" -eq 1 ]
  [ "$(cat "$file")" = DONE ]
  grep -qx "notify -u critical -- The recording could not be saved in $SCRATCH/videos It is kept in $file, and moved into $SCRATCH/videos as the next recording starts. --exec nautilus --select $file" "$CALLS"
  record
  [ "$(cat "$SCRATCH/videos/${file##*/}")" = DONE ]
  stop_it
}

@test "a recording a logout cut short is moved into Videos as the next starts" {
  mkdir -p "$WORK/cutoff"
  echo VIDEO >"$WORK/cutoff/screenrecording-2026-12-04_10-00-00.mp4"
  echo HALF >"$WORK/cutoff/screenrecording-2026-12-04_10-00-00-processed.mp4"
  record
  [ "$(cat "$SCRATCH/videos/screenrecording-2026-12-04_10-00-00.mp4")" = VIDEO ]
  [ ! -e "$WORK/cutoff" ]
  [ ! -e "$SCRATCH/videos/screenrecording-2026-12-04_10-00-00-processed.mp4" ]
  stop_it
}

# A link in the folder of recordings to a folder elsewhere: rm -r through it
# would empty that folder.
@test "a link among the recordings' folders is not followed" {
  mkdir -p "$WORK" "$SCRATCH/precious"
  echo 'my notes' >"$SCRATCH/precious/notes"
  echo VIDEO >"$SCRATCH/precious/screenrecording-2026-12-04_10-00-00.mp4"
  ln -s "$SCRATCH/precious" "$WORK/linked"
  record
  [ "$(cat "$SCRATCH/precious/notes")" = 'my notes' ]
  [ -f "$SCRATCH/precious/screenrecording-2026-12-04_10-00-00.mp4" ]
  [ ! -e "$SCRATCH/videos/screenrecording-2026-12-04_10-00-00.mp4" ]
  stop_it
}

# The recordings' folder itself a link (one an app that may write
# ~/.local/state put there, or one made to keep recordings with Videos): the
# folders of its target were taken for recordings cut short, their
# recordings moved and the rest removed, and the target made 700 (review146).
@test "the recordings' folder itself a link: nothing is recorded, and no folder of its target goes" {
  mkdir -p "$HOME/Videos/Travel" "$HOME/Videos/Holiday" "$SCRATCH/state/nova"
  chmod 755 "$HOME/Videos"
  echo 'a photo' >"$HOME/Videos/Holiday/beach.jpg"
  echo 'a photo' >"$HOME/Videos/Travel/beach.jpg"
  echo 'my film' >"$HOME/Videos/Travel/screenrecording-2026-07-01_10-00-00.mp4"
  ln -s "$HOME/Videos" "$WORK"
  # Into a file, not run's pipe: a recorder started by mistake would hold it.
  status=0
  record >"$SCRATCH/out" 2>&1 || status=$?
  [ "$status" -eq 1 ]
  [ -f "$HOME/Videos/Holiday/beach.jpg" ]
  [ -f "$HOME/Videos/Travel/beach.jpg" ]
  [ "$(cat "$HOME/Videos/Travel/screenrecording-2026-07-01_10-00-00.mp4")" = 'my film' ]
  [ "$(stat -c %a "$HOME/Videos")" = 755 ]
  fails grep -q '^gsr' "$CALLS"
  grep -qx "notify -u critical -- The screen was not recorded $WORK is a link, or no folder of yours: a recording is made in a folder of Nova's own, which leads nowhere else." "$CALLS"
}

# ~/.local kept with stow, or a home split across disks: the recordings'
# folder is a real one, and a link it is in is no harm.
@test "a folder the recordings' folder is in a link (~/.local, by stow): it records, by the real path" {
  unset XDG_STATE_HOME
  mkdir -p "$SCRATCH/stow/local"
  ln -s "$SCRATCH/stow/local" "$HOME/.local"
  status=0
  record >"$SCRATCH/out" 2>&1 || status=$?
  [ "$status" -eq 0 ]
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  [[ $file == "$SCRATCH/stow/local/state/nova/recordings/"[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9]/screenrecording-*.mp4 ]]
  run record --stop-recording
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/videos/${file##*/}" ]
  [ "$(cat "$output")" = DONE ]
}

# Only a folder of mktemp's name is one start made, and only the recorder's
# files are taken out of it before it goes.
@test "of a recording cut short only the recorder's files go, and only from a folder start made" {
  mkdir -p "$WORK/abc123" "$WORK/notmktemp"
  echo VIDEO >"$WORK/abc123/screenrecording-2026-07-01_10-00-00.mp4"
  echo HALF >"$WORK/abc123/screenrecording-2026-07-01_10-00-00-processed.mp4"
  echo PNG >"$WORK/abc123/screenrecording-2026-07-01_10-00-00-preview.png"
  echo 'my notes' >"$WORK/abc123/notes.txt"
  echo OTHER >"$WORK/notmktemp/screenrecording-2026-07-01_11-00-00.mp4"
  record
  [ "$(cat "$SCRATCH/videos/screenrecording-2026-07-01_10-00-00.mp4")" = VIDEO ]
  [ "$(ls "$WORK/abc123")" = notes.txt ]
  [ "$(cat "$WORK/notmktemp/screenrecording-2026-07-01_11-00-00.mp4")" = OTHER ]
  [ ! -e "$SCRATCH/videos/screenrecording-2026-07-01_11-00-00.mp4" ]
  stop_it
}

# A recording an older Nova started, straight into Videos, and stopped after
# an update: it is no folder of the recordings', and Videos is not taken for
# one (finished there by its name, or removed once it was in Videos).
@test "a recording an older Nova started in Videos is stopped and left there as it is" {
  record
  mkdir -p "$SCRATCH/videos"
  echo VIDEO >"$SCRATCH/videos/screenrecording-old.mp4"
  echo 'my film' >"$SCRATCH/videos/film.mp4"
  echo "$SCRATCH/videos/screenrecording-old.mp4" >"$XDG_RUNTIME_DIR/nova/screenrecord-filename"
  : >"$CALLS"
  run record --stop-recording
  [ "$status" -eq 0 ]
  [ "$output" = "$SCRATCH/videos/screenrecording-old.mp4" ]
  grep -qx 'signal --signal INT -f ^gpu-screen-recorder' "$CALLS"
  fails grep -q '^ffmpeg' "$CALLS"
  sleep 2.5
  [ "$(cat "$SCRATCH/videos/screenrecording-old.mp4")" = VIDEO ]
  [ "$(cat "$SCRATCH/videos/film.mp4")" = 'my film' ]
  local all=("$SCRATCH/videos"/*)
  [ "${#all[@]}" -eq 2 ]
}

@test "a recording with warm-up packets is encoded again, and its sound evened out" {
  record --with-desktop-audio
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  printf 'K__\nD__\n' >"$SCRATCH/flags"
  touch "$SCRATCH/sound"
  stop_it
  grep -qx "ffmpeg -y -ss 0.1 -i $file -c:v libx264 -preset veryfast -crf 20 -af volume=enable='lt(t,0.4)':volume=0,afade=t=in:st=0.4:d=0.05,loudnorm=I=-14:TP=-1.5:LRA=11 ${file%.mp4}-processed.mp4 -loglevel quiet" "$CALLS"
  # Behind the apps: not in the shell's slice, which weighs ten times an app.
  grep -qx 'scope --user --scope --quiet --collect --expand-environment=no --slice=background.slice' "$CALLS"
  [ "$(grep -c '^scope ' "$CALLS")" = 1 ]
}

@test "with no user manager to make a scope, the finishing pass runs where the recording stopped" {
  record
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  touch "$SCRATCH/no-manager"
  run record --stop-recording
  [ "$status" -eq 0 ]
  grep -qx "ffmpeg -y -ss 0.1 -i $file -c:v copy ${file%.mp4}-processed.mp4 -loglevel quiet" "$CALLS"
  [ "$(grep -c '^scope ' "$CALLS")" = 0 ]
  [ "$(cat "$SCRATCH/videos/${file##*/}")" = DONE ]
}

@test "run again while recording, it stops whatever it is given; --stop-recording alone with none fails" {
  record
  record --with-desktop-audio >/dev/null
  [ "$(grep -c '^gsr' "$CALLS")" -eq 1 ]
  grep -q '^signal --signal INT' "$CALLS"
  run record --stop-recording
  [ "$status" -eq 1 ]
}

@test "a recorder that will not stop is killed, and that is said" {
  record
  stub nova-session-pgrep 'pid=$(cat "$SCRATCH/gsr.pid" 2>/dev/null) || pid=""; if [[ $1 == --signal ]]; then echo "signal $*" >>"$CALLS"; [[ $2 == KILL && -n $pid ]] && kill -9 "$pid"; true; else [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null; fi'
  stub sleep 'true'
  file=$(asked | sed 's/.* -o \([^ ]*\).*/\1/')
  run record --stop-recording
  grep -qx 'signal --signal KILL -f ^gpu-screen-recorder' "$CALLS"
  grep -q '^notify -u critical -t 5000 .*did not stop in time' "$CALLS"
  fails grep -q '^ffmpeg' "$CALLS"
  # What it made is in Videos, as it is.
  [ "$output" = "$SCRATCH/videos/${file##*/}" ]
  [ "$(cat "$output")" = VIDEO ]
  [ ! -e "${file%/*}" ]
}
