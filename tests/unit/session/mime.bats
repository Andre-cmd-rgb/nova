#!/usr/bin/env bats

# Which app opens a file nobody picked one for: Nova's defaults
# (data/mime/mimeapps.list, and a new account's ~/.config/mimeapps.list from
# the skel), looked up by GLib itself (gio mime), as Files and every GTK app
# look them up, over those files, stand-ins for the apps, and the system's
# MIME database: which type is a kind of which (Markdown of text/plain) is
# what carries a text/plain choice to the rest.

load ../test_helper

setup() {
  if ! command -v gio >/dev/null || ! command -v update-desktop-database >/dev/null || [[ ! -e /usr/share/mime/mime.cache ]]; then
    needs "gio, update-desktop-database and the MIME database"
  fi
  setup_scratch
  mkdir -p "$SCRATCH/share/applications" "$SCRATCH/config" "$SCRATCH/home" "$SCRATCH/data" "$SCRATCH/bin"
  # An app, when it is started, writes down its name, what it was given, and
  # the DE it was given (env.lua's, which nothing should change).
  printf '#!/bin/sh\nprintf "%%s %%s %%s\\n" "$1" "$2" "${DE-none}" >>"%s/opened"\n' "$SCRATCH" >"$SCRATCH/bin/opened-by"
  chmod +x "$SCRATCH/bin/opened-by"
  : >"$SCRATCH/opened"
  ln -s /usr/share/mime "$SCRATCH/share/mime"
  cp "$REPO_ROOT/data/mime/mimeapps.list" "$SCRATCH/share/applications/"
  # The apps, with the types their own desktop entries claim.
  app org.gnome.TextEditor 'text/plain;application/x-zerosize;'
  app com.microsoft.VSCode 'text/plain;inode/directory;'
  app google-chrome 'text/html;x-scheme-handler/http;x-scheme-handler/https;application/pdf;'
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

# An account's own list says text/plain alone where one from before Text
# Editor has the skel's old line (VS Code), or where Files' "Open With" or
# xdg-mime made an app the default for a .txt (Settings → Default Apps
# writes only the browser's types); Markdown, JSON or Python going elsewhere
# would be a choice not kept.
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
  apps_changed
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

# LocalSearch's settings as GLib reads them, with Nova's override compiled
# beside LocalSearch's own schema, as the package's hook compiles them. Its
# schema where it is installed; elsewhere (CI) a stand-in with its keys and
# defaults as LocalSearch 3.12 has them, so that a key named wrong is still
# caught.
@test "LocalSearch indexes on AC only, and still the whole home folder" {
  command -v glib-compile-schemas >/dev/null && command -v gsettings >/dev/null || needs "glib-compile-schemas and gsettings"
  local schemas=$SCRATCH/schemas
  mkdir -p "$schemas"
  local real=/usr/share/glib-2.0/schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml
  if [[ -r $real ]]; then
    cp "$real" "$schemas/"
  else
    cat >"$schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml" <<'EOF'
<schemalist>
  <schema id="org.freedesktop.Tracker3.Miner.Files" path="/org/freedesktop/tracker/miner/files/">
    <key name="index-on-battery" type="b"><default>true</default></key>
    <key name="index-on-battery-first-time" type="b"><default>true</default></key>
    <key name="index-recursive-directories" type="as"><default>[ '$HOME' ]</default></key>
  </schema>
</schemalist>
EOF
  fi
  cp "$REPO_ROOT/data/mime/90_nova.gschema.override" "$schemas/"
  glib-compile-schemas "$schemas" 2>/dev/null
  read_key() { env -i HOME="$SCRATCH/home" GSETTINGS_SCHEMA_DIR="$schemas" GSETTINGS_BACKEND=memory \
    gsettings get org.freedesktop.Tracker3.Miner.Files "$1"; }
  run read_key index-on-battery
  [ "$output" = false ]
  run read_key index-on-battery-first-time
  [ "$output" = true ]
  run read_key index-recursive-directories
  [ "$output" = "['\$HOME']" ]
}

# Nova's xdg-open, as an app runs it from the session (Chrome, to open a
# download; any app, a link): its PATH and its DE (env.lua's), and no X
# server to ask (xprop and dbus-send write down that they were run).
# xdg-utils' own xdg-open, which links go to, is a stand-in that writes down
# what it was given: the real one tries every browser it knows.
xdg_open() { # file-or-URL
  printf '#!/bin/sh\necho "$0 $*" >>"%s/asked"\nexit 1\n' "$SCRATCH" | tee "$SCRATCH/bin/xprop" >"$SCRATCH/bin/dbus-send"
  chmod +x "$SCRATCH/bin/xprop" "$SCRATCH/bin/dbus-send"
  env -i HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/config" XDG_DATA_HOME="$SCRATCH/data" \
    XDG_DATA_DIRS="$SCRATCH/share" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" PATH="$SCRATCH/bin:/usr/bin" \
    XDG_CURRENT_DESKTOP=Hyprland DE=generic NOVA_XDG_OPEN="$SCRATCH/bin/xdg-utils-open" \
    "$REPO_ROOT/src/cli/bin/xdg-open" "$@" 3>&-
}

# xdg-utils' xdg-open, a stand-in: what it was given, and its status.
xdg_utils() { # status
  printf '#!/bin/sh\necho "xdg-utils $*" >>"%s/opened"\nexit %s\n' "$SCRATCH" "$1" >"$SCRATCH/bin/xdg-utils-open"
  chmod +x "$SCRATCH/bin/xdg-utils-open"
}

# The app started, as it wrote it down, within a few seconds.
opened() { # "id what DE"
  local t
  for ((t = 0; t < 100; t++)); do
    if grep -qxF "$1" "$SCRATCH/opened"; then return 0; fi
    sleep 0.1
  done
  echo "opened: $(cat "$SCRATCH/opened")" >&2
  return 1
}

# xdg-utils' generic way, which Nova's session takes, reads the default for
# a file's exact type alone: a JSON file, a CSV, C, Rust, a shell script or a
# Makefile opened in nothing, and Chrome's "open" of a download went back to
# a browser. GIO, as Files, takes a type's parents too.
@test "xdg-open opens a file through GIO, in its type's app or its parent type's, as Files does" {
  xdg_utils 3
  printf '{"a": 1}\n' >"$SCRATCH/home/a.json"
  printf 'a,b\n1,2\n' >"$SCRATCH/home/a.csv"
  printf '#!/bin/sh\necho hi\n' >"$SCRATCH/home/a.sh"
  printf 'int main(void) { return 0; }\n' >"$SCRATCH/home/a.c"
  printf 'fn main() {}\n' >"$SCRATCH/home/a.rs"
  printf 'all:\n\ttrue\n' >"$SCRATCH/home/Makefile"
  printf 'x\n' >"$SCRATCH/home/a b.txt"
  local file
  for file in a.json a.csv a.sh a.c a.rs Makefile; do
    xdg_open "$SCRATCH/home/$file"
    opened "org.gnome.TextEditor $SCRATCH/home/$file generic"
  done
  # A file:// link, as a browser's download list gives it, with this
  # computer's name for its host or none.
  xdg_open "file://$SCRATCH/home/a%20b.txt"
  opened "org.gnome.TextEditor $SCRATCH/home/a b.txt generic"
  : >"$SCRATCH/opened"
  xdg_open "file://localhost$SCRATCH/home/a%2Ejson"
  opened "org.gnome.TextEditor $SCRATCH/home/a.json generic"
  # A path from where the app is.
  : >"$SCRATCH/opened"
  cd "$SCRATCH/home"
  xdg_open "a b.txt"
  opened "org.gnome.TextEditor $SCRATCH/home/a b.txt generic"
  fails grep -q '^xdg-utils' "$SCRATCH/opened"
  [ ! -e "$SCRATCH/asked" ]
}

# GIO reads a web page's type through GVfs: text/html, a kind of text/plain.
# Where no browser was installed yet (a fresh install online before Chrome's
# build), a link opened the page's source in Text Editor.
@test "xdg-open: a link, and any address not of a file, goes to xdg-utils' own, as before, even where a file has its name" {
  xdg_utils 0
  printf 'x\n' >"$SCRATCH/home/a.txt"
  # A file named as a link is still a link to xdg-utils and to GIO: GIO
  # took foo:bar for one, found no app, and no browser was tried.
  mkdir "$SCRATCH/home/https:"
  printf 'x\n' | tee "$SCRATCH/home/foo:bar" "$SCRATCH/home/mailto:x" >"$SCRATCH/home/https:/ex.txt"
  cd "$SCRATCH/home"
  local link
  for link in https://example.org/ http://example.org/a.txt mailto:ada@example.org steam://run/1 tg://resolve?domain=x \
    "file://$SCRATCH/home/a.txt?query=1" "file://other$SCRATCH/home/a.txt" foo:bar mailto:x https:/ex.txt; do
    : >"$SCRATCH/opened"
    xdg_open "$link"
    [ "$(cat "$SCRATCH/opened")" = "xdg-utils $link" ]
  done
  # Its own options, too.
  : >"$SCRATCH/opened"
  xdg_open --version
  [ "$(cat "$SCRATCH/opened")" = "xdg-utils --version" ]
}

@test "xdg-open: a file not there, or not readable, is xdg-utils' to say; one GIO opens nothing for ends in 4, with no browser" {
  local status
  xdg_utils 2
  status=0
  xdg_open "$SCRATCH/home/missing.txt" || status=$?
  [ "$status" -eq 2 ]
  [ "$(cat "$SCRATCH/opened")" = "xdg-utils $SCRATCH/home/missing.txt" ]
  printf 'x\n' >"$SCRATCH/home/secret.txt"
  chmod 000 "$SCRATCH/home/secret.txt"
  if [[ ! -r $SCRATCH/home/secret.txt ]]; then
    xdg_utils 5
    : >"$SCRATCH/opened"
    status=0
    xdg_open "$SCRATCH/home/secret.txt" || status=$?
    [ "$status" -eq 5 ]
    [ "$(cat "$SCRATCH/opened")" = "xdg-utils $SCRATCH/home/secret.txt" ]
  fi
  # A file:// link with a % that is no byte, or a null one: said once, as a
  # missing file is.
  xdg_utils 0
  : >"$SCRATCH/opened"
  local link
  for link in 'file:///a%zz.txt' 'file:///a%2' 'file:///a%00.txt'; do
    run xdg_open "$link"
    [ "$status" -eq 2 ]
    [ "$output" = "xdg-open: '$link' is not a valid file link: a % must be followed by two hex digits, not 00" ]
  done
  [ ! -s "$SCRATCH/opened" ]
  # A type no app opens: GIO's error, once, and xdg-utils' "failed" status.
  xdg_utils 0
  : >"$SCRATCH/opened"
  printf '\0\1\2' >"$SCRATCH/home/a.bin"
  status=0
  run xdg_open "$SCRATCH/home/a.bin"
  [ "$status" -eq 4 ]
  [ "$(grep -c . <<<"$output")" -eq 1 ]
  [[ $output == "gio: "* ]]
  [ ! -s "$SCRATCH/opened" ]
}
