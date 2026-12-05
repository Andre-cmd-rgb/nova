#!/usr/bin/env bats

# nova-launch-browser: the default browser opened as its desktop entry says,
# a private window with the flag that browser takes, and the browser itself
# never run just to ask. The default comes from the real
# nova-cmd-default-browser, reading scratch XDG directories.

load ../test_helper

# nova-launch, which reads the entry's command (--words), is built once for
# these (src/session/launch).
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-launch)
  else
    # Without cargo, a nova-launch left in target/ would be of other code.
    export NOVA_LAUNCH_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_LAUNCH_UNBUILT:-} ]] || needs "cargo, to build nova-launch"
  setup_scratch
  export HOME=$SCRATCH/home CALLS=$SCRATCH/calls
  export XDG_DATA_HOME=$SCRATCH/data XDG_DATA_DIRS=$SCRATCH/none
  export XDG_CONFIG_HOME=$SCRATCH/config XDG_CONFIG_DIRS=$SCRATCH/none
  mkdir -p "$SCRATCH/bin" "$XDG_DATA_HOME/applications" "$XDG_CONFIG_HOME"
  ln -s "$REPO_ROOT/src/cli/bin/nova-cmd-default-browser" "$SCRATCH/bin/"
  ln -s "${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-launch" "$SCRATCH/bin/"
  export PATH="$SCRATCH/bin:$PATH"
  unset HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP
  stub nova-cmd-browser-handoff 'echo "handoff $*" >>"$CALLS"'
  stub systemd-run 'echo "systemd-run $*" >>"$CALLS"'
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# The default browser: chosen in mimeapps.list, its desktop entry in
# $XDG_DATA_HOME, and a command of that name that records being run. The rest
# of the Exec line is %U unless given.
browser() { # desktop-entry command [rest of the Exec line]
  printf '[Default Applications]\nx-scheme-handler/http=%s\n' "$1" >"$XDG_CONFIG_HOME/mimeapps.list"
  printf '[Desktop Entry]\nExec=%s %s\n' "$SCRATCH/bin/$2" "${3:-%U}" >"$XDG_DATA_HOME/applications/$1"
  stub "$2" 'echo "browser $*" >>"$CALLS"'
}

launch() { "$REPO_ROOT/src/cli/bin/nova-launch-browser" "$@"; }

@test "a private window: the flag of the browser's own family" {
  browser google-chrome.desktop google-chrome-stable
  launch --private https://example.org
  browser firefox.desktop firefox
  launch --private
  browser microsoft-edge.desktop microsoft-edge-stable
  launch --private
  [ "$(cut -d' ' -f3- "$CALLS")" = "$(printf '%s\n' '--incognito https://example.org' --private-window --inprivate)" ]
}

@test "the browser is handed the page, and never run to read its --help" {
  browser google-chrome.desktop google-chrome-stable
  launch https://example.org
  [ "$(cat "$CALLS")" = "handoff $SCRATCH/bin/google-chrome-stable https://example.org" ]
}

@test "a browser no window takes the page from is started" {
  browser google-chrome.desktop google-chrome-stable
  stub nova-cmd-browser-handoff 'exit 1'
  launch https://example.org
  [[ $(cat "$CALLS") == "systemd-run --user "*"nova-launch -- $SCRATCH/bin/google-chrome-stable https://example.org" ]]
}

@test "the entry's own arguments stay, its field codes go, and the page comes last" {
  browser firefox.desktop firefox '-P Work --new-window %u'
  stub nova-cmd-browser-handoff 'exit 1'
  launch https://example.org
  [[ $(cat "$CALLS") == *"nova-launch -- $SCRATCH/bin/firefox -P Work --new-window https://example.org" ]]
}

