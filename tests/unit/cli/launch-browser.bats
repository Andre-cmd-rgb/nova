#!/usr/bin/env bats

# The default browser: which it is, as GLib itself has it (gio mime, over
# scratch folders), opened as its desktop entry says, and another one set.
# nova-launch, which runs the entries (src/session/launch), is a stand-in.

load ../test_helper

setup() {
  command -v gio >/dev/null || needs gio
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls XDG_CURRENT_DESKTOP=Nova:Hyprland
  export XDG_DATA_HOME=$SCRATCH/data XDG_DATA_DIRS=$SCRATCH/share
  export XDG_CONFIG_HOME=$SCRATCH/config XDG_CONFIG_DIRS=$SCRATCH/none
  mkdir -p "$HOME" "$SCRATCH/bin" "$XDG_DATA_HOME/applications" "$SCRATCH/share/applications" "$XDG_CONFIG_HOME"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  : >"$CALLS"
  stub nova-launch
  stub nova-notification-send
  stub nova-hyprland-focus-app
  stub nova-home
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# An installed browser: its entry, as its package has it, and its program.
browser() { # entry program [name]
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s %%U\nMimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;\n' \
    "${3:-$2}" "$SCRATCH/bin/$2" >"$SCRATCH/share/applications/$1"
  stub "$2"
  update-desktop-database "$SCRATCH/share/applications"
}

choose() { printf '[Default Applications]\nx-scheme-handler/https=%s\n' "$1" >"$XDG_CONFIG_HOME/mimeapps.list"; }

# The calls, once the one made in the background is there.
calls() { # how-many
  local tries
  for ((tries = 0; tries < 100; tries++)); do
    (($(wc -l <"$CALLS") < $1)) || break
    sleep 0.05
  done
  LC_ALL=C sort "$CALLS"
}

@test "a page opens in the default browser, whose window comes to the front" {
  browser firefox.desktop firefox
  browser google-chrome.desktop google-chrome-stable
  choose google-chrome.desktop
  nova-launch-browser https://example.org
  [ "$(calls 2)" = 'nova-hyprland-focus-app ^google-chrome$
nova-launch -- google-chrome.desktop https://example.org' ]
}

# Its entry is com.google.Chrome, and its window google-chrome.
@test "a page brings Flathub's Chrome to the front too" {
  browser com.google.Chrome.desktop chrome 'Google Chrome'
  printf 'StartupWMClass=google-chrome\n\n[Desktop Action new-window]\nName=New Window\n' \
    >>"$SCRATCH/share/applications/com.google.Chrome.desktop"
  choose com.google.Chrome.desktop
  nova-launch-browser https://example.org
  [ "$(calls 2)" = 'nova-hyprland-focus-app ^(com.google.Chrome|google-chrome)$
nova-launch -- com.google.Chrome.desktop https://example.org' ]
}

@test "with no page the browser itself opens, and a private window by the entry's own action" {
  browser firefox.desktop firefox
  choose firefox.desktop
  nova-launch-browser
  nova-launch-browser --private
  [ "$(cat "$CALLS")" = 'nova-launch -- firefox.desktop
nova-launch -- firefox.desktop:new-private-window' ]
}

@test "no browser installed: a notification that opens the App Center's browsers" {
  choose google-chrome.desktop
  run nova-launch-browser https://example.org
  [ "$status" -eq 1 ]
  grep -qF -- '-- No web browser is installed Click to choose one in the App Center. --exec nova-shell shell summon nova.store {"search":"browser"}' "$CALLS"
  fails grep -q '^nova-launch ' "$CALLS"
}

@test "the default is the one you chose, of those installed, the choice for Nova alone first" {
  browser firefox.desktop firefox
  browser google-chrome.desktop google-chrome-stable
  choose google-chrome.desktop
  [ "$(nova-cmd-default-browser)" = google-chrome.desktop ]
  [ "$(nova-default-browser)" = chrome ]
  printf '[Default Applications]\nx-scheme-handler/https=gone.desktop;firefox.desktop;\n' >"$XDG_CONFIG_HOME/nova-mimeapps.list"
  [ "$(nova-cmd-default-browser)" = firefox.desktop ]
  # One Nova has no name for is said by its entry.
  browser org.example.Browser.desktop example-browser
  printf '[Default Applications]\nx-scheme-handler/https=org.example.Browser.desktop;\n' >"$XDG_CONFIG_HOME/nova-mimeapps.list"
  [ "$(nova-default-browser)" = org.example.Browser.desktop ]
}

@test "a browser set as the default opens pages and links, in the list every app reads" {
  browser firefox.desktop firefox
  browser google-chrome.desktop google-chrome-stable
  choose google-chrome.desktop
  [ "$(nova-default-browser --installed)" = $'chrome\nfirefox' ]
  run nova-default-browser firefox
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # The list is the person's own: nova-home keeps what it was.
  [ "$(grep -n '' "$CALLS" | grep -v firefox)" = "1:nova-home adopt $XDG_CONFIG_HOME/mimeapps.list
2:nova-home wrote $XDG_CONFIG_HOME/mimeapps.list
$(grep -n '^nova-notification-send .*Firefox is now the default browser' "$CALLS")" ]
  local type
  for type in x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml; do
    grep -qF "$type=firefox.desktop" "$XDG_CONFIG_HOME/mimeapps.list"
  done
  [ "$(nova-default-browser)" = firefox ]
}

# The App Center gets most browsers from Flathub, whose apps have no command.
@test "a browser from Flathub, and one Nova has no name for, are offered and set like any other" {
  browser firefox.desktop firefox
  browser com.google.Chrome.desktop chrome 'Google Chrome'
  browser org.example.Browser.desktop example 'Example Browser'
  choose firefox.desktop
  [ "$(nova-default-browser --installed)" = $'chrome\nfirefox\norg.example.Browser.desktop Example Browser' ]
  nova-default-browser chrome
  [ "$(nova-cmd-default-browser)" = com.google.Chrome.desktop ]
  [ "$(nova-default-browser)" = chrome ]
  nova-default-browser org.example.Browser.desktop
  [ "$(nova-default-browser)" = org.example.Browser.desktop ]
  grep -q '^nova-notification-send .*Example Browser is now the default browser' "$CALLS"
  # There twice: the package's by its name, Flathub's by its own.
  browser google-chrome.desktop google-chrome-stable
  [ "$(nova-default-browser --installed)" = $'chrome\ncom.google.Chrome.desktop Google Chrome\nfirefox\norg.example.Browser.desktop Example Browser' ]
  nova-default-browser com.google.Chrome.desktop
  [ "$(nova-default-browser)" = com.google.Chrome.desktop ]
  nova-default-browser chrome
  [ "$(nova-cmd-default-browser)" = google-chrome.desktop ]
}

@test "a list nova-home says to leave alone is left alone" {
  browser firefox.desktop firefox
  browser google-chrome.desktop google-chrome-stable
  choose google-chrome.desktop
  stub nova-home 'exit 1'
  run nova-default-browser firefox
  [ "$status" -eq 1 ]
  [ "$(nova-default-browser)" = chrome ]
  fails grep -q '^nova-notification-send' "$CALLS"
}

@test "one that is not installed, or that Nova does not know, is not set" {
  browser firefox.desktop firefox
  choose firefox.desktop
  run nova-default-browser zen
  [ "$status" -eq 1 ]
  [[ $output == *"nova-default-browser: Zen is not installed" ]]
  run nova-default-browser lynx
  [ "$status" -eq 2 ]
  [ "$(nova-default-browser)" = firefox ]
}
