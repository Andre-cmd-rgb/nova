#!/usr/bin/env bats

# Which app opens a file nobody picked one for: Nova's defaults
# (data/mime/mimeapps.list, and a new account's ~/.config/mimeapps.list from
# the skel), looked up by GLib itself (gio mime), as Files and every GTK app
# look them up, over those files, stand-ins for the apps, and the system's
# MIME database: which type is a kind of which (Markdown of text/plain) is
# what carries a text/plain choice to the rest.

load ../test_helper

setup() {
  if ! command -v gio >/dev/null || [[ ! -e /usr/share/mime/mime.cache ]]; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # what was never run.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "gio or shared-mime-info is missing" >&2; return 1; }
    skip "no gio, or no MIME database"
  fi
  setup_scratch
  mkdir -p "$SCRATCH/share/applications" "$SCRATCH/config" "$SCRATCH/home" "$SCRATCH/data"
  ln -s /usr/share/mime "$SCRATCH/share/mime"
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
  for type in text/plain text/markdown text/x-log text/csv application/json application/yaml application/toml \
    text/x-python text/x-csrc text/rust text/x-shellscript application/x-shellscript; do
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

# Settings → Default Apps, and an account from before Text Editor, say
# text/plain alone; Markdown, JSON or Python going elsewhere would be a
# choice not kept.
@test "an account's own text/plain choice carries to the kinds of text" {
  printf '[Default Applications]\ntext/plain=com.microsoft.VSCode.desktop;\n' >"$SCRATCH/config/mimeapps.list"
  local type
  for type in text/plain text/markdown text/x-log text/csv application/json application/yaml application/toml text/x-python text/x-csrc text/rust; do
    [ "$(default_for "$type")" = com.microsoft.VSCode.desktop ]
  done
  # Nova's own list names text/plain, and the shell scripts the MIME
  # database counts as programs, not text, and no other kind of text.
  [ "$(grep -c '=org\.gnome\.TextEditor\.desktop;' "$REPO_ROOT/data/mime/mimeapps.list")" -eq 2 ]
  grep -q '^text/plain=' "$REPO_ROOT/data/mime/mimeapps.list"
  grep -q '^application/x-shellscript=' "$REPO_ROOT/data/mime/mimeapps.list"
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
