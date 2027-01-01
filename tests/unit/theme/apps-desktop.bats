#!/usr/bin/env bats
# Nova's look in other people's apps (theme/apps/desktop), with stand-ins for
# the apps: what each script writes, and that nothing but Nova's session sees it.

load ../test_helper
# shellcheck source=tests/unit/theme/apps-windows/setup.bash
source "$BATS_TEST_DIRNAME/apps-windows/setup.bash"

setup() {
  setup_scratch
  look_home
  export NOVA_ICONS=$SCRATCH/none NOVA_GTK_THEMES=$SCRATCH/none
  for app in foot alacritty kitty ghostty konsole btop busctl; do stub "$app"; done
  stub dconf 'case $1 in
    load) cat >>"$SCRATCH/dconf" ;;
    read) sed -n "s/^${2##*/}=//p" "$SCRATCH/dconf" 2>/dev/null | tail -n 1 ;;
  esac'
  stub nova-session-pgrep 'exit 1'
}
teardown() { teardown_scratch; }

stub() { printf '#!/bin/sh\n%s\n' "${2:-}" >"$SCRATCH/bin/$1" && chmod +x "$SCRATCH/bin/$1"; } # name [what it does]
# Everything in the home but Nova's own state.
in_home() { find "$HOME" -type f ! -path "$state/*" -printf '%P\n' | sort; }
theme_set() { sed -n "s/^gtk-theme='\(.*\)'/\1/p" "$SCRATCH/dconf" | tail -n 1; } # GTK's
key() { sed -n "s/^$1 = \"\(.*\)\"/\1/p" "$theme/colors.toml"; }

fake_icons() {
  export NOVA_ICONS=$SCRATCH/icons
  local size
  for size in 22x22 24x24 32x32 48x48 64x64; do
    mkdir -p "$NOVA_ICONS/Papirus/$size/places"
    echo '<path fill="#5294e2"/><path fill="#4877b1"/><path fill="#1d344f"/><path fill="#e4e4e4"/>' >"$NOVA_ICONS/Papirus/$size/places/folder-blue.svg"
    echo '<path fill="#607d8b"/>' >"$NOVA_ICONS/Papirus/$size/places/folder-bluegrey.svg"
    ln -s folder-blue.svg "$NOVA_ICONS/Papirus/$size/places/folder.svg"
    ln -s folder.svg "$NOVA_ICONS/Papirus/$size/places/inode-directory.svg"
    ln -s folder.svg "$NOVA_ICONS/Papirus/$size/places/network.svg"
  done
  mkdir -p "$NOVA_ICONS"/Papirus-{Dark,Light}/16x16/places
  touch "$NOVA_ICONS"/Papirus-{Dark,Light}/16x16/places/{folder,network}.svg
}

# A script by an app's name would find itself when it looks for the app's
# windows, and get the signal meant for them.
@test "no script has an app's name" {
  local script
  for script in "$desktop"/*; do
    fails grep -qE "nova-session-pgrep.* -x ${script##*/}( |\$)|paint ${script##*/}\$" "$desktop"/*
  done
}

@test "every theme's files are whole, and in its own colours" {
  local palette file
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    render "$(basename "$palette")"
    DCONF_PROFILE=/nova/ apply
    while read -r file; do
      fails grep -HnE '\{\{|\}\}|@[a-z]+@' "$file"
    done < <(find "$look" -type f)
    grep -qF "background=$(key background | tr -d '#')" "$look/etc/foot/foot.ini"
    grep -qF "background = \"$(key background)\"" "$look/etc/alacritty/alacritty.toml"
    grep -qF "prefers-color-scheme: $(key mode)" "$look/gtk-4.0.css"
    python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$look/etc/alacritty/alacritty.toml"
    python3 -c 'import sys, xml.dom.minidom as xml; xml.parse(sys.argv[1])' "$look"/share/gtksourceview-5/styles/nova-"$(key mode)".xml
  done
}

@test "a second run writes nothing" {
  render tokyo-night
  DCONF_PROFILE=/nova/ apply
  find "$HOME" -type f -printf '%i %P\n' | sort >"$SCRATCH/before"
  DCONF_PROFILE=/nova/ apply
  find "$HOME" -type f -printf '%i %P\n' | sort | diff "$SCRATCH/before" -
}

