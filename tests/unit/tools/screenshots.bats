#!/usr/bin/env bats

# tools/screenshots: what its pictures show is Nova's own. It needs a whole
# nested session to run, so these read the tool (and run the parts of it that
# stand alone): the photos read through the tree's own nova-sandboxed, every
# notification sent by Nova's own code, and the battery's record kept by day.

load ../test_helper

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# The tool's code, its comments left out.
code() { grep -v '^[[:space:]]*#' "$REPO_ROOT/tools/$1"; }

@test "the photos are read through the tree's own nova-sandboxed, never the computer's own" {
  # The session is started with the tree's helper...
  grep -qxF 'sandboxed=$root/usr/lib/nova/bin/nova-sandboxed' <<<"$(code screenshots)"
  session=$(sed -n '/^env -i /,/dbus-run-session/p' "$REPO_ROOT/tools/screenshots")
  [ -n "$session" ]
  grep -qF 'NOVA_SANDBOXED="$sandboxed"' <<<"$session"
  # ...and neither tool names the computer's own Nova (/usr/lib/nova/bin)
  # but under the tree's root: where none is installed, or an older one, it
  # read no photo at all (tests/unit/tools/site-palettes.bats runs that one).
  for tool in screenshots site-palettes; do
    host=$(code "$tool" | sed 's#\$root/usr/lib/nova/bin##g' | grep -n '/usr/lib/nova/bin' || true)
    [ -z "$host" ] || { echo "tools/$tool: $host"; return 1; }
  done
}

@test "every notification in the pictures is sent by Nova's own code, in its words" {
  # None made up here: no notify-send, and Nova's sender only behind the
  # stand-in that passes on, as they are, what the session's programs say.
  fails grep -nE '(^|[^-])notify-send' <<<"$(code screenshots)"
  own=$(code screenshots | grep 'nova-notification-send' |
    grep -vE '"\$work/bin/nova-notification-send"|^exec "\$NOVA_BIN/nova-notification-send" "\$@"$' || true)
  [ -z "$own" ] || { echo "$own"; return 1; }
  # The update's notice is nova update's own notify_result, and the
  # Calendar's reminder its service's, in the words its notify() makes.
  grep -q '^notify_result() {' "$REPO_ROOT/src/cli/bin/nova-update"
  grep -qF 'source "$NOVA_BIN/nova-update"' <<<"$(code screenshots)"
  grep -qxF '      notify_result )' <<<"$(code screenshots)"
  grep -qF 'title + " in " + (minutes >= 120 ? Math.round(minutes / 60) + " hours" : minutes + " minutes")' \
    "$REPO_ROOT/src/shell/plugins/calendar/Service.qml"
  grep -qF "SUMMARY:Team call" <<<"$(code screenshots)"
  grep -qF "grep -qs 'Team call in 15 minutes'" <<<"$(code screenshots)"
}

@test "the update's notice in the pictures is the one nova update sends for an update that waits for a restart" {
  # The scene's own updated(), run against nova update with the release
  # installed: what it sends, through the stand-in that keeps the list.
  updated=$(sed -n '/^  updated() {/,/^  }/p' "$REPO_ROOT/tools/screenshots")
  [ -n "$updated" ]
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\n[ "$*" = "-Q nova" ] && echo "nova 1.0.0rc.15-1"\n' >"$SCRATCH/bin/pacman"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$WORK/said.log"\n' >"$SCRATCH/bin/nova-notification-send"
  chmod +x "$SCRATCH/bin/pacman" "$SCRATCH/bin/nova-notification-send"
  export PATH="$SCRATCH/bin:$PATH" WORK=$SCRATCH NOVA_BIN=$REPO_ROOT/src/cli/bin TAG=v1.0.0-rc.15
  sleep() { :; }
  eval "$updated"
  updated
  grep -qF -- '-g 󰚰 -- Restart to finish the update Nova 1.0.0-rc.15 is installed.' "$SCRATCH/said.log"
  # And a scene whose notice did not come fails, rather than taking a
  # picture without it.
  : >"$SCRATCH/said.log"
  printf '#!/bin/sh\n' >"$SCRATCH/bin/pacman"
  run updated
  [ "$status" -ne 0 ]
}

