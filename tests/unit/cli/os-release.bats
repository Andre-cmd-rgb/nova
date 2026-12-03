#!/usr/bin/env bats

# nova-os-release: Nova's name and version in /etc/os-release, in place of
# systemd's link to Arch's file, which stays as the filesystem package has it;
# and the pacman hooks that run it.

load ../test_helper

setup() {
  setup_scratch
  export PKGVER="$SCRATCH/pkgver" NOVA_OS_RELEASE="$SCRATCH/root/etc/os-release"
  mkdir -p "$SCRATCH/bin" "$SCRATCH/root/etc" "$SCRATCH/root/usr/lib"
  printf '#!/bin/bash\n[[ $* == "-Q nova" && -s $PKGVER ]] && echo "nova $(cat "$PKGVER")"\n' >"$SCRATCH/bin/pacman"
  chmod +x "$SCRATCH/bin/pacman"
  export PATH="$SCRATCH/bin:$PATH"
  # Arch's, as the filesystem package and systemd-tmpfiles lay it out.
  printf 'NAME="Arch Linux"\nPRETTY_NAME="Arch Linux"\nID=arch\nBUILD_ID=rolling\n' >"$SCRATCH/root/usr/lib/os-release"
  ln -s ../usr/lib/os-release "$NOVA_OS_RELEASE"
  arch=$(cat "$SCRATCH/root/usr/lib/os-release")
}

teardown() { teardown_scratch; }

os_release() { "$REPO_ROOT/src/cli/bin/nova-os-release" "$@"; }

# A field as a program reads it: the file is shell-compatible (os-release(5)).
field() { (set +u; . "$NOVA_OS_RELEASE"; eval "printf '%s' \"\$$1\""); }

@test "Nova's own file in place of the link to Arch's, which stays as it was" {
  echo 1.0.0-1 >"$PKGVER"
  run os_release
  [ "$status" -eq 0 ]
  [ -f "$NOVA_OS_RELEASE" ]
  [ ! -L "$NOVA_OS_RELEASE" ]
  [ "$(stat -c %a "$NOVA_OS_RELEASE")" = 644 ]
  [ "$(field NAME)" = Nova ]
  [ "$(field PRETTY_NAME)" = "Nova 1.0.0" ]
  [ "$(field ID)" = nova ]
  [ "$(field ID_LIKE)" = arch ]
  [ "$(field VERSION)" = 1.0.0 ]
  [ "$(field VERSION_ID)" = 1.0.0 ]
  [ "$(field HOME_URL)" = https://andre-cmd-rgb.github.io/nova/ ]
  [ "$(field BUG_REPORT_URL)" = https://github.com/Andre-cmd-rgb/nova/issues ]
  # Nothing of Arch's is left in it, its bug tracker least of all.
  fails grep -qi archlinux "$NOVA_OS_RELEASE"
  [ "$(cat "$SCRATCH/root/usr/lib/os-release")" = "$arch" ]
  # Nothing of the temporary file is left beside it.
  [ "$(ls -A "$SCRATCH/root/etc")" = os-release ]
}

@test "a candidate, and a build between tags, as their releases are named" {
  echo 1.0.0rc.17-1 >"$PKGVER"
  os_release
  [ "$(field PRETTY_NAME)" = "Nova 1.0.0-rc.17" ]
  [ "$(field VERSION_ID)" = 1.0.0-rc.17 ]
  echo 1.0.1rc.2+3.g5f3e2a1-1 >"$PKGVER"
  os_release
  [ "$(field VERSION)" = 1.0.1-rc.2+3.g5f3e2a1 ]
  # VERSION_ID holds lower-case letters, digits, ".", "_" and "-" alone.
  [ "$(field VERSION_ID)" = 1.0.1-rc.2 ]
}

@test "written again only when the version changed" {
  echo 1.0.0rc.17-1 >"$PKGVER"
  os_release
  local before
  before=$(stat -c %i "$NOVA_OS_RELEASE")
  os_release
  [ "$(stat -c %i "$NOVA_OS_RELEASE")" = "$before" ]
  echo 1.0.0-1 >"$PKGVER"
  os_release
  [ "$(stat -c %i "$NOVA_OS_RELEASE")" != "$before" ]
  [ "$(field VERSION)" = 1.0.0 ]
}

@test "without the nova package nothing changes" {
  : >"$PKGVER"
  run os_release
  [ "$status" -eq 1 ]
  [[ $output == *"the nova package is not installed"* ]]
  [ -L "$NOVA_OS_RELEASE" ]
}

@test "--remove puts the link to Arch's back, and leaves a file that is not Nova's" {
  echo 1.0.0-1 >"$PKGVER"
  os_release
  run os_release --remove
  [ "$status" -eq 0 ]
  [ "$(readlink "$NOVA_OS_RELEASE")" = ../usr/lib/os-release ]
  [ "$(field ID)" = arch ]
  # Again, it is a link already: nothing to do.
  run os_release --remove
  [ "$status" -eq 0 ]
  [ "$(readlink "$NOVA_OS_RELEASE")" = ../usr/lib/os-release ]
  rm "$NOVA_OS_RELEASE"
  printf 'NAME="Mine"\nID=mine\n' >"$NOVA_OS_RELEASE"
  os_release --remove
  [ "$(field ID)" = mine ]
  run os_release --other
  [ "$status" -eq 2 ]
}

# A hook as pacman reads it: its triggers and action, "key = value" a line each.
hook() { grep -E '^[A-Za-z]+ = ' "$REPO_ROOT/src/cli/hooks/$1" | paste -sd'|'; }

@test "the hooks: after nova, filesystem or systemd change, and before nova goes" {
  [ "$(hook 50-nova-os-release.hook)" = 'Type = Package|Operation = Install|Operation = Upgrade|Target = nova|Target = filesystem|Target = systemd|Description = Writing Nova'"'"'s name and version into /etc/os-release...|When = PostTransaction|Exec = /usr/lib/nova/bin/nova-os-release' ]
  [ "$(hook 50-nova-os-release-remove.hook)" = 'Type = Package|Operation = Remove|Target = nova|Description = Giving /etc/os-release back to Arch Linux...|When = PreTransaction|Exec = /usr/lib/nova/bin/nova-os-release --remove' ]
  # pacman runs a transaction's hooks in the order of their file names, byte
  # by byte, as install.mk installs them: after systemd's tmpfiles hook, which
  # makes the link this replaces, and before mkinitcpio's, which copies the
  # file into the initramfs.
  local hooks=() name LC_ALL=C
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/installed" install-cli
  mapfile -t hooks < <(cd "$SCRATCH/installed/usr/share/libalpm/hooks" && LC_ALL=C ls -- *os-release*.hook)
  [ "${hooks[*]}" = '50-nova-os-release-remove.hook 50-nova-os-release.hook' ]
  for name in "${hooks[@]}"; do
    [[ $name > 21-systemd-tmpfiles.hook ]]
    [[ $name < 90-mkinitcpio-install.hook ]]
  done
}
