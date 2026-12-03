#!/usr/bin/env bats

# Which app opens a file nobody picked one for: Nova's defaults
# (data/mime/mimeapps.list, and a new account's ~/.config/mimeapps.list from
# the skel), looked up by GLib itself (gio mime), as Files and every GTK app
# look them up, over those files and stand-ins for the apps alone.

load ../test_helper

setup() {
  if ! command -v gio >/dev/null; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # what was never run.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "gio is missing" >&2; return 1; }
    skip "no gio"
  fi
  setup_scratch
  mkdir -p "$SCRATCH/share/applications" "$SCRATCH/config" "$SCRATCH/home" "$SCRATCH/data"
  cp "$REPO_ROOT/data/mime/mimeapps.list" "$SCRATCH/share/applications/"
  # The apps, with the types their own desktop entries claim.
  app org.gnome.TextEditor 'text/plain;application/x-zerosize;'
  app com.microsoft.VSCode 'text/plain;inode/directory;'
  app google-chrome 'text/html;x-scheme-handler/http;x-scheme-handler/https;application/pdf;'
}

teardown() { teardown_scratch; }

app() { # id types
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=true %%U\nMimeType=%s\n' "$1" "$2" \
    >"$SCRATCH/share/applications/$1.desktop"
}

# The app GLib opens a type in.
default_for() { # type
  env -i HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/config" XDG_DATA_HOME="$SCRATCH/data" \
    XDG_DATA_DIRS="$SCRATCH/share" PATH=/usr/bin gio mime "$1" | sed -n 's/^Default application for .*: //p'
}

@test "text files, and the code and settings files people open to read, open in Text Editor, ahead of VS Code" {
  local type
  for type in text/plain text/markdown text/x-log application/x-shellscript application/json text/x-python; do
    [ "$(default_for "$type")" = org.gnome.TextEditor.desktop ]
  done
  # Every type VS Code is named for, Text Editor first.
  fails grep -v '^[a-z/+.-]*=org\.gnome\.TextEditor\.desktop;com\.microsoft\.VSCode\.desktop;code\.desktop;$' \
    <(grep 'VSCode' "$REPO_ROOT/data/mime/mimeapps.list")
}

@test "a new account's own list says the same, and the web is still Chrome's" {
  cp "$REPO_ROOT/data/skel/.config/mimeapps.list" "$SCRATCH/config/"
  [ "$(default_for text/plain)" = org.gnome.TextEditor.desktop ]
  [ "$(default_for x-scheme-handler/https)" = google-chrome.desktop ]
}

@test "without Text Editor, VS Code" {
  rm "$SCRATCH/share/applications/org.gnome.TextEditor.desktop"
  [ "$(default_for text/plain)" = com.microsoft.VSCode.desktop ]
}

# Nova's package brings it, so a fresh install has it, from the stick's
# packages too (nova-install --list-packages, resolved with every
# dependency), and an existing system gets it with its next update.
@test "Text Editor comes with Nova, and follows its light or dark" {
  sed -n '/^depends=(/,/^)/p' "$REPO_ROOT/packaging/nova/PKGBUILD" | grep -qE '^  gnome-text-editor( |$)'
  grep -qx "style-variant='follow'" "$REPO_ROOT/data/mime/90_nova.gschema.override"
  grep -qx '\[org.gnome.TextEditor\]' "$REPO_ROOT/data/mime/90_nova.gschema.override"
  grep -qF 'data/mime/90_nova.gschema.override $(DESTDIR)$(PREFIX)/share/glib-2.0/schemas/90_nova.gschema.override' \
    "$REPO_ROOT/data/mime/install.mk"
}