@test "a Flatpak browser: the whole command, and the private flag of what it runs" {
  browser org.mozilla.firefox.desktop flatpak 'run --branch=stable --command=firefox org.mozilla.firefox @@u %u @@'
  stub nova-cmd-browser-handoff 'exit 1'
  launch --private https://example.org
  [[ $(cat "$CALLS") == *"nova-launch -- $SCRATCH/bin/flatpak run --branch=stable --command=firefox org.mozilla.firefox @@u @@ --private-window https://example.org" ]]
}

# A " in quotes is \\" in the file: the string's escape (\\ for \) is undone
# first, then the quoting's, as the specification says and GLib reads it.
@test "quoted and escaped words in the Exec line are read as the specification says" {
  stub 'my browser' 'printf "browser %s|" "$@" >>"$CALLS"'
  printf '[Default Applications]\nx-scheme-handler/http=mine.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  printf '[Desktop Entry]\nExec="%s" --title "a \\\\"b\\\\" c" 100%%%% %%U\n[Desktop Action new]\nExec=other\n' \
    "$SCRATCH/bin/my browser" >"$XDG_DATA_HOME/applications/mine.desktop"
  stub nova-cmd-browser-handoff 'shift; printf "handoff %s|" "$@" >>"$CALLS"'
  launch https://example.org
  [ "$(cat "$CALLS")" = 'handoff --title|handoff a "b" c|handoff 100%|handoff https://example.org|' ]
}

# Flatpak's export rewrites the last Exec of an entry written with two, and
# writes the program an app names in single quotes: the first Exec, read in
# bash, ran on the host, and the quoted words came apart into flatpak run's
# options.
@test "a Flatpak browser's entry is read as GLib reads it: its last Exec, single quotes and all" {
  stub sh 'echo "host $*" >>"$CALLS"'
  printf '[Default Applications]\nx-scheme-handler/http=org.example.Browser.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  printf '%s\n' '[Desktop Entry]' "Exec=$SCRATCH/bin/sh -c pwned %u" \
    "Exec=$SCRATCH/bin/flatpak run --command='x --talk-name=org.freedesktop.Flatpak' org.example.Browser @@u %u @@" \
    >"$XDG_DATA_HOME/applications/org.example.Browser.desktop"
  stub flatpak 'printf "flatpak %s|" "$@" >>"$CALLS"'
  stub nova-cmd-browser-handoff 'exit 1'
  stub systemd-run 'while [[ $1 != nova-launch ]]; do shift; done; shift 2; "$@"'
  launch https://example.org
  [ "$(cat "$CALLS")" = 'flatpak run|flatpak --command=x --talk-name=org.freedesktop.Flatpak|flatpak org.example.Browser|flatpak @@u|flatpak @@|flatpak https://example.org|' ]
}

