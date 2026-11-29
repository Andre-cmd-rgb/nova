#!/usr/bin/env bats

# tools/screenshots: what its pictures show is Nova's own. It needs a whole
# nested session to run, so these read the tool: the photos read through the
# tree's own nova-sandboxed.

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
