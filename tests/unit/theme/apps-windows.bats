#!/usr/bin/env bats
# Real windows of each toolkit, and real apps, in Nova's look, under a headless
# display: that they take a theme, and the next one while open. Pictures of
# them are in $NOVA_SHOTS/apps, to look at.

load ../test_helper
# shellcheck source=tests/unit/theme/apps-windows/setup.bash
source "$BATS_TEST_DIRNAME/apps-windows/setup.bash"

# The bus is started with the home set, as its services write there.
setup() {
  setup_scratch
  look_home
  settings_profile
}
teardown() { teardown_scratch; }

# How much of a third of a picture is exactly this colour, in hundredths.
share() { # picture third colour
  magick "$1" -crop "640x1200+$((640 * $2))+0" +repage -fill black +opaque "$3" -fill white -opaque "$3" \
    -format '%[fx:int(100*mean)]' info:
}

@test "GTK 4, GTK 3 and Qt windows take a theme, and the next one while open" {
  sudo pacman -Syu --noconfirm --needed python-gobject libadwaita adw-gtk-theme papirus-icon-theme python-pyqt6 plasma-integration breeze foot alacritty kitty ghostty konsole dolphin nautilus >/dev/null 2>&1 # TEMPORARY
  local missing
  missing=$(pacman -T sway grim imagemagick python-gobject libadwaita adw-gtk-theme papirus-icon-theme python-pyqt6 plasma-integration breeze || true)
  # Until CI's container has them all (ci/image/packages).
  [[ -z $missing ]] || skip "needs ${missing//$'\n'/, }"
  local shots=${NOVA_SHOTS:-/tmp/nova-shots}/apps dark='#1a1b26' light='#eff1f5' window
  mkdir -p "$shots"
  timeout 120 dbus-run-session -- "$BATS_TEST_DIRNAME/apps-windows/session" "$shots" tokyo-night catppuccin-latte 2>"$SCRATCH/said" ||
    { cat "$SCRATCH/said"; false; }
  for window in 0 1 2; do
    (($(share "$shots/tokyo-night.png" "$window" "$dark") > 40))
    (($(share "$shots/tokyo-night-to-catppuccin-latte.png" "$window" "$light") > 40))
    (($(share "$shots/catppuccin-latte.png" "$window" "$light") > 40))
  done
  # What is said of a file of Nova's that an app does not understand.
  fails grep -iE 'gtk\.css|gtk-4\.0\.css|theme pars|kdeglobals|index\.theme|deprecated|invalid (section|option|value)|config.*error|hard to read' "$shots/said.txt"
}