@test "a home gets GTK 4's file, Ghostty's and the settings database, each through nova-home" {
  render tokyo-night
  DCONF_PROFILE=/nova/ apply
  [ "$(in_home)" = $'.config/ghostty/config\n.config/gtk-4.0/gtk.css' ]
  [ "$(nova-home list | sort)" = "$(printf 'added %s\n' "$HOME/.config/dconf/nova" "$HOME/.config/ghostty/config" "$HOME/.config/gtk-4.0/gtk.css")" ]
}

@test "with Nova gone, the home is as it was to the last file" {
  export NOVA_GTK_THEMES=$SCRATCH/themes DCONF_PROFILE=/nova/
  mkdir -p "$NOVA_GTK_THEMES"/adw-gtk3{,-dark}/gtk-{3,4}.0
  touch "$NOVA_GTK_THEMES"/adw-gtk3{,-dark}/gtk-{3,4}.0/gtk.css
  write_file "$HOME/.config/gtk-4.0/gtk.css" 'window { color: red; }' # with no line's end
  write_file "$HOME/.config/gtk-3.0/settings.ini" $'[Settings]\ngtk-theme-name=Breeze\n'
  write_file "$HOME/.config/kdeglobals" $'[General]\nColorScheme=BreezeLight\n'
  write_file "$HOME/.config/konsolerc" $'[Desktop Entry]\nDefaultProfile=Mine.profile\n'
  write_file "$HOME/.config/foot/foot.ini" $'[main]\nfont=Hack:size=12\n'
  write_file "$HOME/.config/ghostty/config" ''
  # A dotfile manager's link, one to nothing, and a file nobody is to write.
  write_file "$HOME/dotfiles/kitty.conf" $'font_size 14\n'
  mkdir -p "$HOME/.config/kitty" "$HOME/.local/share/flatpak/repo"
  ln -s ../../dotfiles/kitty.conf "$HOME/.config/kitty/kitty.conf"
  ln -s ../gone "$HOME/.config/alacritty"
  write_file "$HOME/.alacritty.toml" $'[window]\nopacity = 1\n'
  chmod 444 "$HOME/.alacritty.toml"
  everything() { find "$HOME" -mindepth 1 -path "$state" -prune -o -printf '%P %y %m %l\n' -type f -exec cksum {} +; }
  everything | sort >"$SCRATCH/before"
  local palette
  for palette in tokyo-night catppuccin-latte; do
    render "$palette"
    apply
  done
  grep -qF "$live" "$HOME/.config/kitty/kitty.conf"
  grep -qF "$live" "$HOME/.alacritty.toml"
  fails grep -qF "$live" "$HOME/dotfiles/kitty.conf"
  nova-home restore
  everything | sort | diff "$SCRATCH/before" -
}

@test "GTK's settings are left alone outside Nova's own database" {
  render tokyo-night
  env -u DCONF_PROFILE "$desktop/gtk" "$theme"
  [ ! -e "$SCRATCH/dconf" ]
  DCONF_PROFILE=/nova/ "$desktop/gtk" "$theme"
  grep -q "color-scheme='prefer-dark'" "$SCRATCH/dconf"
}

@test "the look of GTK's settings is Nova's here and the other desktops' there" {
  ln -sf /usr/bin/dconf "$SCRATCH/bin/dconf"
  stub nova-theme-apply
  settings_profile
  # A hook of pacman's makes them on a computer.
  glib-compile-schemas --targetdir="$SCRATCH" /usr/share/glib-2.0/schemas 2>/dev/null
  export GSETTINGS_SCHEMA_DIR=$SCRATCH
  render tokyo-night
  dbus-run-session -- bash -euc '
    at=/org/gnome/desktop/interface
    there() { env -u DCONF_PROFILE dconf "$@"; }
    there write $at/color-scheme "'\''prefer-light'\''"
    there write $at/font-name "'\''Noto Sans 11'\''"
    there write $at/text-scaling-factor 2.0
    "$1/gtk" "$2"
    [ "$(dconf read $at/color-scheme)" = "'\''prefer-dark'\''" ]
    [ "$(dconf read $at/font-name)" = "'\''Inter 10'\''" ]
    nova-display-text-size 18
    [ "$(dconf read $at/text-scaling-factor)" = 1.5 ]
    nova-display-text-size reset
    [ "$(dconf read $at/text-scaling-factor)" = 1.0 ]
    nova-display-text-size 15
    [ "$(dconf read $at/text-scaling-factor)" = 1.3 ]
    [ "$(there read $at/color-scheme)$(there read $at/text-scaling-factor)" = "'\''prefer-light'\''2.0" ]
    # Nobody sets here what would be seen there and not here.
    ! dconf write $at/color-scheme "'\''prefer-light'\''" 2>/dev/null
  ' sh "$desktop" "$theme"
}

