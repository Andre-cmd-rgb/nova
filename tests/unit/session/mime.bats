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
  mkdir -p "$SCRATCH"/{share,look,flatpak}/applications "$SCRATCH/config" "$SCRATCH/home" "$SCRATCH/data" "$SCRATCH/bin"
  # An app, when it is started, writes down its name and what it was given.
  printf '#!/bin/sh\necho "$*" >>"%s/opened"\n' "$SCRATCH" >"$SCRATCH/bin/opened-by"
  chmod +x "$SCRATCH/bin/opened-by"
  : >"$SCRATCH/opened"
  ln -s "$BATS_FILE_TMPDIR/mime" "$SCRATCH/share/mime"
  cp "$REPO_ROOT/data/mime/nova-mimeapps.list" "$SCRATCH/share/applications/"
  cp "$REPO_ROOT/data/mime/mimeapps.list" "$SCRATCH/look/applications/"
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
apps_changed() { update-desktop-database "$SCRATCH/share/applications" "$SCRATCH/flatpak/applications"; }

teardown() { teardown_scratch; }

app() { # id types [folder]
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s %s %%U\nMimeType=%s\n' "$1" "$SCRATCH/bin/opened-by" "$1" "$2" \
    >"$SCRATCH/${3:-share}/applications/$1.desktop"
}