@test "the battery's record keeps each sample in its own day's file, so today's chart has no hour still to come" {
  history=$(sed -n '/^battery_history() {/,/^}/p' "$REPO_ROOT/tools/screenshots")
  [ -n "$history" ]
  eval "$history"
  export TZ=Europe/Rome
  # Early in the morning, as the pictures were taken (05:20), and in the
  # afternoon.
  for when in '2026-11-30 05:20' '2026-11-30 15:40'; do
    dir=$SCRATCH/days-${when// /-}
    mkdir -p "$dir"
    now=$(date -d "$when" +%s)
    battery_history "$dir" "$now"
    for file in "$dir"/*.tsv; do
      day=$(basename "$file" .tsv)
      while IFS=$'\t' read -r ts _; do
        [ "$(date -d "@$ts" +%F)" = "$day" ] || { echo "$file has a sample of $(date -d "@$ts")"; return 1; }
        [ "$ts" -le "$now" ] || { echo "$file has a sample after $when"; return 1; }
      done <"$file"
    done
    # The run now ends at the clock's time, in today's file.
    [ "$(cut -f1 "$dir/2026-11-30.tsv" | sort -n | tail -1)" -gt $((now - 300)) ]
  done
  # At 05:20 the earlier run began yesterday, and is partly in yesterday's.
  [ -s "$SCRATCH/days-2026-11-30-05:20/2026-11-29.tsv" ]
  [ "$(find "$SCRATCH/days-2026-11-30-15:40" -name '*.tsv' | wc -l)" -eq 1 ]
}

@test "a scene's layer, taken apart from its pictures over black and over white, laid over a photo is the scene over that photo" {
  sed -n "/^cat >\"\$work\/matte\" <<'EOF'$/,/^EOF$/p" "$REPO_ROOT/tools/screenshots" | sed '1d;$d' >"$SCRATCH/matte"
  [ -s "$SCRATCH/matte" ]
  chmod +x "$SCRATCH/matte"
  cd "$SCRATCH"
  # A window: a solid red square and an 85% see-through blue one, on nothing.
  vips black nothing.v 64 64 --bands 4
  vips copy nothing.v window.v --interpretation srgb
  vips draw_rect window.v "200 40 40 255" 8 8 24 24 --fill
  vips draw_rect window.v "40 120 200 217" 36 36 20 20 --fill
  # The screen over black, over white, and over a photo.
  vips black dark.v 64 64 --bands 3
  vips copy dark.v black.v --interpretation srgb
  vips linear black.v white.v 1 255 --uchar
  vips gaussnoise noise.v 64 64 --mean 128 --sigma 40
  vips bandjoin "noise.v noise.v noise.v" grey.v
  vips linear grey.v colored.v "1 0.8 0.6" "0 20 40" --uchar
  vips copy colored.v photo.v --interpretation srgb
  for bg in black white photo; do
    vips composite2 "$bg.v" window.v over.v over
    vips extract_band over.v "over-$bg.png" 0 --n 3
  done
  run ./matte over-black.png over-white.png layer.webp
  [ "$status" -eq 0 ]
  [ -s layer.webp ] && [ -z "$(find . -name 'layer.*' ! -name layer.webp)" ]
  # The layer is the window: solid where it is, see-through by as much where
  # it is, and nothing where it is not.
  pixel() { vips getpoint layer.webp "$1" "$2"; }
  read -r r g b a <<<"$(pixel 20 20)"
  ((a == 255 && r >= 196 && r <= 204 && g >= 36 && g <= 44 && b >= 36 && b <= 44)) || { echo "solid: $r $g $b $a"; return 1; }
  read -r r g b a <<<"$(pixel 46 46)"
  ((a >= 215 && a <= 219 && r >= 36 && r <= 44 && g >= 116 && g <= 124 && b >= 196 && b <= 204)) || { echo "see-through: $r $g $b $a"; return 1; }
  read -r _ _ _ a <<<"$(pixel 2 2)"
  ((a == 0)) || { echo "nothing: alpha $a"; return 1; }
  # And over the photo it is the screen over the photo.
  vips composite2 photo.v layer.webp laid.v over
  vips extract_band laid.v laid.png 0 --n 3
  vips subtract laid.png over-photo.png step.v
  vips abs step.v off.v
  awk -v mean="$(vips avg off.v)" 'BEGIN { exit !(mean < 1) }' || { echo "off by $(vips avg off.v) on average"; return 1; }
}
