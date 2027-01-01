#!/usr/bin/env bats

# What CachyOS starts in every desktop and Nova does itself
# (data/session/not-in-nova.conf): kept out of Nova's session, as systemd itself
# reads the condition, and out of no other.

load ../test_helper

setup_file() { install_tree "$BATS_FILE_TMPDIR/root"; }

setup() {
  setup_scratch
  for tool in systemd-analyze systemd-escape; do command -v "$tool" >/dev/null || needs "$tool"; done
  units=$BATS_FILE_TMPDIR/root/usr/lib/systemd/user
}

teardown() { teardown_scratch; }

# Whether systemd would start a unit with this drop-in where the session is <desktop>.
starts_in() { # drop-in desktop
  local condition
  condition=$(grep '^Condition' "$1")
  XDG_CURRENT_DESKTOP=$2 systemd-analyze condition "$condition" >/dev/null 2>&1
}

@test "two updaters, two welcomes and two voices for the snapshots are one too many: theirs stay out of Nova alone" {
  local name file
  # An entry in an autostart folder is a unit of this name.
  for name in arch-update-tray cachyos-hello limine-restore-notify limine-snapper-notify; do
    file="$units/app-$(systemd-escape "$name")@autostart.service.d/nova.conf"
    [ -f "$file" ]
    fails starts_in "$file" Nova:Hyprland
    starts_in "$file" KDE
    starts_in "$file" GNOME
    starts_in "$file" Hyprland
  done
  cmp "$file" "$units/arch-update.service.d/nova.conf"
}

@test "the name the session goes by is the one they are kept out of" {
  desktops=$(sed -n 's/^DesktopNames=//p' "$REPO_ROOT/data/session/nova.desktop")
  desktops=${desktops%;}
  grep -qx "ConditionEnvironment=!XDG_CURRENT_DESKTOP=${desktops//;/:}" "$REPO_ROOT/data/session/not-in-nova.conf"
}
