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
