#!/usr/bin/env bats

# Which app opens a file nobody picked one for, in Nova and in the desktop
# beside it: data/mime/nova-mimeapps.list, looked up by GLib itself (gio mime)
# as Files and every GTK app look it up, over stand-ins for the apps and the
# MIME database; and the same through xdg-utils, as other apps open things.

load ../test_helper

# The MIME database, whose kinds of types are what carries a choice for text
# to Markdown and JSON.
setup_file() {
  command -v update-mime-database >/dev/null || return 0
  mkdir -p "$BATS_FILE_TMPDIR/mime/packages"
  cp /usr/share/mime/packages/freedesktop.org.xml "$BATS_FILE_TMPDIR/mime/packages/"
  update-mime-database "$BATS_FILE_TMPDIR/mime"
}

setup() {
  local tool
  for tool in gio update-desktop-database update-mime-database xdg-open xdg-settings; do
    command -v "$tool" >/dev/null || needs "$tool"
  done
  setup_scratch
  mkdir -p "$SCRATCH/share/applications" "$SCRATCH/config" "$SCRATCH/home" "$SCRATCH/data" "$SCRATCH/bin"
  # An app, when it is started, writes down its name and what it was given.
  printf '#!/bin/sh\necho "$*" >>"%s/opened"\n' "$SCRATCH" >"$SCRATCH/bin/opened-by"
  chmod +x "$SCRATCH/bin/opened-by"
  : >"$SCRATCH/opened"
  ln -s "$BATS_FILE_TMPDIR/mime" "$SCRATCH/share/mime"
  cp "$REPO_ROOT/data/mime/nova-mimeapps.list" "$SCRATCH/share/applications/"
  # The apps, with the types their own desktop entries claim: Nova's, and
  # those of the KDE Plasma beside it, which alone has a list for everyone.
  app org.gnome.TextEditor 'text/plain;application/x-zerosize;'
  app com.microsoft.VSCode 'text/plain;inode/directory;'
  app org.gnome.Nautilus 'inode/directory;'
  app org.kde.dolphin 'inode/directory;'
  app org.kde.kate 'text/plain;'
  app org.example.Browser 'text/html;x-scheme-handler/http;x-scheme-handler/https;'
  printf '[Default Applications]\ninode/directory=org.kde.dolphin.desktop;\ntext/plain=org.kde.kate.desktop;\n' \
    >"$SCRATCH/share/applications/kde-mimeapps.list"
  apps_changed
}

# The desktop database GIO reads the apps' types from, mimeinfo.cache, as
# pacman's hook makes it on a real system.
apps_changed() { update-desktop-database "$SCRATCH/share/applications"; }

teardown() { teardown_scratch; }

app() { # id types
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s %s %%U\nMimeType=%s\n' "$1" "$SCRATCH/bin/opened-by" "$1" "$2" \
    >"$SCRATCH/share/applications/$1.desktop"
}

# The app GLib opens a type in, in Nova unless another desktop is named.
default_for() { # type [desktops]
  env -i HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/config" XDG_CONFIG_DIRS="$SCRATCH/none" \
    XDG_DATA_HOME="$SCRATCH/data" XDG_DATA_DIRS="$SCRATCH/share" XDG_CURRENT_DESKTOP="${2:-Nova:Hyprland}" \
    PATH=/usr/bin gio mime "$1" | sed -n 's/^Default application for .*: //p'
}

@test "text files, and the code and settings files people open to read, open in Text Editor, ahead of VS Code" {
  local type
  for type in text/plain text/markdown text/x-log text/csv application/json application/yaml application/toml \
    text/x-python text/x-csrc text/rust text/x-shellscript application/x-shellscript; do
    [ "$(default_for "$type")" = org.gnome.TextEditor.desktop ]
  done
}

@test "a PDF opens in the PDF reader, not in a browser that claims it too" {
  app org.gnome.Papers 'application/pdf;'
  app org.example.Browser 'text/html;application/pdf;'
  apps_changed
  [ "$(default_for application/pdf)" = org.gnome.Papers.desktop ]
}

@test "another desktop on the computer has none of Nova's choices" {
  [ "$(default_for inode/directory)" = org.gnome.Nautilus.desktop ]
  [ "$(default_for inode/directory KDE)" = org.kde.dolphin.desktop ]
  [ "$(default_for text/plain KDE)" = org.kde.kate.desktop ]
  printf '[Default Applications]\ntext/plain=org.kde.kate.desktop;\n' >"$SCRATCH/share/applications/mimeapps.list"
  [ "$(default_for text/plain Hyprland)" = org.kde.kate.desktop ]
  [ "$(default_for text/plain)" = org.gnome.TextEditor.desktop ]
}

@test "a link to an app opens in the App Center in Nova, and never in another desktop" {
  sed 's/^TryExec=.*//; s/^Exec=nova /Exec=true /' "$REPO_ROOT/src/apps/data/nova-app-store.desktop" >"$SCRATCH/share/applications/nova-app-store.desktop"
  apps_changed
  [ "$(default_for x-scheme-handler/appstream)" = nova-app-store.desktop ]
  [ -z "$(default_for x-scheme-handler/appstream KDE)" ]
  app org.kde.discover.urlhandler 'x-scheme-handler/appstream;'
  apps_changed
  [ "$(default_for x-scheme-handler/appstream)" = nova-app-store.desktop ]
  [ "$(default_for x-scheme-handler/appstream KDE)" = org.kde.discover.urlhandler.desktop ]
}