# GNOME's has a setting for it. KDE's take the theme whose background and
# selection are the window's.
@test "a text editor's page has the theme's colours, and GNOME's another once somebody picks it" {
  ln -sf /usr/bin/dconf "$SCRATCH/bin/dconf"
  settings_profile
  render catppuccin-latte
  dbus-run-session -- bash -euc '
    at=/org/gnome/TextEditor/style-scheme
    "$1/gtk" "$2"
    [ "$(dconf read $at)" = "'\''nova-light'\''" ]
    [ -z "$(env -u DCONF_PROFILE dconf read $at)" ]
    dconf write $at "'\''classic'\''"
    "$1/gtk" "$2"
    [ "$(dconf read $at)" = "'\''classic'\''" ]
  ' sh "$desktop" "$theme"
  local page=$look/share/gtksourceview-5/styles/nova-light.xml
  grep -qF '<style-scheme id="nova-light"' "$page"
  grep -qE "<style name=\"text\" .*background=\"$(key background)\"" "$page"
  "$desktop/qt" "$theme"
  of_window() { sed -n "/^\[Colors:$1\]/,/^\$/s/^BackgroundNormal=//p" "$look/etc/kdeglobals"; }
  [ "$(jq -r '.metadata.name, .["editor-colors"].BackgroundColor, .["editor-colors"].TextSelection' "$look/share/org.kde.syntax-highlighting/themes/nova.theme")" = \
    $'Nova\n'"$(of_window View)"$'\n'"$(of_window Selection)" ]
}

# Files' sort order, a recent file, an account: it would be gone in KDE, and
# after `nova remove`.
@test "what somebody sets in an app is the same in every desktop" {
  ln -sf /usr/bin/dconf "$SCRATCH/bin/dconf"
  settings_profile
  dbus-run-session -- bash -euc '
    at=/org/gnome/nautilus/preferences/default-folder-viewer
    dconf write $at "'\''list-view'\''"
    [ "$(env -u DCONF_PROFILE dconf read $at)" = "'\''list-view'\''" ]
    env -u DCONF_PROFILE dconf write $at "'\''icon-view'\''"
    [ "$(dconf read $at)" = "'\''icon-view'\''" ]
  '
  [ ! -e "$HOME/.config/dconf/nova" ]
}

@test "what makes the look is all locked, and each has a value of Nova's" {
  render tokyo-night
  XCURSOR_THEME=Nova XCURSOR_SIZE=24 DCONF_PROFILE=/nova/ "$desktop/gtk" "$theme"
  {
    sed 's|^\[/\]|[org/gnome/desktop/interface]|' "$SCRATCH/dconf"
    cat "$desktop/dconf.d/defaults.ini"
  } | sed -nE 's/^\[(.*)\]$/@\1/p; s/^([a-z-]+)=.*/\1/p' |
    awk '/^@/ { at = "/" substr($0, 2); next } { print at "/" $0 }' | sort -u |
    diff - <(grep '^/' "$desktop/dconf-locks.d/locks/look" | sort)
}

@test "GTK 3 apps draw the cursor somebody chose, in its size" {
  export DCONF_PROFILE=/nova/
  render tokyo-night
  XCURSOR_THEME="Bibata Modern-Ice" XCURSOR_SIZE=32 "$desktop/gtk" "$theme"
  grep -qxF "cursor-theme='Bibata Modern-Ice'" "$SCRATCH/dconf"
  grep -qxF cursor-size=32 "$SCRATCH/dconf"
  # A name no theme has would leave everything unset, and no name leaves it as it is.
  : >"$SCRATCH/dconf"
  XCURSOR_THEME="it's" XCURSOR_SIZE=big "$desktop/gtk" "$theme"
  env -u XCURSOR_THEME -u XCURSOR_SIZE "$desktop/gtk" "$theme"
  fails grep -q cursor "$SCRATCH/dconf"
}

@test "apps in a sandbox get the nearest of GNOME's accents" {
  export DCONF_PROFILE=/nova/
  render tokyo-night
  local pair
  for pair in '#7aa2f7 blue' '#8839ef purple' '#d7827e red' '#a7c080 green' '#e78a4e orange' '#e3a133 yellow' '#333333 slate' '#000000 slate' '#ff00aa pink' '#ff0011 red'; do
    sed -i "s/^accent = .*/accent = \"${pair% *}\"/" "$theme/colors.toml"
    : >"$SCRATCH/dconf"
    "$desktop/gtk" "$theme"
    grep -qxF "accent-color='${pair#* }'" "$SCRATCH/dconf"
  done
}

