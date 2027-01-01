#!/usr/bin/env bats
# Real windows of each toolkit, and the terminals, in Nova's look, under a
# headless display: that they open without a word of complaint about it, and
# pictures of them to look at (NOVA_SHOTS/apps).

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

@test "GTK 4, GTK 3, Qt and terminal windows take a theme, and the next one while open" {
  # TEMPORARY, to see them before the CI image has them.
  sudo pacman -Syu --noconfirm --needed python-gobject libadwaita adw-gtk-theme papirus-icon-theme python-pyqt6 \
    plasma-integration breeze foot alacritty kitty ghostty konsole dolphin kate nautilus btop >"$SCRATCH/pacman" 2>&1 ||
    { tail -20 "$SCRATCH/pacman"; false; }
  local shots=${NOVA_SHOTS:-/tmp/nova-shots}/apps
  mkdir -p "$shots"
  shellcheck -x "$REPO_ROOT"/theme/apps/desktop/{look.bash,gtk,qt,terminals,btop,btop.sh} "$BATS_TEST_DIRNAME"/apps-windows/{session,setup.bash} >"$shots/shellcheck.txt" || true
  timeout 300 dbus-run-session -- "$BATS_TEST_DIRNAME/apps-windows/session" "$shots" tokyo-night catppuccin-latte 2>&1 | tee "$shots/session.txt" >&2
  cp "$SCRATCH/sway.log" "$shots/sway.txt"
  cat "$shots/times.txt"
}
