#!/usr/bin/env bats

# xdg-utils in Nova's session: xdg-open, xdg-settings and xdg-mime know no
# Nova, and would ask the X server's root window (xprop) what desktop this is.
# env-nova names their generic way (DE), which they settle on anyway. The real
# xdg-utils, with the session's environment as env-nova gives it, and an xprop
# that writes down that it was run.

load ../test_helper

setup() {
  if ! command -v xdg-settings >/dev/null || ! command -v xdg-mime >/dev/null; then
    needs xdg-utils
  fi
  setup_scratch
  mkdir -p "$SCRATCH/home" "$SCRATCH/bin"
  for tool in xprop dbus-send; do
    printf '#!/bin/sh\necho "%s $*" >>"$SCRATCH/asked"\nexit 1\n' "$tool" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
  : >"$SCRATCH/asked"
  sed "s|/usr/lib/nova/bin/nova-launch|true|" "$REPO_ROOT/data/session/uwsm/env-nova" >"$SCRATCH/env-nova"
  env -i PATH=/usr/bin XDG_CURRENT_DESKTOP=Nova:Hyprland sh -euc '. "$1"; env' _ "$SCRATCH/env-nova" |
    grep -vE '^(PATH|_|PWD|SHLVL)=' >"$SCRATCH/session.env"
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
  grep -qx 'XDG_CURRENT_DESKTOP=Nova:Hyprland' "$SCRATCH/session.env"
  xdg xdg-settings get default-web-browser
  xdg xdg-settings check default-web-browser google-chrome.desktop
  xdg xdg-mime query default x-scheme-handler/https
  [ ! -s "$SCRATCH/asked" ]
}

# When this fails, xdg-utils has learnt to leave X alone in a desktop it does
# not know, and env-nova's DE can go.
@test "without DE, xdg-utils asks the X server's root window" {
  xdg -u DE xdg-mime query default x-scheme-handler/https
  grep -q '^xprop -root' "$SCRATCH/asked"
}
