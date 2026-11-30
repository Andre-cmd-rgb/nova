#!/usr/bin/env bats

# xdg-utils in Nova's session: xdg-open, xdg-settings and xdg-mime know no
# Hyprland, and look for a desktop they know by asking the X server's root
# window (xprop), which starts Nova's X server (nova-xwayland) with no X11
# app open. env.lua names their generic way (DE), which they settle on
# anyway. The real xdg-utils, with the session's environment as env.lua gives
# it, and an xprop that writes down that it was run.

load ../test_helper

setup() {
  if ! command -v xdg-settings >/dev/null || ! command -v xdg-mime >/dev/null; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # what was never run.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "xdg-utils is missing" >&2; return 1; }
    skip "no xdg-utils"
  fi
  setup_scratch
  mkdir -p "$SCRATCH/nova/default" "$SCRATCH/home" "$SCRATCH/bin"
  ln -s "$REPO_ROOT/data/hypr" "$SCRATCH/nova/default/hypr"
  for tool in xprop dbus-send; do
    printf '#!/bin/sh\necho "%s $*" >>"$SCRATCH/asked"\nexit 1\n' "$tool" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
  : >"$SCRATCH/asked"
  # The session's environment: env.lua run with an hl that writes each
  # variable down, as tools/shell-smoke reads it.
  env -i HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH=/usr/bin \
    NOVA_PATH="$SCRATCH/nova" lua -e '
      local stub
      stub = setmetatable({}, { __index = function() return stub end, __call = function() return stub end })
      hl = setmetatable({ env = function(name, value) print(name .. "=" .. value) end },
        { __index = function() return stub end })
      dofile(os.getenv("NOVA_PATH") .. "/default/hypr/bootstrap.lua")
      require("default.hypr.lib")
      require("default.hypr.env")' </dev/null |
    grep -vE '^(PATH|NOVA_PATH)=' >"$SCRATCH/session.env"
}

teardown() { teardown_scratch; }

# Runs xdg-utils' command in the session's environment, less <variable> if
# named, on an X display that is there to be woken.
xdg() { # [-u variable] command...
  local without='^$'
  if [[ $1 == -u ]]; then
    without="^$2="
    shift 2
  fi
  local -a session
  mapfile -t session < <(grep -v "$without" "$SCRATCH/session.env")
  env -i "${session[@]}" HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    XDG_CONFIG_HOME="$SCRATCH/home/.config" XDG_DATA_HOME="$SCRATCH/home/.local/share" \
    PATH="$SCRATCH/bin:/usr/bin" DISPLAY=:7 SCRATCH="$SCRATCH" "$@" >/dev/null 2>&1 || true
}

@test "xdg-utils asks nothing of the X server in Nova's session" {
  grep -qx 'XDG_CURRENT_DESKTOP=Hyprland' "$SCRATCH/session.env"
  xdg xdg-settings get default-web-browser
  xdg xdg-settings check default-web-browser google-chrome.desktop
  xdg xdg-mime query default x-scheme-handler/https
  [ ! -s "$SCRATCH/asked" ]
}

# When this fails, xdg-utils has learnt to leave X alone in a desktop it does
# not know, and env.lua's DE can go.
@test "without DE, xdg-utils asks the X server's root window" {
  xdg -u DE xdg-mime query default x-scheme-handler/https
  grep -q '^xprop -root' "$SCRATCH/asked"
}