@test "GTK 3's theme is adw-gtk3 with the palette, by a name that changes with it" {
  export NOVA_GTK_THEMES=$SCRATCH/themes DCONF_PROFILE=/nova/
  local name first second
  for name in adw-gtk3 adw-gtk3-dark; do
    mkdir -p "$NOVA_GTK_THEMES/$name"/gtk-{3,4}.0
    echo "/* $name */" | tee "$NOVA_GTK_THEMES/$name"/gtk-{3,4}.0/gtk{,-dark}.css >/dev/null
  done
  render tokyo-night
  "$desktop/gtk" "$theme"
  first=$(ls "$look/share/themes")
  [[ $first == Nova-*-dark ]]
  grep -qF "gtk-theme='$first'" "$SCRATCH/dconf"
  grep -qF '/* adw-gtk3-dark */' "$look/share/themes/$first/gtk-3.0/gtk.css"
  grep -qF "@define-color window_bg_color $(key background);" "$look/share/themes/$first/gtk-3.0/gtk.css"
  # GTK 4 reads this one in a dark theme, and GTK 3 where KDE asks for it.
  for name in gtk-3.0 gtk-4.0; do cmp "$look/share/themes/$first/$name"/gtk{,-dark}.css; done
  render catppuccin-latte
  "$desktop/gtk" "$theme"
  # Open apps may still be reading the one before, and that alone stays.
  second=$(theme_set)
  [[ $second == Nova-* && $second != *-dark ]]
  [ "$(ls "$look/share/themes")" = "$(printf '%s\n' "$first" "$second" | sort)" ]
  render gruvbox
  "$desktop/gtk" "$theme"
  [ "$(ls "$look/share/themes")" = "$(printf '%s\n' "$second" "$(theme_set)" | sort)" ]
}

@test "GTK 3 apps in a sandbox find the theme as an extension of Flatpak's" {
  export NOVA_GTK_THEMES=$SCRATCH/themes DCONF_PROFILE=/nova/
  local name flatpak=$HOME/.local/share/flatpak palette
  for name in adw-gtk3 adw-gtk3-dark; do
    mkdir -p "$NOVA_GTK_THEMES/$name"/gtk-{3,4}.0
    echo "/* $name */" >"$NOVA_GTK_THEMES/$name/gtk-3.0/gtk.css"
  done
  # Before any app of Flatpak's is there: a link opens one light, or dark, as
  # soon as it is installed.
  stub flatpak
  for palette in tokyo-night catppuccin-latte; do
    render "$palette"
    "$desktop/gtk" "$theme"
    name=$(theme_set)
    # Flatpak's <extension>/<arch>/<branch>, and no other theme's. Its runtimes
    # have "subdirectory-suffix=gtk-3.0": what is in there is that folder.
    [ "$(ls "$flatpak/extension")" = "org.gtk.Gtk3theme.$name" ]
    diff -r "$flatpak/extension/org.gtk.Gtk3theme.$name/$(uname -m)/3.22" "$look/share/themes/$name/gtk-3.0"
    [ "$(nova-home list | grep -c Gtk3theme)" = 1 ]
  done
  nova-home restore
  [ ! -e "$flatpak" ]
}

