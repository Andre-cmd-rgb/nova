#!/usr/bin/env bats

# tools/screenshots: what its pictures show is Nova's own. It needs a whole
# nested session to run, so these read the tool: the photos read through the
# tree's own nova-sandboxed, and every notification sent by Nova's own code.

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
    host=$(code "$tool" | grep -n '/usr/lib/nova/bin' | grep -v '\$root/usr/lib/nova/bin' || true)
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