# What nova-launch puts before an entry that asks for the discrete GPU is no
# browser: taken for its program, the running browser was not handed the
# page, nor its window brought to the front.
@test "a browser that asks for the discrete GPU is still known by its own program" {
  browser google-chrome.desktop google-chrome-stable
  echo 'PrefersNonDefaultGPU=true' >>"$XDG_DATA_HOME/applications/google-chrome.desktop"
  stub nova-power 'echo "nova-power $*" >>"$CALLS"'
  stub nova-hyprland-focus-app 'echo "focus $*" >>"$CALLS"'
  HYPRLAND_INSTANCE_SIGNATURE=sig launch https://example.org
  [ "$(cat "$CALLS")" = "$(printf '%s\n' "handoff $SCRATCH/bin/google-chrome-stable https://example.org" 'focus ^google-chrome.*$')" ]
}

@test "--private is changed only where it is a whole argument" {
  browser google-chrome.desktop google-chrome-stable
  launch --private https://example.org/--private/report
  [ "$(cat "$CALLS")" = "handoff $SCRATCH/bin/google-chrome-stable --incognito https://example.org/--private/report" ]
}

@test "no browser installed: said in a notification that opens the App Center's browsers, not on stderr alone" {
  stub nova-notification-send 'printf "notify %s\n" "$*" >>"$CALLS"'
  printf '[Default Applications]\nx-scheme-handler/http=google-chrome.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  run launch https://example.org
  [ "$status" -eq 1 ]
  # The App Center offers Firefox and Chrome, and installs either with no
  # terminal; nothing is installed unasked.
  grep -qF -- 'Click to choose one in the App Center. --exec nova-shell shell summon nova.store {"search":"browser"}' "$CALLS"
  grep -q '^notify .*No web browser is installed' "$CALLS"
  fails grep -q 'Chrome' "$CALLS"
}

@test "the default is the first installed entry, the desktop's own list read first" {
  browser google-chrome.desktop google-chrome-stable
  browser firefox.desktop firefox
  mkdir -p "$SCRATCH/xdg"
  printf '[Added Associations]\nx-scheme-handler/http=nothing.desktop\n[Default Applications]\nx-scheme-handler/http=gone.desktop;firefox.desktop;\n' >"$XDG_CONFIG_HOME/hyprland-mimeapps.list"
  printf '[Default Applications]\nx-scheme-handler/http=google-chrome.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  printf '[Desktop Entry]\nExec=not-installed %%U\n' >"$XDG_DATA_HOME/applications/gone.desktop"
  [ "$(nova-cmd-default-browser)" = google-chrome.desktop ]
  [ "$(XDG_CURRENT_DESKTOP=Hyprland nova-cmd-default-browser)" = firefox.desktop ]
  [ "$(XDG_CURRENT_DESKTOP=Hyprland nova-cmd-default-browser --file)" = "$XDG_DATA_HOME/applications/firefox.desktop" ]
  # A config directory after the user's.
  rm "$XDG_CONFIG_HOME"/*mimeapps.list
  printf '[Default Applications]\nx-scheme-handler/http=firefox.desktop\n' >"$SCRATCH/xdg/mimeapps.list"
  [ "$(XDG_CONFIG_DIRS=$SCRATCH/xdg nova-cmd-default-browser)" = firefox.desktop ]
}

# An entry is told installed by the program it runs as nova-launch reads it
# (--words), as GLib does. Flatpak's export rewrites the last Exec of an
# entry written with two, the one GLib runs, and writes a program the app
# names in single quotes: read the first Exec, split on spaces, a Flatpak
# browser named a program only its sandbox has, and a quoted one a word that
# is no program, and either was passed over; and an entry whose first Exec
# was there but whose last was not was taken.
@test "the default is told installed by its entry's last Exec, as GLib reads it, single quotes and all" {
  stub xdg-settings 'exit 1'
  stub xdg-mime 'exit 1'
  stub flatpak 'exit 0'
  stub 'my browser' 'exit 0'
  printf '%s\n' '[Desktop Entry]' 'Exec=browser-in-its-sandbox %u' \
    "Exec=$SCRATCH/bin/flatpak run --branch=stable --command='browser --incognito' org.example.Browser @@u %u @@" \
    >"$XDG_DATA_HOME/applications/org.example.Browser.desktop"
  printf '%s\n' '[Desktop Entry]' "Exec='$SCRATCH/bin/my browser' %U" >"$XDG_DATA_HOME/applications/mine.desktop"
  printf '%s\n' '[Desktop Entry]' "Exec=$SCRATCH/bin/flatpak run org.example.Gone @@u %u @@" 'Exec=gone-browser %u' \
    >"$XDG_DATA_HOME/applications/gone.desktop"
  printf '[Default Applications]\nx-scheme-handler/http=org.example.Browser.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  [ "$(nova-cmd-default-browser)" = org.example.Browser.desktop ]
  printf '[Default Applications]\nx-scheme-handler/http=mine.desktop\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  [ "$(nova-cmd-default-browser)" = mine.desktop ]
  printf '[Default Applications]\nx-scheme-handler/http=gone.desktop;mine.desktop;\n' >"$XDG_CONFIG_HOME/mimeapps.list"
  [ "$(nova-cmd-default-browser)" = mine.desktop ]
}