@test "folders take the accent, and the last theme's stay for open apps" {
  fake_icons
  export DCONF_PROFILE=/nova/
  render tokyo-night
  # Both use them, and run side by side.
  "$desktop/qt" "$theme" &
  "$desktop/gtk" "$theme"
  wait $!
  local accent first part
  accent=$(key accent)
  first=Nova-${accent#\#}-dark
  [ "$(ls "$look/share/icons")" = "$first" ]
  grep -qxF "Theme[\$i]=$first" "$look/etc/kdeglobals"
  grep -qxF "icon-theme='$first'" "$SCRATCH/dconf"
  cd "$look/share/icons/$first"
  # Each folder the index names is there, and has its part.
  for part in $(sed -nE 's/^(Scaled)?Directories=//p' index.theme | tr , ' '); do
    [ -d "$part" ]
    grep -qxF "[$part]" index.theme
  done
  grep -q "$accent.*#e4e4e4" 48x48/places/inode-directory.svg
  fails grep -rqiE '5294e2|4877b1|1d344f' 48x48
  [ "$(ls 48x48/places)" = $'folder-blue.svg\nfolder.svg\ninode-directory.svg' ]
  [ "$(ls 16x16/places)" = folder.svg ]
  # GTK would take a thin icon here over Papirus's full one of the same name.
  fails grep -q symbolic index.theme
  render catppuccin-latte
  apply gtk qt
  [ -d "$look/share/icons/$first" ]
  render gruvbox
  apply gtk qt
  [ ! -e "$look/share/icons/$first" ]
  [ "$(find "$look/share/icons" -mindepth 1 -maxdepth 1 -name 'Nova-*' | wc -l)" = 2 ]
}

# The folders of a theme are made once, by its accent's name, and then kept.
@test "a theme set while the one before is on its way mixes the two nowhere" {
  fake_icons
  local first second at=$theme accent
  render gruvbox
  second=$SCRATCH/second
  mv "$theme" "$second"
  render tokyo-night
  accent=$(key accent)
  first=$SCRATCH/first
  mv "$theme" "$first"
  ln -s "$first" "$at"
  # As soon as the script has read the colours.
  stub flock "ln -sfn '$second' '$at'"
  "$desktop/qt" "$at"
  grep -qF "$accent" "$look/share/icons/Nova-${accent#\#}-dark/48x48/places/folder.svg"
  grep -qxF "Theme[\$i]=Nova-${accent#\#}-dark" "$look/etc/kdeglobals"
  diff <(sed -n 's/\[\$i\]//; /^BackgroundNormal=/p' "$first/kdeglobals") <(sed -n 's/\[\$i\]//; /^BackgroundNormal=/p' "$look/etc/kdeglobals")
}

@test "KDE's keys are locked, and the scheme beside them is a plain one" {
  render tokyo-night
  "$desktop/qt" "$theme"
  # A group or each key of it: an unlocked one would lose to ~/.config/kdeglobals.
  awk '/^\[/ { locked = /\[\$i\]$/; next } /^[^#]/ && !locked && !/\[\$i\]=/ && !/^Name=/ { print; bad = 1 } END { exit bad }' "$look/etc/kdeglobals"
  grep -qxF 'widgetStyle[$i]=Breeze' "$look/etc/kdeglobals"
  # Dolphin takes the service before the command, and Plasma may have named one.
  grep -qxF 'TerminalApplication[$i]=xdg-terminal-exec' "$look/etc/kdeglobals"
  grep -qxF 'TerminalService[$i]=' "$look/etc/kdeglobals"
  fails grep -qF -e '[$i]' -e widgetStyle "$look/share/color-schemes/Nova.colors"
  grep -qxF 'ColorScheme=Nova' "$look/share/color-schemes/Nova.colors"
  # What KDE's apps take where its own theme is not installed.
  grep -qxF 'Name=Breeze Dark' "$look/share/color-schemes/BreezeDark.colors"
  diff <(grep -v ^Name= "$look/share/color-schemes/Nova.colors") <(grep -v ^Name= "$look/share/color-schemes/BreezeLight.colors")
  [ ! -e "$HOME/.config/kdeglobals" ]
}

# `nova theme set` works there too, and its terminals and apps are open.
@test "a theme set in another desktop changes no app there" {
  write_file "$HOME/.config/kitty/kitty.conf" $'font_size 14\n'
  render tokyo-night
  stub busctl 'touch "$SCRATCH/told"'
  stub nova-session-pgrep 'touch "$SCRATCH/told"; exit 1'
  XDG_CURRENT_DESKTOP=KDE DCONF_PROFILE=/nova/ apply
  [ ! -e "$SCRATCH/told" ]
  [ ! -e "$SCRATCH/dconf" ]
  [ "$(in_home)" = .config/kitty/kitty.conf ]
  [ "$(cat "$HOME/.config/kitty/kitty.conf")" = 'font_size 14' ]
}

# The other way round, an open app is drawn again with the folders of before.
@test "an open KDE app hears of the icons first, and of the colours last" {
  render tokyo-night
  stub busctl 'echo "$*" >>"$SCRATCH/told"'
  "$desktop/qt" "$theme"
  [ "$(sed -n 1p "$SCRATCH/told")" = '--user emit /KGlobalSettings org.kde.KGlobalSettings notifyChange ii 4 0' ]
  [ "$(grep -c iconChanged "$SCRATCH/told")" = 6 ]
  # Plasma 6's word for the fonts; notifyChange's own for them is gone.
  grep -qxF -- '--user emit /KDEPlatformTheme org.kde.KDEPlatformTheme refreshFonts' "$SCRATCH/told"
  [ "$(grep -c 'notifyChange ii 1 ' "$SCRATCH/told")" = 0 ]
  [ "$(tail -n 1 "$SCRATCH/told")" = '--user emit /KGlobalSettings org.kde.KGlobalSettings notifyChange ii 0 0' ]
}

@test "text in a larger size is larger in Qt's apps and the terminals" {
  render tokyo-night
  stub dconf 'echo 1.25'
  apply qt terminals
  grep -qxF 'font[$i]=Inter,12.5' "$look/etc/kdeglobals"
  grep -qxF 'font=monospace:size=11.5' "$look/etc/foot/foot.ini"
  grep -qxF 'font_size 11.5' "$look/etc/kitty/kitty.conf"
}

@test "somebody's own terminal settings get one line, first, and keep the rest" {
  write_file "$HOME/.config/kitty/kitty.conf" $'font_size 14\n'
  write_file "$HOME/.config/alacritty/alacritty.toml" $'[window]\nopacity = 1\n'
  write_file "$HOME/.config/ghostty/config" $'font-size = 14\n'
  write_file "$HOME/.config/konsolerc" $'[Desktop Entry]\nDefaultProfile=Mine.profile\n'
  render tokyo-night
  apply terminals
  [ "$(cat "$HOME/.config/kitty/kitty.conf")" = "globinclude $live/etc/kitty/kitty.conf"$'\nfont_size 14' ]
  [ "$(sed 1d "$HOME/.config/alacritty/alacritty.toml")" = $'[window]\nopacity = 1' ]
  python3 -c 'import sys, tomllib; assert tomllib.load(open(sys.argv[1], "rb"))["general"]["import"] == [sys.argv[2]]' \
    "$HOME/.config/alacritty/alacritty.toml" "$live/etc/alacritty/nova.toml"
  # What an include says wins in Ghostty: the colours, and nothing else.
  [ "$(cat "$HOME/.config/ghostty/config")" = "config-file = ?$live/etc/ghostty/config"$'\nfont-size = 14' ]
  fails grep -q '^font' "$look/etc/ghostty/config"
  [ "$(grep -c '^palette' "$look/etc/ghostty/config")" = 16 ]
  grep -qxF 'Parent=Mine' "$look/share/konsole/Nova.profile"
  fails grep -q '^Font' "$look/share/konsole/Nova.profile"
  # Taken out again, it stays out.
  write_file "$HOME/.config/kitty/kitty.conf" $'font_size 14\n'
  render catppuccin-latte
  apply terminals
  [ "$(cat "$HOME/.config/kitty/kitty.conf")" = 'font_size 14' ]
}

@test "Alacritty's own [general] table and its own imports are respected" {
  local file=$HOME/.config/alacritty/alacritty.toml
  write_file "$file" $'[general]\nlive_config_reload = true\n'
  render tokyo-night
  apply terminals
  python3 -c 'import sys, tomllib; general = tomllib.load(open(sys.argv[1], "rb"))["general"]; assert len(general["import"]) == 1 and general["live_config_reload"]' "$file"
  nova-home restore "$file"
  write_file "$file" $'[general]\nimport = ["mine.toml"]\n'
  apply terminals
  [ "$(cat "$file")" = $'[general]\nimport = ["mine.toml"]' ]
}

@test "Alacritty's settings stay whole however [general] is written" {
  local file=$HOME/.config/alacritty/alacritty.toml own
  render tokyo-night
  for own in $'[ general ]\nlive_config_reload = true' $'[window]\nopacity = 1\n  [general] # mine\n  live_config_reload = true' \
    'general = { live_config_reload = true }' 'general.live_config_reload = true'; do
    write_file "$file" "$own"
    apply terminals
    python3 -c 'import sys, tomllib; assert tomllib.load(open(sys.argv[1], "rb"))["general"]["live_config_reload"]' "$file"
    nova-home restore "$file"
    [ "$(cat "$file")" = "$own" ]
  done
}

# Alacritty looks in the session's folders before the last two places.
@test "Alacritty's settings are found wherever somebody has them" {
  local file
  render tokyo-night
  apply terminals
  [ -f "$look/etc/alacritty/alacritty.toml" ]
  for file in "$HOME/.alacritty.toml" "$HOME/.config/alacritty.toml"; do
    write_file "$file" $'[window]\nopacity = 1'
    apply terminals
    [ ! -e "$look/etc/alacritty/alacritty.toml" ]
    grep -qF "$live/etc/alacritty/nova.toml" "$file"
    rm "$file"
  done
}

@test "a long file of somebody's own stops nothing, its line taken out again" {
  local file=$HOME/.config/alacritty/alacritty.toml
  write_file "$file" "[general]"$'\n'"$(yes '# a long line of somebody'"'"'s own notes' | head -n 9000)"
  cp "$file" "$SCRATCH/own"
  render tokyo-night
  apply terminals
  cp "$SCRATCH/own" "$file"
  apply terminals
  cmp "$SCRATCH/own" "$file"
}

@test "colours picked in Ghostty stay" {
  write_file "$HOME/.config/ghostty/config" $'theme = Dracula\n'
  render tokyo-night
  apply terminals
  [ "$(cat "$HOME/.config/ghostty/config")" = 'theme = Dracula' ]
}

@test "Ghostty has all of Nova's look until somebody sets something, which then counts" {
  # What Ghostty writes at its first start has nothing but remarks.
  write_file "$HOME/.config/ghostty/config" $'# This is the configuration file for Ghostty.\n\n# font-size = 13\n'
  render tokyo-night
  apply terminals
  grep -qF "config-file = ?$live/etc/ghostty/config" "$HOME/.config/ghostty/config"
  grep -qxF 'font-size = 9' "$look/etc/ghostty/config"
  # An include wins over the file it is in.
  echo 'font-size = 14' >>"$HOME/.config/ghostty/config"
  apply terminals
  fails grep -q '^font' "$look/etc/ghostty/config"
  grep -q '^background' "$look/etc/ghostty/config"
  echo 'theme = Dracula' >>"$HOME/.config/ghostty/config"
  apply terminals
  [ ! -s "$look/etc/ghostty/config" ]
}

@test "an open terminal is painted in the new colours" {
  render tokyo-night
  # A shell in a terminal of its own, the child of a stand-in for foot.
  cat >"$SCRATCH/terminal.py" <<'PY'
import os, pty, sys, time
child, terminal = pty.fork()
if child == 0:
    os.execvp("sleep", ["sleep", "30"])
print(os.getpid(), flush=True)
said = b""
while b"]4;15;" not in said:
    said += os.read(terminal, 4096)
open(sys.argv[1], "wb").write(said)
PY
  python3 "$SCRATCH/terminal.py" "$SCRATCH/said" >"$SCRATCH/pid" 3>&- &
  local terminal=$! i
  for i in {1..100}; do [[ ! -s $SCRATCH/pid ]] || break; sleep 0.05; done
  stub nova-session-pgrep "[ \"\$2\" = foot ] && cat $SCRATCH/pid"
  apply terminals
  timeout 10 tail --pid="$terminal" -f /dev/null
  grep -qF "]11;$(key background)" "$SCRATCH/said"
  grep -qF "]4;1;$(key color1)" "$SCRATCH/said"
}

# It reads a scheme again only once no tab wears it.
@test "every tab of an open Konsole takes the new scheme, but for one in another profile" {
  render tokyo-night
  printf 'Nova\n' | tee "$SCRATCH/tab1" >"$SCRATCH/tab2"
  echo Mine >"$SCRATCH/tab3"
  stub busctl 'for last; do :; done
    case "$*" in
      *" list "*) printf "%s 7 konsole\n" org.kde.konsole-7 org.kde.konsole.other :1.7 ;;
      *" introspect org.kde.konsole-7 /Sessions") printf "  <node name=\"%s\"/>\n" 1 2 3 ;;
      *" call org.kde.konsole-7 /Sessions/"*" profile") echo "s \"$(cat "$SCRATCH/tab${5#/Sessions/}")\"" ;;
      *" call org.kde.konsole-7 /Sessions/"*" setProfile s "*)
        grep -qxF "Name=$last" "$SCRATCH"/home/.local/state/nova/look/share/konsole/*.profile || exit 1
        echo "$last" >"$SCRATCH/tab${5#/Sessions/}"
        cat "$SCRATCH"/tab? | tr "\n" , >>"$SCRATCH/told"
        echo >>"$SCRATCH/told" ;;
    esac'
  apply terminals
  [ "$(cat "$SCRATCH/told")" = "$(printf '%s,Mine,\n' 'Nova (between two themes),Nova' \
    'Nova (between two themes),Nova (between two themes)' 'Nova,Nova (between two themes)' Nova,Nova)" ]
  cmp "$look/share/konsole/"{Nova-between,Nova}.colorscheme
  grep -qxF ColorScheme=Nova-between "$look/share/konsole/Nova-between.profile"
  grep -qxF ColorScheme=Nova "$look/share/konsole/Nova.profile"
  grep -qxF 'SyncProfileWithSystemTheme[$i]=false' "$look/etc/konsolerc"
}

@test "a foot.ini of somebody's own keeps its colours in open windows too" {
  render tokyo-night
  stub nova-session-pgrep '[ "$2" != foot ] || touch "$SCRATCH/looked"; exit 1'
  write_file "$HOME/.config/foot/foot.ini" $'[colors]\nbackground=002b36\n'
  apply terminals
  [ ! -e "$SCRATCH/looked" ]
  write_file "$HOME/.config/foot/foot.ini" $'include=~/.local/state/nova/look/etc/foot/foot.ini\n'
  apply terminals
  [ -e "$SCRATCH/looked" ]
}

@test "btop has its own settings in Nova, made from somebody's own" {
  write_file "$HOME/.config/btop/btop.conf" $'vim_keys = false\ncolor_theme = "dracula"\n'
  render tokyo-night
  apply terminals
  [ "$(cat "$look/btop/btop.conf")" = $'vim_keys = false\ncolor_theme = "nova"' ]
  grep -q 'dracula' "$HOME/.config/btop/btop.conf"
  # What btop writes there itself is kept.
  echo 'update_ms = 500' >>"$look/btop/btop.conf"
  apply terminals
  grep -q 'update_ms = 500' "$look/btop/btop.conf"
}

@test "the session's environment puts Nova's folders first and keeps the system's" {
  # As /usr/share/uwsm/env-nova is read: by sh, with IFS=':'.
  run env -i HOME="$HOME" PATH="$PATH" XDG_DATA_DIRS=/a:/b FZF_DEFAULT_OPTS=--reverse sh -euc 'IFS=:
    . "$1"
    printf "%s\n" "$XDG_CONFIG_DIRS" "$XDG_DATA_DIRS" "$DCONF_PROFILE" "$FZF_DEFAULT_OPTS" "$BAT_THEME" "${nova_look-gone}"' sh "$desktop/apps.env"
  [ "$status" -eq 0 ]
  [ "$output" = "$look/etc:/etc/xdg
$look/share:/a:/b
/usr/share/nova/dconf/profile
--color=16 --reverse
ansi
gone" ]
  write_file "$HOME/.config/bat/config" '--theme=Nord'
  run env -i HOME="$HOME" PATH="$PATH" sh -euc '. "$1"; echo "${BAT_THEME-none}"' sh "$desktop/apps.env"
  [ "$output" = none ]
}

@test "the lines in somebody's own files count only while Nova's session runs" {
  render tokyo-night
  DCONF_PROFILE=/nova/ apply
  grep -qF "file://$live/gtk-4.0.css" "$HOME/.config/gtk-4.0/gtk.css"
  [[ -e $live/gtk-4.0.css ]]
  # The unit makes the link and takes it away, and ends with the session.
  local unit=$desktop/nova-look.service
  grep -qxF PartOf=nova-session.target "$unit"
  rm "$live"
  bash -euc "$(sed -nE "s|%t|$XDG_RUNTIME_DIR|g; s|%S|$XDG_STATE_HOME|g; s/^ExecStart=//p" "$unit")"
  [[ -e $live/gtk-4.0.css ]]
  bash -euc "$(sed -nE "s|%t|$XDG_RUNTIME_DIR|g; s/^ExecStop=//p" "$unit")"
  [[ ! -L $live ]]
}

@test "it installs where the session looks" {
  local root=$SCRATCH/root
  ln -sf /usr/bin/dconf "$SCRATCH/bin/dconf"
  make -s -C "$REPO_ROOT" -f Makefile -f theme/apps/desktop/install.mk DESTDIR="$root" install-desktop-apps
  [[ -x $root/usr/lib/nova/bin/btop && -f $root/usr/lib/nova/theme.d/look.bash ]]
  [[ -f $root/usr/share/nova/apps.env ]]
  # The names in the unit, the environment and the profile are where it put them.
  [[ -e $root/usr/lib/systemd/user/nova-session.target.wants/nova-look.service ]]
  [[ -f $root$(sed -n 's/^export DCONF_PROFILE=//p' "$desktop/apps.env") ]]
  local file files
  files=$(sed -n 's/^file-db://p' "$root/usr/share/nova/dconf/profile")
  for file in $files /usr/share/nova/dconf/look; do [[ -s $root$file ]]; done
}
