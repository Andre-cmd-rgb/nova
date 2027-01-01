#!/usr/bin/env bats

# nova-hyprland-x11-scale: the scale X11 apps draw at, told to XWayland as
# XSETTINGS (nova-xsettings.service, xsettingsd) and as Xft.dpi in the X
# resources, and the theme, from GSettings, as XSETTINGS. Hyprland's displays
# are $LIVE; systemctl, xrdb and the service are stubs that log each call,
# xrdb with what it was given.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" LIVE="$SCRATCH/live.json" DISPLAY=:7
  unset GDK_SCALE
  mkdir -p "$SCRATCH/bin"
  stub hyprctl 'cat "$LIVE"'
  # The service is active once it was started.
  stub systemctl '
case $* in
  *is-active*) [[ -e $SCRATCH/active ]] ;;
  *reload-or-restart* | *" restart "*) touch "$SCRATCH/active" ;;
esac'
  stub xrdb 'cat >>"$CALLS"'
  # GSettings as `list-recursively` prints it, from $SCRATCH/<schema>; none
  # when there is no such file. Not logged.
  printf '#!/bin/bash\n[[ $1 == list-recursively ]] && cat "$SCRATCH/$2" 2>/dev/null\nexit 0\n' >"$SCRATCH/bin/gsettings"
  chmod +x "$SCRATCH/bin/gsettings"
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  config=$XDG_RUNTIME_DIR/nova/xsettingsd.conf
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# The displays: name:scale or name:scale:off, as `monitors -j` lists them.
displays() {
  local word name scale off list=()
  for word in "$@"; do
    IFS=: read -r name scale off <<<"$word"
    list+=("$(jq -cn --arg name "$name" --argjson scale "$scale" --argjson off "$([[ $off == off ]] && echo true || echo false)" \
      '{name: $name, scale: $scale, disabled: $off}')")
  done
  local IFS=,
  echo "[${list[*]}]" >"$LIVE"
}

# The scale told: GTK's whole one, and its text's DPI times 1024, as the
# settings xsettingsd was given; and everybody else's DPI, in the resources.
told() { # whole unscaled-dpi dpi
  [ "$(cat "$config")" = "$(printf 'Gdk/WindowScalingFactor %d\nGdk/UnscaledDPI %d' "$1" "$2")" ]
  [ "$(tail -n 1 "$CALLS")" = "$(printf 'Xft.dpi:\t%d' "$3")" ]
}

# No Xft/DPI in the XSETTINGS: Qt would follow it, and draw a window open
# through the change wrong.
@test "the built-in panel's scale: GTK's scale and unscaled text as XSETTINGS, and Xft.dpi merged into the resources" {
  displays eDP-1:2 DP-1:1
  run nova-hyprland-x11-scale
  [ "$status" -eq 0 ]
  told 2 98304 192
  grep -qx 'systemctl --user --no-block reload-or-restart nova-xsettings.service' "$CALLS"
  grep -qx 'xrdb -nocpp -merge' "$CALLS"
}

# At 125% GTK's whole scale is 1: X11 apps, Steam among them, were drawn a
# fifth too small there.
@test "a scale between two whole ones is exact for text and for all but GTK; the largest display's without a panel on" {
  displays eDP-1:1.25 DP-1:2
  nova-hyprland-x11-scale
  told 1 122880 120
  displays eDP-1:1.6
  nova-hyprland-x11-scale
  told 2 78643 154
  displays eDP-1:2:off DP-1:1 HDMI-A-1:1.5
  nova-hyprland-x11-scale
  told 2 73728 144
  displays DP-1:3
  nova-hyprland-x11-scale
  told 3 98304 288
  displays DP-1:0.5
  nova-hyprland-x11-scale
  told 1 98304 96
}

@test "xsettingsd is told only a new scale; the resources are set every time" {
  displays eDP-1:2
  nova-hyprland-x11-scale
  : >"$CALLS"
  nova-hyprland-x11-scale
  fails grep -q reload-or-restart "$CALLS"
  told 2 98304 192
  # A service that stopped is started again, with the same scale.
  rm "$SCRATCH/active"
  nova-hyprland-x11-scale
  grep -q reload-or-restart "$CALLS"
  : >"$CALLS"
  displays eDP-1:1
  nova-hyprland-x11-scale
  grep -q reload-or-restart "$CALLS"
  told 1 98304 96
}