# Files' "Open With" and xdg-mime name text/plain alone: Markdown, JSON or
# Python going elsewhere would be a choice not kept.
@test "your own choice wins, and one for text carries to the kinds of text" {
  printf '[Default Applications]\ntext/plain=com.microsoft.VSCode.desktop;\ninode/directory=org.kde.dolphin.desktop;\n' \
    >"$SCRATCH/config/mimeapps.list"
  [ "$(default_for inode/directory)" = org.kde.dolphin.desktop ]
  local type
  for type in text/plain text/markdown text/x-log text/csv application/json application/yaml application/toml text/x-python text/x-csrc text/rust; do
    [ "$(default_for "$type")" = com.microsoft.VSCode.desktop ]
  done
}

@test "an app that is not installed is passed over" {
  rm "$SCRATCH/share/applications/org.gnome.TextEditor.desktop"
  apps_changed
  [ "$(default_for text/plain)" = com.microsoft.VSCode.desktop ]
}

# LocalSearch's setting as GLib reads it, with Nova's override compiled beside
# LocalSearch's own schema, as the package's hook compiles them: its schema
# where it is installed, elsewhere (CI) a stand-in with its keys and defaults.
@test "in Nova alone, LocalSearch waits for the charger" {
  command -v glib-compile-schemas >/dev/null && command -v gsettings >/dev/null || needs "glib-compile-schemas and gsettings"
  local schemas=$SCRATCH/schemas
  mkdir -p "$schemas"
  local real=/usr/share/glib-2.0/schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml
  if [[ -r $real ]]; then
    cp "$real" "$schemas/"
  else
    cat >"$schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml" <<'XML'
<schemalist>
  <schema id="org.freedesktop.Tracker3.Miner.Files" path="/org/freedesktop/tracker/miner/files/">
    <key name="index-on-battery" type="b"><default>true</default></key>
  </schema>
</schemalist>
XML
  fi
  cp "$REPO_ROOT/data/mime/90_nova.gschema.override" "$schemas/"
  glib-compile-schemas --strict "$schemas"
  on_battery() { env -i HOME="$SCRATCH/home" PATH=/usr/bin GSETTINGS_SCHEMA_DIR="$schemas" GSETTINGS_BACKEND=memory \
    XDG_CURRENT_DESKTOP="$1" gsettings get org.freedesktop.Tracker3.Miner.Files index-on-battery; }
  [ "$(on_battery Nova:Hyprland)" = false ]
  [ "$(on_battery KDE)" = true ]
}

# xdg-utils, as an app runs it from the session (Chrome, to open a download;
# any app, a link): with the environment env-nova gives, and an X server's
# xprop and a dbus-send that write down that they were run.
xdg() { # command...
  local tool
  for tool in xprop dbus-send; do
    printf '#!/bin/sh\necho "$0 $*" >>"%s/asked"\nexit 1\n' "$SCRATCH" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
  sed 's|/usr/lib/nova/bin/nova-launch|true|' "$REPO_ROOT/data/session/uwsm/env-nova" >"$SCRATCH/env-nova"
  env -i HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/config" XDG_DATA_HOME="$SCRATCH/data" \
    XDG_DATA_DIRS="$SCRATCH/share" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH="$SCRATCH/bin:/usr/bin" \
    XDG_CURRENT_DESKTOP=Nova:Hyprland DISPLAY=:7 \
    sh -c '. "$1"; shift; exec "$@"' _ "$SCRATCH/env-nova" "$@" 3>&-
}

# The app started, as it wrote it down, within a few seconds.
opened() { # "id what"
  local t
  for ((t = 0; t < 100; t++)); do
    if grep -qxF "$1" "$SCRATCH/opened"; then return 0; fi
    sleep 0.1
  done
  echo "opened: $(cat "$SCRATCH/opened")" >&2
  return 1
}

# xdg-utils has a way for a desktop it does not know, which reads the default
# for a file's exact type alone: JSON, C, a Makefile opened in nothing.
@test "xdg-open opens a file in its type's app or its parent type's, as Files does" {
  printf '{"a": 1}\n' >"$SCRATCH/home/a.json"
  printf 'int main(void) { return 0; }\n' >"$SCRATCH/home/a.c"
  printf 'all:\n\ttrue\n' >"$SCRATCH/home/Makefile"
  printf 'x\n' >"$SCRATCH/home/a b.txt"
  local file
  for file in a.json a.c Makefile 'a b.txt'; do
    xdg xdg-open "$SCRATCH/home/$file"
    opened "org.gnome.TextEditor $SCRATCH/home/$file"
  done
  : >"$SCRATCH/opened"
  # As a browser's download list gives it.
  xdg xdg-open "file://$SCRATCH/home/a%20b.txt"
  opened "org.gnome.TextEditor $SCRATCH/home/a b.txt"
}

@test "xdg-open opens a link in the default browser" {
  xdg xdg-open 'https://example.org/a?b=c&d=e'
  opened 'org.example.Browser https://example.org/a?b=c&d=e'
}

@test "xdg-open: a file that is not there, or that nothing opens, is an error and opens nothing" {
  printf '\0\1\2' >"$SCRATCH/home/a.bin"
  local file
  for file in missing.txt a.bin; do
    run xdg xdg-open "$SCRATCH/home/$file"
    [ "$status" -ne 0 ]
    [ -n "$output" ]
  done
  [ ! -s "$SCRATCH/opened" ]
}

# Each would start XWayland to ask it.
@test "xdg-utils asks nothing of the X server in Nova's session" {
  xdg xdg-open https://example.org/
  [ "$(xdg xdg-settings get default-web-browser)" = org.example.Browser.desktop ]
  [ "$(xdg xdg-settings check default-web-browser org.example.Browser.desktop)" = yes ]
  [ "$(xdg xdg-mime query default inode/directory)" = org.gnome.Nautilus.desktop ]
  [ ! -e "$SCRATCH/asked" ] || { cat "$SCRATCH/asked"; false; }
}
