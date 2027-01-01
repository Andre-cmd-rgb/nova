#!/usr/bin/env bats

# mpv as Nova's session starts it, data/mime/mpv.sh, over a stand-in for it.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  unset XDG_CONFIG_HOME MPV_HOME
  export NOVA_PATH=/nova
  SONG=--include=/nova/mpv/song.conf
  mkdir -p "$HOME/.config/mpv"
  printf '#!/bin/sh\necho "$*"\n' >"$SCRATCH/mpv"
  sed "s|/usr/bin/mpv|$SCRATCH/mpv|; s|/etc/mpv/|$SCRATCH/etc/|" "$REPO_ROOT/data/mime/mpv.sh" >"$SCRATCH/start"
  chmod +x "$SCRATCH/mpv" "$SCRATCH/start"
}

teardown() { teardown_scratch; }

# By itself it does so on the processor, which shortens a film on battery.
@test "the graphics card decodes a film, and what the command says comes later" {
  [ "$("$SCRATCH/start" -- "a film.mp4")" = "--hwdec=auto $SONG -- a film.mp4" ]
  [ "$("$SCRATCH/start" --hwdec=no film.mp4)" = "--hwdec=auto $SONG --hwdec=no film.mp4" ]
}

@test "settings that say what decodes a film hold, and others do not count" {
  printf '# hwdec=vaapi\nvo=gpu-next\n' >"$HOME/.config/mpv/mpv.conf"
  [ "$("$SCRATCH/start" film.mp4)" = "--hwdec=auto $SONG film.mp4" ]
  printf 'vo=gpu-next\nhwdec = no\n' >"$HOME/.config/mpv/mpv.conf"
  [ "$("$SCRATCH/start" film.mp4)" = "$SONG film.mp4" ]
  # Another folder takes the place of that one.
  mkdir "$SCRATCH/other"
  [ "$(MPV_HOME=$SCRATCH/other "$SCRATCH/start" film.mp4)" = "--hwdec=auto $SONG film.mp4" ]
  echo no-hwdec >"$SCRATCH/other/mpv.conf"
  [ "$(MPV_HOME=$SCRATCH/other "$SCRATCH/start" film.mp4)" = "$SONG film.mp4" ]
}

# One who has chosen what mpv shows over a picture has it over a song too.
@test "settings of one's own for the controls or the words hold for a song" {
  for line in osc=no no-osc 'osd-level=0' 'script-opts=osc-layout=box'; do
    echo "$line" >"$HOME/.config/mpv/mpv.conf"
    [ "$("$SCRATCH/start" song.flac)" = '--hwdec=auto song.flac' ]
  done
}

# What the profile names has to be there: mpv ends over a file it cannot read.
@test "the file mpv is told to read is installed where it is looked for" {
  make -s -C "$REPO_ROOT" install-mime DESTDIR="$SCRATCH/root" >/dev/null
  cmp "$REPO_ROOT/data/mime/song.conf" "$SCRATCH/root/usr/share/nova/mpv/song.conf"
}