@test "a GDK_SCALE of yours, or no XWayland, leaves X11 apps as they are" {
  displays eDP-1:2
  GDK_SCALE=2 run nova-hyprland-x11-scale
  [ "$status" -eq 0 ]
  unset DISPLAY
  run nova-hyprland-x11-scale
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
  [ ! -e "$config" ]
}

# GSettings as Nova's theme leaves it, a dark one.
theme_settings() {
  cat >"$SCRATCH/org.gnome.desktop.interface" <<'EOF'
org.gnome.desktop.interface color-scheme 'prefer-dark'
org.gnome.desktop.interface cursor-size 24
org.gnome.desktop.interface cursor-theme 'default'
org.gnome.desktop.interface font-antialiasing 'grayscale'
org.gnome.desktop.interface font-hinting 'slight'
org.gnome.desktop.interface font-name 'Adwaita Sans 11'
org.gnome.desktop.interface font-rgba-order 'rgb'
org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
org.gnome.desktop.interface icon-theme 'Adwaita'
org.gnome.desktop.interface text-scaling-factor 1.0
EOF
  cat >"$SCRATCH/org.gnome.desktop.wm.preferences" <<'EOF'
org.gnome.desktop.wm.preferences action-double-click-titlebar 'toggle-maximize'
org.gnome.desktop.wm.preferences button-layout ':'
EOF
}

@test "X11 apps are told the theme with the scale: GTK theme, icons, cursor, font and its drawing, and no title-bar buttons" {
  theme_settings
  displays eDP-1:2
  nova-hyprland-x11-scale
  [ "$(cat "$config")" = 'Gdk/WindowScalingFactor 2
Net/ThemeName "adw-gtk3-dark"
Net/IconThemeName "Adwaita"
Gtk/CursorThemeName "default"
Gtk/CursorThemeSize 24
Gtk/FontName "Adwaita Sans 11"
Gtk/DecorationLayout ":"
Xft/Antialias 1
Xft/RGBA "none"
Xft/Hinting 1
Xft/HintStyle "hintslight"
Gdk/UnscaledDPI 98304' ]
}

@test "a new theme alone is told to xsettingsd; the text size reaches GTK as its DPI" {
  theme_settings
  displays eDP-1:2
  nova-hyprland-x11-scale
  : >"$CALLS"
  sed -i "s/'adw-gtk3-dark'/'adw-gtk3'/; s/text-scaling-factor 1.0/text-scaling-factor 1.25/" "$SCRATCH/org.gnome.desktop.interface"
  nova-hyprland-x11-scale
  grep -q reload-or-restart "$CALLS"
  grep -qx 'Net/ThemeName "adw-gtk3"' "$config"
  grep -qx "Gdk/UnscaledDPI $((96 * 1024 * 5 / 4))" "$config"
}

@test "at 125% GTK's text and pointer are as large as in Wayland apps" {
  theme_settings
  displays eDP-1:1.25
  nova-hyprland-x11-scale
  grep -qx 'Gdk/WindowScalingFactor 1' "$config"
  grep -qx 'Gdk/UnscaledDPI 122880' "$config"
  grep -qx 'Gtk/CursorThemeSize 30' "$config"
}

@test "fonts drawn as GSettings says: subpixel in its order, or without antialiasing or hinting" {
  theme_settings
  sed -i "s/'grayscale'/'rgba'/; s/'rgb'/'bgr'/; s/'slight'/'none'/" "$SCRATCH/org.gnome.desktop.interface"
  displays eDP-1:1
  nova-hyprland-x11-scale
  grep -qx 'Xft/Antialias 1' "$config"
  grep -qx 'Xft/RGBA "bgr"' "$config"
  grep -qx 'Xft/Hinting 0' "$config"
  grep -qx 'Xft/HintStyle "hintnone"' "$config"
}

@test "with a GDK_SCALE of yours, X11 apps are told the theme and nothing of the scale" {
  theme_settings
  displays eDP-1:2
  GDK_SCALE=2 run nova-hyprland-x11-scale
  [ "$status" -eq 0 ]
  grep -qx 'Net/ThemeName "adw-gtk3-dark"' "$config"
  fails grep -q '^Gdk/' "$config"
  fails grep -q -e '^hyprctl' -e '^Xft.dpi' "$CALLS"
  grep -qx 'systemctl --user --no-block reload-or-restart nova-xsettings.service' "$CALLS"
}

@test "Hyprland not answering changes nothing" {
  stub hyprctl 'exit 1'
  run nova-hyprland-x11-scale
  [ "$status" -ne 0 ]
  [ ! -e "$config" ]
  fails grep -q -e '^systemctl' -e '^xrdb' "$CALLS"
}