# The app GLib opens a type in, in Nova unless another desktop is named. In Nova
# a folder of its own comes first (nova-look.service), then Flatpak's.
default_for() { # type [desktops]
  local dirs=$SCRATCH/flatpak:$SCRATCH/share
  [[ -n ${2:-} ]] || dirs=$SCRATCH/look:$dirs
  env -i HOME="$SCRATCH/home" XDG_CONFIG_HOME="$SCRATCH/config" XDG_CONFIG_DIRS="$SCRATCH/none" \
    XDG_DATA_HOME="$SCRATCH/data" XDG_DATA_DIRS="$dirs" XDG_CURRENT_DESKTOP="${2:-Nova:Hyprland}" \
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

@test "an app from a website opens in Nova's own card, and not in another app store" {
  cp "$REPO_ROOT/data/mime/nova-open-download.desktop" "$SCRATCH/share/applications/"
  sed 's/^TryExec=.*//; s/^Exec=nova /Exec=true /' "$REPO_ROOT/src/apps/data/nova-app-store.desktop" >"$SCRATCH/share/applications/nova-app-store.desktop"
  # GLib passes over an entry whose program is not there.
  sed -i "s|^Exec=.*|Exec=$SCRATCH/bin/opened-by %f|" "$SCRATCH/share/applications/nova-open-download.desktop"
  app cachyos-pi 'application/vnd.appimage;application/x-iso9660-appimage;'
  app org.kde.ark 'application/vnd.debian.binary-package;application/x-rpm;'
  app org.kde.discover.urlhandler 'application/vnd.flatpak.ref;x-scheme-handler/flatpak+https;'
  apps_changed
  local type
  for type in vnd.appimage vnd.debian.binary-package x-rpm vnd.microsoft.portable-executable x-msdownload x-msi \
    x-apple-diskimage vnd.android.package-archive; do
    [ "$(default_for "application/$type")" = nova-open-download.desktop ]
  done
  [ "$(default_for application/vnd.appimage KDE)" = cachyos-pi.desktop ]
  # Flathub's Install button: a link, or a file, which counts as text.
  for type in application/vnd.flatpak.ref x-scheme-handler/flatpak+https; do
    [ "$(default_for "$type")" = nova-app-store.desktop ]
  done
  # Who has what runs Windows programs runs them.
  app wine 'application/x-ms-dos-executable;application/x-msi;'
  apps_changed
  [ "$(default_for application/vnd.microsoft.portable-executable)" = wine.desktop ]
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
  [ "$(default_for text/plain)" = org.kde.kate.desktop ]
  rm "$SCRATCH/share/applications/org.kde.kate.desktop"
  apps_changed
  [ "$(default_for text/plain)" = com.microsoft.VSCode.desktop ]
}

# What CachyOS with KDE has, by what each claims, and VS Code from Flathub, whose
# folder comes before the system's. KDE's own list is not read in Nova.
on_kde() {
  rm "$SCRATCH"/share/applications/{org.gnome.TextEditor,org.gnome.Nautilus,com.microsoft.VSCode,org.example.Browser}.desktop
  app firefox 'application/json;application/pdf;audio/flac;audio/ogg;audio/webm;image/avif;image/gif;image/jpeg;image/png;image/svg+xml;image/webp;text/html;video/ogg;video/webm;x-scheme-handler/http;x-scheme-handler/https;'
  app micro 'text/plain;text/x-chdr;text/x-csrc;text/x-c++hdr;text/x-c++src;text/x-java;text/x-python;application/x-php;text/html;text/css;text/x-sql;text/x-diff;'
  app vim 'text/plain;text/x-makefile;text/x-c++hdr;text/x-c++src;text/x-chdr;text/x-csrc;text/x-java;text/x-tcl;text/x-tex;application/x-shellscript;'
  app org.kde.gwenview 'inode/directory;image/avif;image/gif;image/heif;image/jpeg;image/jxl;image/png;image/bmp;image/tiff;image/webp;image/svg+xml;'
  app satty 'image/png;image/jpeg;'
  app org.kde.okular 'application/pdf;'
  app okularApplication_md 'text/markdown;'
  app mpv 'video/mp4;video/webm;video/x-matroska;audio/mpeg;audio/flac;audio/ogg;'
  app org.kde.haruna 'video/mp4;video/webm;video/x-matroska;audio/mpeg;audio/flac;audio/ogg;'
  app com.visualstudio.code 'text/plain;inode/directory;' flatpak
  apps_changed
}

@test "beside KDE, where nothing was chosen, files open in KDE's apps and not in the browser, a terminal or VS Code" {
  on_kde
  local type
  for type in image/png image/jpeg image/gif image/webp image/avif image/heic image/svg+xml; do
    [ "$(default_for "$type")" = org.kde.gwenview.desktop ]
  done
  for type in text/plain text/markdown text/x-python text/x-csrc text/x-chdr text/x-java text/css application/json application/sql application/x-shellscript; do
    [ "$(default_for "$type")" = org.kde.kate.desktop ]
  done
  for type in video/mp4 video/webm audio/mpeg audio/flac; do
    [ "$(default_for "$type")" = org.kde.haruna.desktop ]
  done
  [ "$(default_for inode/directory)" = org.kde.dolphin.desktop ]
  [ "$(default_for application/pdf)" = org.kde.okular.desktop ]
  [ "$(default_for text/html)" = firefox.desktop ]
}

@test "an editor for the terminal, chosen for text, has code too" {
  on_kde
  printf '[Default Applications]\ntext/plain=micro.desktop;\n' >"$SCRATCH/config/mimeapps.list"
  local type
  for type in text/plain text/x-python text/x-csrc application/json; do
    [ "$(default_for "$type")" = micro.desktop ]
  done
}

@test "a browser that was installed, and not chosen, takes no links" {
  on_kde
  app com.google.Chrome 'text/html;image/png;application/pdf;x-scheme-handler/http;x-scheme-handler/https;' flatpak
  app brave-browser 'text/html;x-scheme-handler/http;x-scheme-handler/https;'
  apps_changed
  [ "$(default_for x-scheme-handler/https)" = firefox.desktop ]
  printf '[Default Applications]\nx-scheme-handler/https=com.google.Chrome.desktop;\n' >"$SCRATCH/config/mimeapps.list"
  [ "$(default_for x-scheme-handler/https)" = com.google.Chrome.desktop ]
  rm "$SCRATCH/share/applications/firefox.desktop" "$SCRATCH/config/mimeapps.list"
  apps_changed
  [ "$(default_for x-scheme-handler/https)" = com.google.Chrome.desktop ]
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
