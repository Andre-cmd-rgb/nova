#!/usr/bin/env bats

# nova-update-apply, the root half of nova update, under a scratch root
# (NOVA_ROOT): the boot entries it checks after an update, and what a failed
# pacman leaves behind.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root
  # Where a package waits: root's folder for this account (BUILT_ROOT), a
  # folder for each app in it, where nova-apps-build moves what its build
  # user made, as nova update and the App Center hand it through pkexec
  # (built_package); Chrome's is BUILT. And the folder of the account's own
  # in /tmp that nova apps install builds in, in a terminal, and hands
  # through sudo (private_tmp).
  BUILT_ROOT=$NOVA_ROOT/var/cache/nova-apps-built/$(id -u)
  BUILT=$BUILT_ROOT/google-chrome
  ACCOUNT_BUILT=$NOVA_ROOT/tmp/nova-apps-out.Test01
  kver=7.2.11-arch-nova
  kernel "$kver" linux-nova
  put "$NOVA_ROOT/boot/limine.conf" '/+Nova
  //linux-nova
    protocol: efi
    path: boot():/EFI/Linux/nova_linux-nova.efi
  //linux-nova (fallback)
    protocol: efi
    path: boot():/EFI/Linux/nova_linux-nova-fallback.efi
'
  uki "nova_linux-nova.efi" "$kver"
  uki "nova_linux-nova-fallback.efi" "$kver"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/src/cli/bin/nova-update-apply"
}

teardown() { teardown_scratch; }

# The script has a write_file of its own, so the files here come from put.
put() { # path [content]
  mkdir -p -- "$(dirname -- "$1")"
  printf '%s' "${2:-}" >"$1"
}

# The line a kernel image carries for its build: the release, who built it
# where, and the date it was built.
build_line() { # release [date]
  printf '%s (linux@archlinux) #1 SMP PREEMPT_DYNAMIC %s' "$1" "${2:-Thu, 03 Dec 2026 10:00:00 +0000}"
}

# A kernel's folder, and its package, which owns it; "kept", as
# kernel-modules-hook keeps the one of a running kernel an update replaced,
# the folder alone, no package's.
kernel() { # release pkgbase [kept]
  put "$NOVA_ROOT/usr/lib/modules/$1/pkgbase" "$2"
  bzimage "$NOVA_ROOT/usr/lib/modules/$1/vmlinuz" "$(build_line "$1")"
  [[ ${3:-} != kept ]] || return 0
  put "$NOVA_ROOT/var/lib/pacman/local/$2-${1//-/.}-1/desc" "$2"
  put "$NOVA_ROOT/var/lib/pacman/local/$2-${1//-/.}-1/files" \
    "$(printf '%s\n' %FILES% "usr/lib/modules/$1/" "usr/lib/modules/$1/pkgbase" "usr/lib/modules/$1/vmlinuz")"
}

# A UKI of a kernel's build: the kernel image inside it carries the build's
# line.
uki() { # name release [build date]
  mkdir -p "$NOVA_ROOT/boot/EFI/Linux"
  printf 'MZ\0\0%s\0' "$(build_line "$2" "${3:-}")" >"$NOVA_ROOT/boot/EFI/Linux/$1"
}

@test "boot entries: every kernel has an entry and current images" {
  run verify_boot_entries
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "boot entries: an image the kernel hook did not rebuild is caught" {
  uki "nova_linux-nova-fallback.efi" 7.2.10-arch-nova
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"EFI/Linux/nova_linux-nova-fallback.efi was not rebuilt for the installed linux-nova ($kver)"* ]]
}

# An image of another build of the same release (the same package version
# put in again from a build made by hand) still names the release, and is
# caught by the build's date.
@test "boot entries: an image of an earlier build of the same release is caught" {
  uki "nova_linux-nova.efi" "$kver" "Mon, 30 Nov 2026 08:00:00 +0000"
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"EFI/Linux/nova_linux-nova.efi was not rebuilt for the installed linux-nova ($kver)"* ]]
  [[ $output != *"nova_linux-nova-fallback.efi was not"* ]]
  # A kernel image whose build cannot be read is checked by its release.
  put "$NOVA_ROOT/usr/lib/modules/$kver/vmlinuz" 'not a bzImage'
  run verify_boot_entries
  [ "$status" -eq 0 ]
}

@test "boot entries: a missing image and a kernel without an entry are caught" {
  rm "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova.efi"
  kernel 6.18.57-2-lts linux-lts
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"loads /EFI/Linux/nova_linux-nova.efi but"* ]]
  [[ $output == *"no boot entry for the installed kernel linux-lts"* ]]
}

@test "boot entries: linux is not mistaken for linux-nova or linux-lts" {
  kernel 7.2.11-arch1-1 linux
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"no boot entry for the installed kernel linux"* ]]
}

# The power went as pacman unpacked the new linux-nova: its folder in the
# database without desc or files list, its modules folder no package's, the
# boot image the old kernel's; linux-lts whole beside it.
@test "boot entries: a kernel pacman did not finish putting in does not pass, nor does it with its folder put aside" {
  kernel 6.18.57-2-lts linux-lts
  put "$NOVA_ROOT/boot/limine.conf" "$(cat "$NOVA_ROOT/boot/limine.conf")
  //linux-lts
    protocol: efi
    path: boot():/EFI/Linux/nova_linux-lts.efi
"
  uki nova_linux-lts.efi 6.18.57-2-lts
  run verify_boot_entries
  [ "$status" -eq 0 ]
  rm -r "$NOVA_ROOT"/var/lib/pacman/local/linux-nova-*
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/linux-nova-7.3.7.arch1-1"
  : >"$NOVA_ROOT/var/lib/pacman/local/linux-nova-7.3.7.arch1-1/mtree"
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"pacman did not finish putting in linux-nova"* ]]
  # A try took its folder out to put it in anew, and stopped first.
  rm -r "$NOVA_ROOT/var/lib/pacman/local/linux-nova-7.3.7.arch1-1"
  put "$BEGAN" "$(printf '# cut: linux-nova\nbash-5.3-1\n')"
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"pacman did not finish putting in linux-nova"* ]]
  run boot_advice
  [[ $output == *"Update again (nova update), which puts them in."* ]]
}

@test "boot entries: no installed kernel at all does not pass" {
  rm -r "$NOVA_ROOT"/var/lib/pacman/local/linux-nova-*
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"no installed kernel found"* ]]
}

# limine-snapper-sync's entries boot a snapshot: one that names the kernel
# is no entry of the kernel installed.
@test "boot entries: a kernel named only in the Snapshots menu, or in a path, has no entry" {
  put "$NOVA_ROOT/boot/limine.conf" '/+Nova
  //Recovery
    protocol: efi
    path: boot():/EFI/Linux/nova_linux-nova.efi
  //Snapshots
    ///2026-11-30 10:00
      ////linux-nova
        protocol: efi
        path: boot():/EFI/Linux/nova_linux-nova.efi
'
  run verify_boot_entries
  [ "$status" -eq 1 ]
  [[ $output == *"has no boot entry for the installed kernel linux-nova"* ]]
  # Its own entry after the menu is one.
  put "$NOVA_ROOT/boot/limine.conf" "$(cat "$NOVA_ROOT/boot/limine.conf")
  //linux-nova
    protocol: efi
    path: boot():/EFI/Linux/nova_linux-nova.efi
"
  run verify_boot_entries
  [ "$status" -eq 0 ]
}

# An update that replaced the running kernel: kernel-modules-hook has put its
# folder back, whole, until the restart, beside the new kernel's.
@test "boot entries: the replaced kernel's folder, kept until the restart, is no kernel to boot" {
  kernel 7.2.10-arch-nova linux-nova kept
  kernel 6.18.56-1-lts linux-lts kept
  run verify_boot_entries
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # Nor counted twice in the room its images need again.
  truncate -s 3M "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova.efi" "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova-fallback.efi"
  run images_mib "$NOVA_ROOT/boot"
  [ "$output" = 6 ]
}

# The check alone, as nova update --check-boot runs it, with the fallback's
# check next to the script as it is installed.
check_boot_alone() { # fallback check's status
  mkdir -p "$SCRATCH/lib"
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$SCRATCH/lib/"
  printf '#!/bin/bash\necho "nova-boot-check $*" >>"$SCRATCH/calls"\nexit %s\n' "$1" >"$SCRATCH/lib/nova-boot-check"
  chmod +x "$SCRATCH"/lib/*
  "$SCRATCH/lib/nova-update-apply" --check-boot
}

@test "--check-boot checks the entries and the fallback, and changes nothing" {
  run check_boot_alone 0
  [ "$status" -eq 0 ]
  [[ $output == *"Boot entries look right"* ]]
  [ "$(cat "$SCRATCH/calls")" = "nova-boot-check status" ]
  [ ! -e "$NOVA_ROOT/etc/pacman.d" ]
}

@test "--check-boot says when the entries do not check out, and how to look again" {
  rm "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova.efi"
  run check_boot_alone 0
  [ "$status" -eq 3 ]
  [[ $output == *"do NOT check out"* ]]
  [[ $output == *"sudo limine-update, then nova update --check-boot"* ]]
  run check_boot_alone 1
  [ "$status" -eq 3 ]
}

@test "a boot partition fstab names but nobody mounted is caught, with what to do" {
  findmnt() { return 0; }
  mountpoint() { return 1; }
  ROOT='' run esp_unmounted /boot
  [ "$status" -eq 0 ]
  ROOT='' run boot_advice "snapshot 12 is the state before this update"
  [[ $output == *"Mount the boot partition (sudo mount /boot)"* ]]
  [[ $output == *"Snapshot 12 is the state before this update."* ]]
  mountpoint() { return 0; }
  ROOT='' run esp_unmounted /boot
  [ "$status" -eq 1 ]
}

@test "pacman's lock left from before this boot is taken away; one made since is not" {
  put "$SCRATCH/stat" "$(printf 'cpu 1 2 3\nbtime 2000000000\n')"
  export NOVA_PROC_STAT=$SCRATCH/stat
  put "$NOVA_ROOT/var/lib/pacman/db.lck"
  touch -d @1999999000 "$NOVA_ROOT/var/lib/pacman/db.lck"
  run take_lock "an update"
  [ "$status" -eq 0 ]
  [[ $output == *"pacman's lock was left by a computer that stopped"* ]]
  [ ! -e "$NOVA_ROOT/var/lib/pacman/db.lck" ]
  put "$NOVA_ROOT/var/lib/pacman/db.lck"
  touch -d @2000000100 "$NOVA_ROOT/var/lib/pacman/db.lck"
  run take_lock "an update"
  [ "$status" -eq 0 ]
  [ -e "$NOVA_ROOT/var/lib/pacman/db.lck" ]
}

@test "the update's snapshots are kept apart from the ones around every pacman run" {
  snapper() { echo "snapper $*"; }
  run snapshot "nova update v1.0.0 -> v1.1.0" --type pre
  [[ $output == *"--cleanup-algorithm number --userdata important=yes"* ]]
}

@test "a failed pacman puts back the mirror files and the databases that went with them" {
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  put "$SYNC_DIR/core.db" 'old core'
  backup_config
  put "$MIRRORLIST" 'new mirror'
  put "$SYNC_DIR/core.db" 'new core'
  put "$SYNC_DIR/extra.db" 'new extra'
  run restore_config
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ "$(cat "$SYNC_DIR/core.db")" = 'old core' ]
  [ ! -e "$SYNC_DIR/extra.db" ]
  [ ! -e "$SYNC_DIR.nova-prev" ]
}

@test "an update that never finished keeps what was there before it to go back to" {
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  put "$SYNC_DIR/core.db" 'old core'
  backup_config
  # The power goes after the new files are written.
  put "$MIRRORLIST" 'half mirror'
  put "$SYNC_DIR/core.db" 'half core'
  run backup_config
  [[ $output == *"did not finish"* ]]
  put "$MIRRORLIST" 'new mirror'
  restore_config 2>/dev/null
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$SYNC_DIR/core.db")" = 'old core' ]
  [ ! -e "$SYNC_DIR.nova-prev" ] && [ ! -e "$SYNC_DIR.nova-old" ]
}

@test "a successful update drops the copies" {
  put "$MIRRORLIST" 'old mirror'
  put "$SYNC_DIR/core.db" 'old core'
  backup_config
  drop_backup
  [ ! -e "$MIRRORLIST.nova-prev" ]
  [ ! -e "$SYNC_DIR.nova-prev" ]
  [ "$(cat "$SYNC_DIR/core.db")" = 'old core' ]
}

@test "an update points pacman at the release's Arch snapshot and [nova] repository" {
  mkdir -p "$NOVA_ROOT/etc/pacman.d"
  tag=v1.1.0 arch_date=2026/10/19 nova_repo=https://example.org/repo write_config
  [ "$(cat "$MIRRORLIST")" = '# Managed by nova update; the next update rewrites this file.
# nova-release: v1.1.0
# arch-date: 2026/10/19
Server = https://archive.archlinux.org/repos/2026/10/19/$repo/os/$arch' ]
  [ "$(cat "$REPOFILE")" = "# Managed by nova update; the next update rewrites this file.
# nova-release: v1.1.0
Server = https://example.org/repo" ]
}

# A whole update, with the helpers next to the script as they are installed,
# and pacman, snapper (snapshot 7) and limine-update stubbed.
prepare_update() {
  mkdir -p "$SCRATCH/lib" "$SCRATCH/bin" "$NOVA_ROOT/etc/pacman.d"
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$SCRATCH/lib/"
  # Arch's repositories without multilib, unless a test says otherwise: never
  # this computer's pacman.conf.
  # Nothing held back with IgnorePkg or IgnoreGroup.
  printf '#!/bin/bash\n[[ $1 != --repo-list ]] || printf "%%s\\n" core extra\n' >"$SCRATCH/bin/pacman-conf"
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/lib/nova-hw-detect"
  printf '#!/bin/bash\necho "${0##*/} $*" >>"$SCRATCH/calls"\n' >"$SCRATCH/bin/pacman"
  cp "$SCRATCH/bin/pacman" "$SCRATCH/bin/limine-update"
  printf '#!/bin/bash\necho 7\n' >"$SCRATCH/bin/snapper"
  chmod +x "$SCRATCH"/lib/* "$SCRATCH"/bin/*
  room 100000 100000
}

room() { # MiB free on /, then on the boot partition
  export NOVA_FREE_SPACE=$SCRATCH/free
  printf '%s %s\n' "$NOVA_ROOT/" "$1" "$NOVA_ROOT/boot" "$2" >"$NOVA_FREE_SPACE"
}

run_update() {
  PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --tag v1.1.0 --version 1.1.0 \
    --arch-date 2026/10/19 --nova-repo https://example.org/repo --noconfirm "$@"
}

whole_update() {
  prepare_update
  run_update
}

@test "an update: the keyrings, then pacman, then the boot entries checked" {
  run whole_update
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Su --noconfirm
pacman -Qu" ]
  [[ $output == *"Snapshot 7 taken"* ]]
  [[ $output == *"Arch snapshot 2026/10/19 and v1.1.0"* ]]
  [[ $output == *"Boot entries look right"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

# pacman -Su installing another nova-update-apply, as pacman does: a new file
# put in the old one's place, whose steps after pacman say who runs them and
# whether this update's lock is held. With "older", one from before the
# hand-over (an older release's, after a move back).
new_copy() { # [older]
  sed 's/^after_pacman() {$/&\
  echo "after pacman: the new copy, the lock $(flock -n "$ROOT\/run\/nova-update.lock" true \&\& echo free || echo held)" >>"$SCRATCH\/calls"/' \
    "$REPO_ROOT/src/cli/bin/nova-update-apply" >"$SCRATCH/next"
  grep -q 'after pacman: the new copy' "$SCRATCH/next"
  [[ ${1:-} != older ]] || sed -i '/^# nova:after-pacman=1$/d' "$SCRATCH/next"
  chmod +x "$SCRATCH/next"
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
echo "${0##*/} $*" >>"$SCRATCH/calls"
if [[ $1 == -Su* ]]; then cp "$SCRATCH/next" "$SCRATCH/lib/.next" && mv -f "$SCRATCH/lib/.next" "$SCRATCH/lib/nova-update-apply"; fi
exit 0
STUB
}

# cp and dd, saying in calls where each package file they copy goes, as
# "copy <path>".
copies_said() {
  cat >"$SCRATCH/bin/cp" <<'STUB'
#!/bin/bash
[[ ${*: -1} != *.pkg.tar* ]] || echo "copy ${*: -1}" >>"$SCRATCH/calls"
exec /usr/bin/cp "$@"
STUB
  cat >"$SCRATCH/bin/dd" <<'STUB'
#!/bin/bash
for arg; do
  [[ $arg != of=*.pkg.tar* ]] || echo "copy ${arg#of=}" >>"$SCRATCH/calls"
done
exec /usr/bin/dd "$@"
STUB
  chmod +x "$SCRATCH/bin/cp" "$SCRATCH/bin/dd"
}

# The steps after pacman alone, as run_installed starts them, with this
# update's lock open on fd 7 and held by nobody yet.
handed_run() { # arguments
  mkdir -p "$NOVA_ROOT/run"
  bash -c 'exec 7>"$1/run/nova-update.lock"; shift; exec "$@"' _ "$NOVA_ROOT" env PATH="$SCRATCH/bin:$PATH" \
    "$SCRATCH/lib/nova-update-apply" --after-pacman --lock-fd 7 --tag v1.1.0 --version 1.1.0 \
    --arch-date 2026/10/19 --nova-repo https://example.org/repo --noconfirm "$@"
}

@test "the steps after pacman are the ones of the nova-update-apply it installed, under the same lock" {
  prepare_update
  new_copy
  copies_said
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run run_update --package "$chrome"
  [ "$status" -eq 0 ]
  grep -qx 'after pacman: the new copy, the lock held' "$SCRATCH/calls"
  # Its post-update snapshot is the pair of the one taken before.
  [[ $output == *"Taking the post-update snapshot"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  # The built package went in from the copy this update made at its start,
  # copied once and never again, and every staged copy is gone.
  [ "$(grep -c '^copy ' "$SCRATCH/calls")" -eq 1 ]
  grep -qx "pacman -U --needed --noconfirm $(sed -n 's/^copy //p' "$SCRATCH/calls")" "$SCRATCH/calls"
  grep -qE "^copy $NOVA_ROOT/var/tmp/nova-update\\.[A-Za-z0-9]+/google-chrome-141\\.0-1-x86_64\\.pkg\\.tar\\.zst$" "$SCRATCH/calls"
  [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
  [ ! -e "$MIRRORLIST.nova-absent" ]
}

@test "one from before the hand-over, after a move back: this one runs the steps after pacman itself" {
  prepare_update
  new_copy older
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  # The older copy is in place, and ran nothing.
  fails grep -q '^# nova:after-pacman=1$' "$SCRATCH/lib/nova-update-apply"
  grep -q 'after pacman: the new copy' "$SCRATCH/lib/nova-update-apply"
  fails grep -q 'after pacman: the new copy' "$SCRATCH/calls"
  [[ $output == *"Boot entries look right"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

# A move between releases: new_copy's, with the nova package <version> in
# pacman's folder of what is installed after it, and with -T saying every
# name it is given is missing. nova_was <version> puts one there before.
nova_was() { # version
  rm -rf "$NOVA_ROOT"/var/lib/pacman/local/nova-[0-9]*
  installed "nova-$1"
}

moving_to() { # version [older]
  new_copy "${2:-}"
  echo "$1" >"$SCRATCH/nova-next"
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
[[ $1 != -T ]] || { shift; printf '%s\n' "$@"; exit 127; }
echo "${0##*/} $*" >>"$SCRATCH/calls"
if [[ $1 == -Su* ]]; then
  cp "$SCRATCH/next" "$SCRATCH/lib/.next" && mv -f "$SCRATCH/lib/.next" "$SCRATCH/lib/nova-update-apply"
  rm -rf "$NOVA_ROOT"/var/lib/pacman/local/nova-[0-9]*
  folder=$NOVA_ROOT/var/lib/pacman/local/nova-$(cat "$SCRATCH/nova-next")
  mkdir -p "$folder" && : >"$folder/desc" && : >"$folder/files"
fi
exit 0
STUB
}

@test "a move back to a release from before the hand-over adds nothing it never had, and asks no helper it lacks" {
  prepare_update
  # Steam is in, multilib on, and the controllers' rules not.
  printf '#!/bin/bash\nprintf "%%s\\n" core extra multilib\n' >"$SCRATCH/bin/pacman-conf"
  installed lib32-glibc-2.42-1
  nova_was 1.2.0-1
  moving_to 1.1.0-1 older
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  # The older release has no nova-hw-packages: no graphics plan, nothing said.
  [[ $output != *nova-hw-packages* && $output != *"could not tell which graphics drivers"* ]]
  fails grep -q steam-devices "$SCRATCH/calls"
  # Onto a release with the hand-over, the release's own steps add them.
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$SCRATCH/lib/"
  rm "$SCRATCH/calls"
  moving_to 1.3.0-1
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --noconfirm steam-devices' "$SCRATCH/calls"
}

@test "on a move back the newer copy, which started it, sets the boot autologin after the older one's steps" {
  prepare_update
  session_start_installed
  # An older copy with the hand-over that knows nothing of the line in place,
  # nor of the os-release a newer one writes; and a release without
  # nova-os-release, which leaves Nova's file where Arch's link was.
  older_line() { sed -i 's/^login_command() {$/&\n  return 0/; s/^os_release_back() {$/&\n  return 0/' "$SCRATCH/next"; }
  greetd_config "$LOGIN_UWSM"
  put "$NOVA_ROOT/etc/os-release" "$(printf 'NAME="Nova"\nID=nova\nVERSION="1.2.0"')"
  nova_was 1.2.0-1
  moving_to 1.1.0-1
  older_line
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  grep -qx 'after pacman: the new copy, the lock held' "$SCRATCH/calls"
  grep -qxF -- "$LOGIN_NOVA" "$NOVA_ROOT/etc/greetd/config.toml"
  [ "$(readlink "$NOVA_ROOT/etc/os-release")" = ../usr/lib/os-release ]
  # Moving forward, the newer release's own steps are the last word, even
  # where --allow-downgrade was given.
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$SCRATCH/lib/"
  greetd_config "$LOGIN_UWSM"
  moving_to 1.3.0-1
  older_line
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  grep -qxF -- "$LOGIN_UWSM" "$NOVA_ROOT/etc/greetd/config.toml"
}

@test "the steps after pacman alone need the update's own lock, handed down" {
  prepare_update
  local fd
  # The lock is looked at before anything else: nothing of the packages
  # handed with it is copied or installed.
  copies_said
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  for fd in 1 99 x; do
    run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --after-pacman --lock-fd "$fd" --tag v1.1.0 --version 1.1.0 \
      --arch-date 2026/10/19 --nova-repo https://example.org/repo --package "$chrome"
    [ "$status" -eq 1 ]
    [[ $output == *"its --lock-fd is the update's lock"* ]]
  done
  # Another update holds it.
  mkdir -p "$NOVA_ROOT/run"
  exec {held}>"$NOVA_ROOT/run/nova-update.lock"
  flock "$held"
  run bash -c 'exec 7<"$1/run/nova-update.lock"; shift; exec "$@"' _ "$NOVA_ROOT" env PATH="$SCRATCH/bin:$PATH" \
    "$SCRATCH/lib/nova-update-apply" --after-pacman --lock-fd 7 --tag v1.1.0 --version 1.1.0 \
    --arch-date 2026/10/19 --nova-repo https://example.org/repo --package "$chrome"
  exec {held}>&-
  [ "$status" -eq 1 ]
  [[ $output == *"another Nova update is running"* ]]
  [ ! -e "$SCRATCH/calls" ]
}

@test "the steps after pacman install the update's own copies where they are, and nothing from elsewhere" {
  prepare_update
  local chrome staged name=google-chrome-141.0-1-x86_64.pkg.tar.zst
  chrome=$(built_package "$name")
  mkdir -p "$NOVA_ROOT/var/tmp"
  staged=$(mktemp -d -p "$NOVA_ROOT/var/tmp" nova-update.XXXXXX)
  cp "$chrome" "$staged/"
  copies_said
  run handed_run --package "$staged/$name"
  [ "$status" -eq 0 ]
  grep -qx "pacman -U --needed --noconfirm $staged/$name" "$SCRATCH/calls"
  fails grep -q '^copy ' "$SCRATCH/calls"
  # The folder is the starter's, which removes it once this returns.
  [ -f "$staged/$name" ]
  # A package anywhere else, or in such a folder another account could
  # write to, could have changed since the starter checked it: it is left
  # out and said, the steps go on to their end, and end with problems.
  for bad in "$chrome" "$staged/$name"; do
    [[ $bad != "$staged"/* ]] || chmod 0777 "$staged"
    rm -f "$SCRATCH/calls"
    run handed_run --package "$bad"
    [ "$status" -eq 4 ]
    [[ $output == *"will not install $bad"* ]]
    [[ $output == *"Nova is now on v1.1.0."* ]]
    fails grep -q '^pacman -U' "$SCRATCH/calls"
    fails grep -q '^copy ' "$SCRATCH/calls"
  done
}

@test "however a run with built packages ends, nothing it staged is left in /var/tmp" {
  prepare_update
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  # The package lists cannot be read, nor the packages go in: the apps
  # alone, and a repair.
  printf '#!/bin/bash\necho core\n' >"$SCRATCH/bin/pacman-conf"
  printf '#!/bin/bash\n[[ $1 != -Qqp ]] || exec /usr/bin/pacman "$@"\necho "${0##*/} $*" >>"$SCRATCH/calls"\n[[ $1 != -Sy && $1 != -U ]]\n' >"$SCRATCH/bin/pacman"
  for only in --packages-only --repair; do
    run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" "$only" --package "$chrome"
    [ "$status" -ne 0 ]
    grep -q '^pacman -Sy' "$SCRATCH/calls"
    [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
  done
  # An update whose copy of the pins cannot be made.
  put "$MIRRORLIST" 'old mirror'
  cat >"$SCRATCH/bin/cp" <<'STUB'
#!/bin/bash
[[ ${*: -1} != *.nova-prev.tmp ]] || exit 1
exec /usr/bin/cp "$@"
STUB
  chmod +x "$SCRATCH/bin/cp"
  run run_update --package "$chrome"
  [ "$status" -ne 0 ]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
}

@test "a disk too full for an update stops it before anything changes, and says so" {
  prepare_update
  room 900 100000
  run run_update --no-snapshot
  [ "$status" -eq 1 ]
  [[ $output == *"the disk is too full to update: / has 900 MiB free, and an update needs 4 GiB, so nothing was changed."* ]]
  [[ $output == *"sudo pacman -Sc deletes old downloads"* ]]
  [ ! -e "$SCRATCH/calls" ]
  [ ! -e "$MIRRORLIST" ]
}

# pacman -Sc deletes the downloads of packages not installed: an update that
# did not finish has its next ones there, which a try with no network puts
# in from.
@test "a disk too full to finish an update that did not finish keeps pacman's downloads" {
  prepare_update
  put "$MIRRORLIST.nova-prev" 'old mirror'
  room 900 100000
  run run_update --no-snapshot
  [ "$status" -eq 1 ]
  [[ $output == *"the disk is too full to update: / has 900 MiB free"* ]]
  [[ $output != *"pacman -Sc"* ]]
  [[ $output == *"keep pacman's downloads, which the update that did not finish goes on from"* ]]
  [ ! -e "$SCRATCH/calls" ]
}

# systemd-ac-power's answer: its exit status, 0 on a charger.
charger() { # status
  export NOVA_AC_POWER=$SCRATCH/bin/systemd-ac-power
  printf '#!/bin/bash\nexit %s\n' "$1" >"$NOVA_AC_POWER"
  chmod +x "$NOVA_AC_POWER"
}

# UPower's display device, as upower -i prints it: its state and charge.
battery() { # state percentage
  export NOVA_UPOWER=$SCRATCH/bin/upower
  cat >"$NOVA_UPOWER" <<STUB
#!/bin/bash
[[ \$* == "-i /org/freedesktop/UPower/devices/DisplayDevice" ]] || exit 1
printf '  native-path:          (null)\n  power supply:         yes\n  battery\n    present:             yes\n    state:               %s\n    percentage:          %s\n    icon-name:          '"'battery-low-symbolic'"'\n' "$1" "$2"
STUB
  chmod +x "$NOVA_UPOWER"
}

@test "on battery and low, an update does not begin, and says to plug in" {
  prepare_update
  put "$MIRRORLIST" 'old mirror'
  battery discharging 12.4%
  # The stub snapper says when a snapshot was asked for.
  printf '#!/bin/bash\necho "snapper $*" >>"$SCRATCH/calls"\necho 7\n' >"$SCRATCH/bin/snapper"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"the battery is at 12%, too low to begin an update, which a battery that runs out would leave half done: plug in a charger, any will do, and update then. Nothing was changed."* ]]
  [ ! -e "$SCRATCH/calls" ]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ ! -e "$MIRRORLIST.nova-prev" ]
}

@test "plugged in, or with charge enough, or no battery to ask about, the update goes on" {
  local how
  for how in 'charging 5%' 'pending-charge 8%' 'fully-charged 100%' 'discharging 20%' 'unknown 0%'; do
    rm -f "$SCRATCH/calls"
    prepare_update
    # shellcheck disable=SC2086 # the state, then the charge
    battery $how
    run run_update
    [ "$status" -eq 0 ] || { echo "$how: $output"; false; }
    [[ $output == *"Nova is now on v1.1.0."* ]]
  done
  # A desktop's UPower, or none.
  printf '#!/bin/bash\nexit 1\n' >"$NOVA_UPOWER"
  run run_update
  [ "$status" -eq 0 ]
}

@test "the charge that counts is the bar's, from where the battery really runs out, which only raises the bar" {
  prepare_update
  battery discharging 25%
  # (25 - 11) / 89: 16% shown.
  run run_update --battery-empty 11
  [ "$status" -eq 1 ]
  [[ $output == *"the battery is at 16%, too low to begin an update"* ]]
  battery discharging 30%
  run run_update --battery-empty 11
  [ "$status" -eq 0 ]
  # A point Battery Life never learns lowers nothing: the gauge's own then.
  battery discharging 25%
  run run_update --battery-empty 40
  [ "$status" -eq 0 ]
  # Nor is any file read for one, not even Battery Life's: nova update hands
  # on what nova battery empty stands by, for the battery in now.
  local home
  home=$(getent passwd "$(id -u)" | cut -d: -f6)
  put "$NOVA_ROOT$home/.local/state/nova-batterylife/empty" "$(printf 'battery\tBAT0\nfull\t80000000\nempty\t11\n')"
  PKEXEC_UID=$(id -u) run run_update
  [ "$status" -eq 0 ]
  run run_update --battery-empty 11%
  [ "$status" -eq 1 ]
  [[ $output == *"bad --battery-empty"* ]]
}

@test "the battery check alone, as the user, changes nothing and counts from the point it is handed" {
  prepare_update
  battery discharging 25%
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --check-power --battery-empty 11
  [ "$status" -eq 1 ]
  [[ $output == *"the battery is at 16%, too low to begin an update"* ]]
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --check-power
  [ "$status" -eq 0 ]
  battery discharging 40%
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --check-power --battery-empty 11
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$SCRATCH/calls" ]
  [ ! -e "$NOVA_ROOT/run" ]
}

@test "pending-discharge counts as on battery; a charger, however weak, as plugged in" {
  prepare_update
  battery pending-discharge 10%
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"the battery is at 10%"* ]]
  # A USB-C charger weaker than the draw: still discharging, and plugged in
  # by systemd's answer, as logind's.
  battery discharging 5%
  charger 1
  run run_update
  [ "$status" -eq 1 ]
  charger 0
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

@test "an update that did not finish is finished on a low battery, which is said" {
  prepare_update
  installed_old
  put "$MIRRORLIST.nova-prev" 'older mirror'
  battery discharging 4%
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"the battery is at 4%: low, but an update that did not finish is finished all the same"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

@test "a repair and the apps alone go in on battery, low or not: they are no release" {
  prepare_update
  lists_read
  battery discharging 3%
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --repair --noconfirm
  [ "$status" -eq 0 ]
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  grep -q '^pacman -U --needed --noconfirm ' "$SCRATCH/calls"
}

@test "a boot partition without room for its images once more stops it too" {
  prepare_update
  # The fallback: 300 MiB, and the main image's few bytes, rounded up.
  truncate -s 300M "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova-fallback.efi"
  room 100000 364
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"the boot partition is too full to update: it has 364 MiB free, and the boot images the update writes need 365 MiB, so nothing was changed."* ]]
  [[ $output == *"snapper delete <number>"* ]]
  [[ $output != *"Snapshot 7 taken"* ]]
  [ ! -e "$SCRATCH/calls" ]
  room 100000 365
  run run_update
  [[ $output != *"too full"* ]]
  grep -q '^pacman -Su' "$SCRATCH/calls"
}

@test "the boot check and the apps alone change no release, and need no room" {
  prepare_update
  room 0 0
  run check_boot_alone 0
  [ "$status" -eq 0 ]
  lists_read
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
}

@test "the room is read from the file system itself, without the seam" {
  unset NOVA_FREE_SPACE
  run free_mib /
  [ "$status" -eq 0 ]
  [[ $output =~ ^[0-9]+$ ]]
}

@test "an update whose boot entries limine-update cannot repair says so" {
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  run whole_update
  [ "$status" -eq 3 ]
  grep -qx 'limine-update ' "$SCRATCH/calls"
  [[ $output == *"do NOT check out"* ]]
  [[ $output == *"Snapshot 7 is the state before this update."* ]]
}

# nova update stopped, at a logout say, or a `| tee` ended: the rest of the
# output finds no reader. Killed by SIGPIPE, the update used to stop between
# pacman's two runs, its new pins in place and none of its checks done.
@test "an update whose output's reader goes away goes on to its end, into the log" {
  prepare_update
  printf '#!/bin/bash\necho "${0##*/} $*" >>"$SCRATCH/calls"\nsleep 0.3\n' >"$SCRATCH/bin/pacman"
  mkdir -p "$NOVA_ROOT/var/log"
  run_update 2>&1 | head -n 1 >/dev/null
  [ "${PIPESTATUS[0]}" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Su --noconfirm
pacman -Qu" ]
  grep -q "what read the output went away; continuing here" "$NOVA_ROOT/var/log/nova-update.log"
  grep -q "Nova is now on v1.1.0." "$NOVA_ROOT/var/log/nova-update.log"
  [ ! -e "$MIRRORLIST.nova-prev" ]
}

# What the boot check says after the reader went away is in the log too.
@test "an update whose output's reader goes away keeps its warnings, in the log" {
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  prepare_update
  printf '#!/bin/bash\necho "${0##*/} $*" >>"$SCRATCH/calls"\nsleep 0.3\n' >"$SCRATCH/bin/pacman"
  mkdir -p "$NOVA_ROOT/var/log"
  { run_update 2>&1 || echo $? >"$SCRATCH/status"; } | head -n 1 >/dev/null
  [ "$(cat "$SCRATCH/status")" -eq 3 ]
  grep -q "what read the output went away; continuing here" "$NOVA_ROOT/var/log/nova-update.log"
  grep -q "nova update: the boot entries do NOT check out" "$NOVA_ROOT/var/log/nova-update.log"
}

# After a logout, the root half's output is the log, and so is the output of
# the steps after pacman it starts, which never saw the logout (output_gone
# unset there): pacman's lines go into the log once, never followed from
# the log back into it.
@test "an update whose output is the log follows no transaction back into it" {
  prepare_update
  lists_read
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  sed -i '1a [[ $1 != -U ]] || { sleep 0.3; echo "installing google-chrome..."; }' "$SCRATCH/bin/pacman"
  mkdir -p "$NOVA_ROOT/var/log"
  env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome" \
    >>"$NOVA_ROOT/var/log/nova-update.log" 2>&1
  [ "$(grep -c '^installing google-chrome\.\.\.$' "$NOVA_ROOT/var/log/nova-update.log")" -eq 1 ]
  [ "$(stat -c %s "$NOVA_ROOT/var/log/nova-update.log")" -lt 4096 ]
}

# After a broken pipe or a hangup the errors go with the output, into the
# log: never left on the reader that went away, where every warning, and
# what snapper, limine-update and the boot check say, would be lost.
@test "after a broken pipe or a hangup, the errors go into the log with the output" {
  local script=$REPO_ROOT/src/cli/bin/nova-update-apply log=$SCRATCH/nova-update.log
  run bash -c 'source "$1"; LOG=$2; exec >&-; out 1 "a line"; warn "after the pipe"; echo "a command'"'"'s error" >&2' _ "$script" "$log"
  [ "$status" -eq 0 ]
  grep -qx 'a line' "$log"
  grep -qx 'nova update: after the pipe' "$log"
  grep -qx "a command's error" "$log"
  [[ $output != *"after the pipe"* ]]
  rm -f "$log"
  # A hangup ignored by what started the tests, a bash could not trap.
  run env --default-signal=HUP bash -c 'source "$1"; LOG=$2; trap on_hangup HUP; kill -HUP $$; warn "after the hangup"' _ "$script" "$log"
  [ "$status" -eq 0 ]
  grep -qx '==> the terminal closed; continuing here' "$log"
  grep -qx 'nova update: after the hangup' "$log"
  [[ $output != *"after the hangup"* ]]
}

# A warning in a $( ) or < <( ) whose stderr's reader is gone: only the
# errors go to the log there, as the output is what the caller reads (the
# --overwrite of cut_short_overwrite, the names of cut_in_lists).
@test "a warning in a subshell that finds its reader gone leaves the subshell's output to its caller" {
  local script=$REPO_ROOT/src/cli/bin/nova-update-apply log=$SCRATCH/nova-update.log
  run bash -c 'source "$1"; LOG=$2; x=$(exec 2>&-; out 2 "nova update: a warning"; echo --overwrite); echo "read: $x"' _ "$script" "$log"
  [ "$status" -eq 0 ]
  [[ $output == *"read: --overwrite"* ]]
  grep -qx 'nova update: a warning' "$log"
  fails grep -q -- '--overwrite' "$log"
}

# A log that cannot be opened (a read-only /var/log) leaves the output
# nowhere, and never ends the run at a broken pipe or a hangup.
@test "a switch to a log that cannot be opened leaves the output nowhere, and the run going" {
  local script=$REPO_ROOT/src/cli/bin/nova-update-apply log=$SCRATCH/no-folder/nova-update.log
  run bash -c 'source "$1"; LOG=$2; exec >&-; out 1 "a line"; warn "on"; echo "$(readlink /proc/$$/fd/1) $(readlink /proc/$$/fd/2)" >"$3"' _ "$script" "$log" "$SCRATCH/after-pipe"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/after-pipe")" = '/dev/null /dev/null' ]
  run env --default-signal=HUP bash -c 'source "$1"; LOG=$2; trap on_hangup HUP; kill -HUP $$; warn "on"; echo "$(readlink /proc/$$/fd/1) $(readlink /proc/$$/fd/2)" >"$3"' _ "$script" "$log" "$SCRATCH/after-hup"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/after-hup")" = '/dev/null /dev/null' ]
  [ ! -e "$SCRATCH/no-folder" ]
}

@test "the apps alone, whose output's reader goes away, go on to their end too" {
  prepare_update
  lists_read
  mkdir -p "$NOVA_ROOT/var/log"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  sed -i '1a [[ $1 != -U ]] || { sleep 0.3; echo "installing google-chrome..."; }' "$SCRATCH/bin/pacman"
  env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome" 2>&1 | head -n 1 >/dev/null
  [ "${PIPESTATUS[0]}" -eq 0 ]
  grep -q '^pacman -U --needed --noconfirm ' "$SCRATCH/calls"
  [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
}

# pacman's -Su as a terminal's session would see it: whether it is in a
# session of its own, and the signals it gets, said in calls; taking a
# second, and stopping as pacman does on SIGINT or SIGHUP (after the package
# it is at, its log saying so, exit 0).
pacman_in_session() {
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
echo "pacman $*" >>"$SCRATCH/calls"
[[ $1 == -Su* ]] || exit 0
stop=''
trap 'stop=INT' INT
trap 'stop=HUP' HUP
[[ $(ps -o sid= -p $$) -eq $$ ]] && echo 'pacman: a session of its own' >>"$SCRATCH/calls"
echo 'upgrading bash...'
for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.1; [[ -z $stop ]] || break; done
mkdir -p "$NOVA_ROOT/var/log"
if [[ -n $stop ]]; then
  echo "pacman: got $stop" >>"$SCRATCH/calls"
  printf '[2026-11-30T10:00:00+0100] [ALPM] %s\n' 'transaction started' 'transaction interrupted' >>"$NOVA_ROOT/var/log/pacman.log"
else
  echo 'upgrading glibc...'
  printf '[2026-11-30T10:00:00+0100] [ALPM] %s\n' 'transaction started' 'transaction completed' >>"$NOVA_ROOT/var/log/pacman.log"
fi
STUB
  chmod +x "$SCRATCH/bin/pacman"
}

# Until the file has the line, ten seconds at most: a signal sent at a fixed
# time would find pacman ready for it only on a machine with nothing else
# to do.
until_line() { # file line
  local _
  for _ in $(seq 200); do
    grep -qxF -- "$2" "$1" 2> /dev/null && return 0
    sleep 0.05
  done
  return 1
}

# The update in a process group of its own, as a terminal's foreground job:
# its Ctrl+C and hangup go to that group. Its output into $SCRATCH/out.
update_in_terminal() {
  PATH="$SCRATCH/bin:$PATH" setsid env --default-signal=INT,HUP "$SCRATCH/lib/nova-update-apply" --tag v1.1.0 --version 1.1.0 \
    --arch-date 2026/10/19 --nova-repo https://example.org/repo --noconfirm >"$SCRATCH/out" 2>&1 &
  update=$!
}

@test "pacman's transaction runs in a session of its own, its output into the log and onto the update's" {
  prepare_update
  pacman_in_session
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman: a session of its own' "$SCRATCH/calls"
  [[ $output == *"upgrading bash..."$'\n'"upgrading glibc..."* ]]
  # Then the update's own lines, once pacman's are all out.
  [[ $output == *"upgrading glibc..."*"Nova is now on v1.1.0."* ]]
  grep -qx 'upgrading glibc...' "$NOVA_ROOT/var/log/nova-update.log"
}

@test "a terminal that closes in the middle stops neither pacman nor the update" {
  prepare_update
  pacman_in_session
  update_in_terminal
  until_line "$NOVA_ROOT/var/log/nova-update.log" 'upgrading bash...'
  kill -HUP -- "-$update"
  wait "$update" || { cat "$SCRATCH/out"; false; }
  fails grep -q 'pacman: got' "$SCRATCH/calls"
  grep -q "the terminal closed; continuing here" "$NOVA_ROOT/var/log/nova-update.log"
  grep -q "Nova is now on v1.1.0." "$NOVA_ROOT/var/log/nova-update.log"
}

@test "after the terminal closed, what the update warns of is in the log, not on the terminal" {
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  prepare_update
  pacman_in_session
  update_in_terminal
  until_line "$NOVA_ROOT/var/log/nova-update.log" 'upgrading bash...'
  kill -HUP -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 3 ]
  grep -q "the terminal closed; continuing here" "$NOVA_ROOT/var/log/nova-update.log"
  grep -q "nova update: the boot entries do NOT check out" "$NOVA_ROOT/var/log/nova-update.log"
  fails grep -q "do NOT check out" "$SCRATCH/out"
}

@test "Ctrl+C in the terminal stops pacman as the one who typed it asks, and says what that leaves" {
  prepare_update
  installed_old
  pacman_in_session
  update_in_terminal
  until_line "$NOVA_ROOT/var/log/nova-update.log" 'upgrading bash...'
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  [ "$(grep -c 'pacman: got INT' "$SCRATCH/calls")" -eq 1 ]
  grep -q "Stopping, as Ctrl+C asks: pacman ends after the package it is at" "$SCRATCH/out"
  grep -q "pacman stopped as asked (Ctrl+C), with only part of v1.1.0 in: do not restart, and update again to finish it" "$SCRATCH/out"
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
}

@test "Ctrl+C reaches the run in the system's scope too, and stops pacman once" {
  prepare_update
  installed_old
  pacman_in_session
  in_users_services
  update_in_terminal
  until_line "$NOVA_ROOT/var/log/nova-update.log" 'upgrading bash...'
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  [ "$(grep -c '^systemd-run' "$SCRATCH/calls")" -eq 2 ]
  [ "$(grep -c 'pacman: got INT' "$SCRATCH/calls")" -eq 1 ]
  grep -q "pacman stopped as asked (Ctrl+C)" "$SCRATCH/out"
}

# A run in the terminal's session would end at a closed terminal or a
# logout, and answers to it the transaction with no terminal never had.
@test "asked in a terminal, pacman takes its default answers as from Settings, in no run of the terminal's" {
  prepare_update
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --tag v1.1.0 --version 1.1.0 \
    --arch-date 2026/10/19 --nova-repo https://example.org/repo
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Su --noconfirm
pacman -Qu" ]
}

# The move back from a snapshot that split a package in two, as openssl 4.1 did
# on 2026-11-10: openssl-3 came in as a dependency and owns the libcrypto.so.3
# the older openssl has itself. pacman answers as it would there; the app and
# its helper built by hand were in no repository before either.
prepare_move_back() { # status of pacman -R [how pacman -Qlq answers, asked what every package owns]
  local all=${2-"printf '/%s\n' usr/ usr/lib/ usr/lib/libcrypto.so.3 usr/share/ usr/share/licenses/"}
  prepare_update
  cat >"$SCRATCH/bin/pacman" <<STUB
#!/bin/bash
echo "pacman \$*" >>"$SCRATCH/calls"
case "\$*" in
  -Qqm) printf '%s\n' google-chrome chrome-helper ;;
  -Qqdm) printf '%s\n' chrome-helper openssl-3 ;;
  '-Qlq openssl-3') printf '/%s\n' usr/ usr/lib/ usr/lib/libcrypto.so.3 usr/share/ usr/share/licenses/ usr/share/licenses/openssl-3/ 'usr/share/licenses/openssl-3/LICENSE[1]' ;;
  -Qlq) $all ;;
  -R*) exit $1 ;;
esac
STUB
  put "$NOVA_ROOT/usr/lib/libcrypto.so.3" 'the older openssl'
  put "$NOVA_ROOT/usr/share/licenses/openssl-3/LICENSE[1]"
  put "$NOVA_ROOT/usr/share/licenses/openssl/LICENSE"
}

@test "going back to an older release takes with it what only the newer one had" {
  prepare_move_back 0
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Qqm
pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Qqdm
pacman -Qlq openssl-3
pacman -Suu --noconfirm --overwrite usr/lib/libcrypto.so.3 --overwrite usr/share/licenses/openssl-3/LICENSE\\[1\\]
pacman -Sl
pacman -R --dbonly --noconfirm openssl-3
pacman -Qlq" ]
  [[ $output == *"The older release has no openssl-3: taken out with the move"* ]]
  # What the older packages own stays; what it alone owned is gone, folder too.
  [ "$(cat "$NOVA_ROOT/usr/lib/libcrypto.so.3")" = 'the older openssl' ]
  [ ! -e "$NOVA_ROOT/usr/share/licenses/openssl-3" ]
  [ -e "$NOVA_ROOT/usr/share/licenses/openssl/LICENSE" ]
}

# The record cannot take what no repository has (a full disk), after the
# copies are made and before the pins change: the pins stay, and nothing
# is left to say an update began.
@test "a move back that stops before the pins change leaves no copies and no record" {
  prepare_move_back 0
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  cat >"$SCRATCH/bin/mktemp" <<'STUB'
#!/bin/bash
if [[ $1 == *.nova-began.XXXXXX && -e ${1%.XXXXXX} ]]; then
  echo 'mktemp: No space left on device' >&2
  exit 1
fi
exec /usr/bin/mktemp "$@"
STUB
  chmod +x "$SCRATCH/bin/mktemp"
  run run_update --allow-downgrade
  [ "$status" -ne 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Qqm" ]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ -z "$(ls "$NOVA_ROOT/etc/pacman.d" | grep -v '^nova-mirrorlist$\|^nova-repo$')" ]
  [ ! -e "$SYNC_DIR.nova-prev" ]
}

@test "a try at a move back that stopped takes out what only the newer release had, as the first would have" {
  prepare_move_back 0
  # The first try stops partway, the older release's lists in place.
  sed -i '/^case/a\  -Suu*) [[ -e $SCRATCH/second ]] || { mkdir -p "$NOVA_ROOT/var/lib/pacman/local/bash-5.3-1"; touch "$NOVA_ROOT/var/lib/pacman/local/bash-5.3-1/"{desc,files}; exit 1; } ;;' "$SCRATCH/bin/pacman"
  run run_update --allow-downgrade
  [ "$status" -eq 1 ]
  [[ $output == *"pacman stopped with only part of v1.1.0 in"* ]]
  # Against the older lists, what only the newer release had is no
  # repository's either.
  sed -i '/^  -Qqm)/s/chrome-helper ;;/chrome-helper openssl-3 ;;/' "$SCRATCH/bin/pacman"
  grep -q 'chrome-helper openssl-3 ;;$' "$SCRATCH/bin/pacman"
  : >"$SCRATCH/second"
  rm "$SCRATCH/calls"
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [[ $output == *"The older release has no openssl-3: taken out with the move"* ]]
  fails grep -qx 'pacman -Qqm' "$SCRATCH/calls"
  grep -qx 'pacman -R --dbonly --noconfirm openssl-3' "$SCRATCH/calls"
}

@test "one that something installed still needs stays, files and all, and the update goes on" {
  prepare_move_back 1
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [[ $output == *"openssl-3 could not be taken out"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  [ -e "$NOVA_ROOT/usr/share/licenses/openssl-3/LICENSE[1]" ]
  ! grep -qx 'pacman -Qlq' "$SCRATCH/calls"
}

# Every file would look like one nobody owns, the older openssl's library too.
@test "with no list of what the packages own, no file is taken off the disk" {
  local answer
  for answer in 'exit 1' true; do
    rm -f "$SCRATCH/calls"
    prepare_move_back 0 "$answer"
    run run_update --allow-downgrade
    [ "$status" -eq 0 ]
    [[ $output == *"the files of openssl-3 stay where they are"* ]]
    [ "$(cat "$NOVA_ROOT/usr/lib/libcrypto.so.3")" = 'the older openssl' ]
    [ -e "$NOVA_ROOT/usr/share/licenses/openssl-3/LICENSE[1]" ]
  done
}

@test "a move back with nothing of the newer release's alone is pacman -Suu as before" {
  prepare_update
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -Qqm
pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Qqdm
pacman -Suu --noconfirm
pacman -Sl" ]
}

# tail sees the update gone within a second; a restart asked for in that
# second, as a script's next line is, was refused in the update's name.
@test "the hold on shutting down is let go as the update leaves, and waited for" {
  sleep 30 3>&- &
  local hold=$!
  power_hold=$hold
  on_exit
  fails running "$hold"
  [ -z "$power_hold" ]
  # With none taken, as in a scratch root, leaving is all there is to do.
  on_exit
}

# An update with logind to ask (no scratch root), whose systemd-inhibit is a
# stub that writes down what it was asked and runs the command it holds for.
@test "the update holds off shutting down and the lid, not sleep, until it is killed outright" {
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/systemd-inhibit" <<'STUB'
#!/bin/bash
args=()
while [[ $1 == --* ]]; do args+=("$1"); shift; done
printf '%s\n' "${args[@]}" >"$SCRATCH/inhibit"
exec "$@"
STUB
  chmod +x "$SCRATCH/bin/systemd-inhibit"
  PATH="$SCRATCH/bin:$PATH" NOVA_ROOT='' bash -c '
    source "$1"
    tag=v1.1.0
    hold_power
    echo "$power_hold" >"$SCRATCH/hold"
    exec sleep 30' _ "$REPO_ROOT/src/cli/bin/nova-update-apply" 3>&- &
  local update=$! hold
  for _ in {1..50}; do [[ -s $SCRATCH/hold && -s $SCRATCH/inhibit ]] && break; sleep 0.1; done
  hold=$(cat "$SCRATCH/hold")
  grep -qx -- '--what=shutdown:handle-lid-switch' "$SCRATCH/inhibit"
  grep -qx -- '--mode=block' "$SCRATCH/inhibit"
  fails grep -q sleep "$SCRATCH/inhibit"
  running "$hold"
  kill -KILL "$update"
  for _ in {1..30}; do running "$hold" || break; sleep 0.1; done
  fails running "$hold"
}

@test "a failed second pin write restores both pins before any pacman runs" {
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  put "$SYNC_DIR/core.db" 'old core'
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/mv" <<'STUB'
#!/bin/bash
if [[ ${3:-} == "$NOVA_ROOT/etc/pacman.d/nova-repo" && ${2:-} != *.nova-prev ]]; then
  echo 'mv: No space left on device' >&2
  exit 1
fi
exec /usr/bin/mv "$@"
STUB
  chmod +x "$SCRATCH/bin/mv"
  run whole_update
  [ "$status" -ne 0 ]
  [[ $output == *"No space left on device"* ]]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ "$(cat "$SYNC_DIR/core.db")" = 'old core' ]
  [ ! -e "$SCRATCH/calls" ]
}

# The disk full once the pins are copied, with the package lists not: what
# the try copied goes, which would otherwise say an update did not finish
# where none began.
@test "a first try whose copies are not all made leaves none, and says nothing was changed" {
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  put "$SYNC_DIR/core.db" 'old core'
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/cp" <<'STUB'
#!/bin/bash
if [[ ${*: -1} == */sync.nova-prev.tmp ]]; then
  echo 'cp: No space left on device' >&2
  exit 1
fi
exec /usr/bin/cp "$@"
STUB
  chmod +x "$SCRATCH/bin/cp"
  run whole_update
  [ "$status" -ne 0 ]
  [[ $output == *"Nothing was changed."* ]]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ -z "$(ls "$NOVA_ROOT/etc/pacman.d" | grep -v '^nova-mirrorlist$\|^nova-repo$')" ]
  [ ! -e "$SYNC_DIR.nova-prev" ] && [ ! -e "$SYNC_DIR.nova-prev.tmp" ]
}

@test "a copy of the pins that cannot be made stops the update before they change" {
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/cp" <<'STUB'
#!/bin/bash
if [[ ${*: -1} == *.nova-prev.tmp ]]; then
  echo 'cp: No space left on device' >&2
  exit 1
fi
exec /usr/bin/cp "$@"
STUB
  chmod +x "$SCRATCH/bin/cp"
  run whole_update
  [ "$status" -ne 0 ]
  [[ $output == *"No space left on device"* ]]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ ! -e "$SCRATCH/calls" ]
}

# Started from a terminal or Settings, the root half is in the user's own
# service manager, whose end at a logout, or systemd-oomd, kills it with
# pacman in the middle. systemd-run --scope runs a command in its own process
# in a scope of the system's: the stub says so, and moves it there.
# With "no-scope" there, it makes no scope for the run itself, as systemd
# can fail to; with "stays" there, the run's cgroup still reads as the
# user's.
in_users_services() { # [how systemd-run answers the probe]
  export NOVA_PROC_CGROUP=$SCRATCH/cgroup
  # A system systemd runs.
  mkdir -p "$NOVA_ROOT/run/systemd/system"
  echo '0::/user.slice/user-1000.slice/user@1000.service/app.slice/nova-update.service' >"$NOVA_PROC_CGROUP"
  # Not in a chroot, unless a test says so.
  printf '#!/bin/bash\n[[ $* == *--chroot* && -e $SCRATCH/chroot ]]\n' >"$SCRATCH/bin/systemd-detect-virt"
  chmod +x "$SCRATCH/bin/systemd-detect-virt"
  cat >"$SCRATCH/bin/systemd-run" <<STUB
#!/bin/bash
echo "systemd-run \$*" >>"\$SCRATCH/calls"
# A run that keeps moving would never end.
(( \$(grep -c '^systemd-run' "\$SCRATCH/calls") <= 4 )) || exit 99
[[ \${*: -1} != true ]] || exit ${1:-0}
[[ ! -e \$SCRATCH/no-scope ]] || { echo 'Failed to start transient scope unit: Access denied' >&2; exit 1; }
[[ -e \$SCRATCH/stays ]] || echo '0::/system.slice/run-r1.scope' >"\$NOVA_PROC_CGROUP"
while [[ \$1 != -- ]]; do shift; done
shift
exec "\$@"
STUB
  chmod +x "$SCRATCH/bin/systemd-run"
}

# Its mark goes in /run: an ordinary account is told this is root's, as
# without it, before it writes any.
@test "--in-scope as an ordinary account is refused as root's, before its mark is written" {
  prepare_update
  run env -u NOVA_ROOT PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --in-scope --tag v1.1.0 \
    --version 1.1.0 --arch-date 2026/10/19 --nova-repo https://example.org/repo --noconfirm
  [ "$status" -ne 0 ]
  [[ $output == *"this helper must run as root; use 'nova update'"* ]]
  [[ $output != *"/run/nova-update-scope"* ]]
}

@test "the update moves out of the user's services into a scope of the system's before anything changes" {
  prepare_update
  in_users_services
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  # Once, and first: the probe, then the run itself, in the system's slice,
  # its arguments whole and unexpanded.
  [ "$(sed -n 1p "$SCRATCH/calls")" = 'systemd-run --scope --quiet --collect --expand-environment=no --slice=system.slice -- true' ]
  [ "$(sed -n 2p "$SCRATCH/calls")" = "systemd-run --scope --quiet --collect --expand-environment=no --slice=system.slice --description=Nova update -- $SCRATCH/lib/nova-update-apply --in-scope --tag v1.1.0 --version 1.1.0 --arch-date 2026/10/19 --nova-repo https://example.org/repo --noconfirm" ]
  [ "$(grep -c '^systemd-run' "$SCRATCH/calls")" -eq 2 ]
  [ "$(sed -n 3p "$SCRATCH/calls")" = 'pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring' ]
  # The run's own status is this one's; the mark that it started is gone.
  printf '#!/bin/bash\necho "pacman $*" >>"$SCRATCH/calls"\n[[ $1 != -Su* ]]\n' >"$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 1 ]
  fails ls "$NOVA_ROOT"/run/nova-update-scope.*
}

@test "a run in the scope moves no further, whatever its cgroup says, and a bad argument goes nowhere" {
  prepare_update
  in_users_services
  : >"$SCRATCH/stays"
  run run_update
  [ "$status" -eq 0 ]
  [ "$(grep -c '^systemd-run' "$SCRATCH/calls")" -eq 2 ]
  rm "$SCRATCH/calls"
  run run_update --tag 'v$HOME'
  [ "$status" -eq 1 ]
  [[ $output == *"bad --tag"* ]]
  [ ! -e "$SCRATCH/calls" ]
}

@test "where systemd makes no scope for the run, the update goes on where it is" {
  prepare_update
  in_users_services
  : >"$SCRATCH/no-scope"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"could not move out of this session's services: a logout before the update ends would stop it"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  [ "$(grep -c '^systemd-run' "$SCRATCH/calls")" -eq 2 ]
}

@test "a repair and the apps alone move out of the user's services too, and the boot check stays" {
  prepare_update
  lists_read
  in_users_services
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --repair --noconfirm
  [ "$status" -eq 0 ]
  grep -q '^systemd-run --scope --quiet --collect --expand-environment=no --slice=system.slice --description=Nova update -- .*nova-update-apply --in-scope --repair --noconfirm$' "$SCRATCH/calls"
  rm "$SCRATCH/calls"
  in_users_services
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  grep -q "^systemd-run .* -- .*nova-update-apply --in-scope --packages-only --package $chrome\$" "$SCRATCH/calls"
  grep -q '^pacman -U --needed --noconfirm ' "$SCRATCH/calls"
  rm "$SCRATCH/calls"
  in_users_services
  PATH="$SCRATCH/bin:$PATH" run check_boot_alone 0
  [ "$status" -eq 0 ]
  fails grep -q '^systemd-run' "$SCRATCH/calls"
}

@test "where systemd makes no scope, the update goes on where it is, and says what that risks" {
  prepare_update
  in_users_services 1
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"could not move out of this session's services: a logout before the update ends would stop it"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  [ "$(grep -c '^systemd-run' "$SCRATCH/calls")" -eq 1 ]
}

@test "where no systemd runs, it stays where it is and says nothing of it" {
  prepare_update
  in_users_services
  rm -r "$NOVA_ROOT/run/systemd"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output != *"could not move out"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  fails grep -q '^systemd-run' "$SCRATCH/calls"
}

# The installer's apps step: in a chroot of the new system, as the new
# account. arch-chroot's /run is the live system's, where systemd runs, and its
# cgroup the live session's: only systemd-detect-virt --chroot tells.
@test "in the installer's chroot, /run/systemd there as arch-chroot leaves it, it stays where it is and says nothing" {
  prepare_update
  in_users_services
  touch "$SCRATCH/chroot"
  [ -d "$NOVA_ROOT/run/systemd/system" ]
  run run_update
  [ "$status" -eq 0 ]
  [[ $output != *"could not move out"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  fails grep -q '^systemd-run' "$SCRATCH/calls"
}

@test "already in the system's own services, it stays where it is" {
  prepare_update
  in_users_services
  echo '0::/system.slice/sshd.service' >"$NOVA_PROC_CGROUP"
  run run_update
  [ "$status" -eq 0 ]
  fails grep -q '^systemd-run' "$SCRATCH/calls"
}

# A package in pacman's own folder of what is installed, whole: its desc and
# files lists written.
installed() { # folder...
  local folder
  for folder in "$@"; do
    put "$NOVA_ROOT/var/lib/pacman/local/$folder/desc" "${folder%-*-*}"
    put "$NOVA_ROOT/var/lib/pacman/local/$folder/files" '%FILES%'
  done
}

# pacman's own folder of what is installed, with bash and glibc at the old
# release's versions.
installed_old() {
  installed bash-5.3-1 glibc-2.42-1
  put "$MIRRORLIST" 'old mirror'
  put "$REPOFILE" 'old repo'
  put "$SYNC_DIR/core.db" 'old core'
}

# pacman's -Su putting bash 5.4 in, as its transaction does, a minute after
# the update began, and ending with the status given. -Qu says glibc is still
# behind when told to.
pacman_puts_bash() { # status of -Su
  alpm_prepare
  cat >"$SCRATCH/bin/pacman" <<STUB
#!/bin/bash
echo "pacman \$*" >>"\$SCRATCH/calls"
case \$1 in
  -Sl | -Sg* | -Si*) ;;
  -S*) source "\$SCRATCH/prepare" ;;
esac
case \$1 in
  -Su*)
    local=\$NOVA_ROOT/var/lib/pacman/local
    [[ ! -d \$local/bash-5.3-1 ]] || mv "\$local/bash-5.3-1" "\$local/bash-5.4-1"
    touch -d "@\$((\$(date +%s) + 60))" "\$local/bash-5.4-1/desc"
    exit $1
    ;;
  -Qu) [[ ! -e \$SCRATCH/behind ]] || echo 'glibc 2.42-1 -> 2.43-1' ;;
  -Sl) source "\$SCRATCH/lists" ;;
esac
exit 0
STUB
  lists_stub
}

# libalpm's prepare and its check of the files, sourced by a pacman stub with
# pacman's arguments, as the host's libalpm 7.1 behaves on a scratch database
# with folders cut short (no desc, or no files list) or taken out, half of
# their files on the disk:
# - a package named whose folder is cut short fails the transaction whole
#   ("invalid or corrupted package": _alpm_sync_prepare first copies the
#   package installed with all of its metadata); with --needed, one at the
#   lists' version is skipped instead, nothing to do for it;
# - so does -Su that moves such a folder on (the lists have another
#   version); one at the lists' version it leaves;
# - a package that is not installed and goes in, named or pulled in by one
#   named ("name dependency" lines of $SCRATCH/depends), conflicts with the
#   files of it on the disk ("name path" lines of $SCRATCH/unpacked, the path
#   as pacman's --overwrite takes it) that no --overwrite matches ("exists in
#   filesystem"); -Sw writes none, and checks none. pacman itself splits an
#   --overwrite at its commas, into a pattern each.
# The lists' versions are those of the -Sl stub ($SCRATCH/lists).
alpm_prepare() {
  cat >"$SCRATCH/prepare" <<'STUB'
prep_args=("$@") prep_targets=() prep_overwrites=() prep_needed=0 prep_i=1
prep_op=${prep_args[0]}
while (( prep_i < ${#prep_args[@]} )); do
  case ${prep_args[prep_i]} in
    --needed) prep_needed=1 ;;
    # pacman splits each at its commas: patterns, a comma between two.
    --overwrite) prep_i=$((prep_i + 1)); IFS=, read -ra prep_parts <<<"${prep_args[prep_i]}"; prep_overwrites+=("${prep_parts[@]}") ;;
    --noconfirm | --) ;;
    *) prep_targets+=("${prep_args[prep_i]}") ;;
  esac
  prep_i=$((prep_i + 1))
done
prep_listed=$( [[ ! -r $SCRATCH/lists ]] || source "$SCRATCH/lists")
prep_version() { awk -v n="$1" '$2 == n { print $3; exit }' <<<"$prep_listed"; }
prep_named() { local t; for t in "${prep_targets[@]}"; do [[ $t == "$1" ]] && return 0; done; return 1; }
prep_local=$NOVA_ROOT/var/lib/pacman/local
for prep_dir in "$prep_local"/*/; do
  [[ -d $prep_dir && ! ( -e ${prep_dir}desc && -e ${prep_dir}files ) ]] || continue
  prep_dir=${prep_dir%/}; prep_dir=${prep_dir##*/}
  prep_name=${prep_dir%-*-*}
  prep_listed_version=$(prep_version "$prep_name")
  prep_same=0
  [[ $prep_listed_version != "${prep_dir#"$prep_name"-}" ]] || prep_same=1
  if { prep_named "$prep_name" && (( ! (prep_needed && prep_same) )); } ||
    { [[ $prep_op == -S*u* && -n $prep_listed_version ]] && (( ! prep_same )); }; then
    echo "error: could not open file $prep_local/$prep_dir/desc: No such file or directory" >&2
    echo "error: failed to prepare transaction (invalid or corrupted package)" >&2
    exit 1
  fi
done
if [[ $prep_op != -S*w* && -r $SCRATCH/unpacked ]]; then
  while read -r prep_name prep_path; do
    # Installed: a folder of this name exactly, as name-version-release
    # (pacman-mirrorlist's is not pacman's).
    prep_has=0
    for prep_d in "$prep_local/$prep_name"-*-*/; do
      prep_d=${prep_d%/}; prep_d=${prep_d##*/}
      [[ -d $prep_local/$prep_d && ${prep_d%-*-*} == "$prep_name" ]] && prep_has=1
    done
    (( prep_has )) && continue
    prep_in=0
    prep_named "$prep_name" && prep_in=1
    for prep_t in "${prep_targets[@]}"; do
      [[ ! -r $SCRATCH/depends ]] || ! grep -qx "$prep_t $prep_name" "$SCRATCH/depends" || prep_in=1
    done
    (( prep_in )) || continue
    prep_covered=0
    for prep_o in "${prep_overwrites[@]}"; do
      # shellcheck disable=SC2053 # a pattern, as pacman matches --overwrite
      [[ $prep_path == $prep_o ]] && prep_covered=1
    done
    if (( ! prep_covered )); then
      echo "error: failed to commit transaction (conflicting files)" >&2
      echo "$prep_name: /$prep_path exists in filesystem" >&2
      exit 1
    fi
  done <"$SCRATCH/unpacked"
fi
STUB
}

# Every pacman this runs is out of the terminal's session: a transaction
# (transaction, detached), a query whose answer the update goes by
# (ask_pacman) or another (apart). Not one in a message or a comment.
@test "every pacman the update runs is out of the terminal's session" {
  local scan='
    /^[[:space:]]*#/ { next }
    {
      line = $0
      while (match(line, /(^|[^A-Za-z0-9_.\/-])pacman[[:space:]]+-[A-Za-z]/)) {
        before = substr(line, 1, RSTART)
        rest = substr(line, RSTART)
        q = before; n = gsub(/"/, "", q); r = before; m = gsub(/\047/, "", r)
        if (n % 2 == 0 && m % 2 == 0 && before !~ /(apart|stdbuf -oL|transaction[^|;&]*)[[:space:]]*[^[:space:]]*$/)
          printf "%d: %s\n", NR, $0
        line = substr(rest, RLENGTH + 1)
      }
    }'
  run awk "$scan" "$REPO_ROOT/src/cli/bin/nova-update-apply"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # One run bare, in code, is found; in a message or a comment it is not.
  printf '%s\n' '  x=$(LC_ALL=C pacman -Sl 2>/dev/null || true)' '  warn "try sudo pacman -Su"' '  # pacman -Qu says 1' \
    '  y=$(apart pacman -Qlpq -- "$f")' '  transaction "${env_skip[@]}" pacman -Su' >"$SCRATCH/sample"
  run awk "$scan" "$SCRATCH/sample"
  [ "$output" = '1:   x=$(LC_ALL=C pacman -Sl 2>/dev/null || true)' ]
}

# The stub, against what the host's libalpm did with the same folders on a
# scratch database (a ctypes probe, as an ordinary user): archlinux-keyring
# 2-1 in the lists, depending on pacman.
@test "the libalpm stub refuses what libalpm refuses, and only that" {
  alpm_prepare
  lists_stub
  echo 'core archlinux-keyring 2-1' >"$SCRATCH/more-lists"
  echo 'archlinux-keyring pacman' >"$SCRATCH/depends"
  printf '%s\n' 'archlinux-keyring usr/share/kr/a.gpg' 'pacman usr/bin/pacman' >"$SCRATCH/unpacked"
  local db=$NOVA_ROOT/var/lib/pacman/local
  installed pacman-2-1
  prep() { run bash -c 'source "$SCRATCH/prepare"' _ "$@"; }
  # Taken out, its files half there: they conflict, unless overwritten.
  prep -S --needed --noconfirm archlinux-keyring
  [ "$status" -eq 1 ]
  [[ $output == *"archlinux-keyring: /usr/share/kr/a.gpg exists in filesystem"* ]]
  prep -S --needed --noconfirm --overwrite 'usr/share/kr/*' -- archlinux-keyring
  [ "$status" -eq 0 ]
  # A comma splits a pattern, as pacman's own option parsing does.
  prep -S --needed --noconfirm --overwrite 'usr/share/kr/a.gpg,x' -- archlinux-keyring
  [ "$status" -eq 0 ]
  prep -S --needed --noconfirm --overwrite 'usr/share/kr/a.g,pg' -- archlinux-keyring
  [ "$status" -eq 1 ]
  # Cut short at the lists' version: skipped with --needed, refused named
  # without it, and by -Sw; left by -Su.
  mkdir -p "$db/archlinux-keyring-2-1"
  prep -S --needed --noconfirm archlinux-keyring
  [ "$status" -eq 0 ]
  prep -Su --noconfirm -- archlinux-keyring
  [ "$status" -eq 1 ]
  [[ $output == *"(invalid or corrupted package)"* ]]
  prep -Sw --noconfirm -- archlinux-keyring
  [ "$status" -eq 1 ]
  prep -Su --noconfirm
  [ "$status" -eq 0 ]
  # Cut short at an older version: -Su refuses to move it on.
  mv "$db/archlinux-keyring-2-1" "$db/archlinux-keyring-1-1"
  prep -Su --noconfirm
  [ "$status" -eq 1 ]
  [[ $output == *"(invalid or corrupted package)"* ]]
  # pacman cut short, its folder in place: it is there for the keyring that
  # depends on it. Taken out, the keyring pulls it in, over its files.
  rm -r "$db/archlinux-keyring-1-1" "$db/pacman-2-1"
  installed archlinux-keyring-1-1
  mkdir -p "$db/pacman-2-1"
  prep -S --needed --noconfirm archlinux-keyring
  [ "$status" -eq 0 ]
  rm -r "$db/pacman-2-1"
  prep -S --needed --noconfirm archlinux-keyring
  [ "$status" -eq 1 ]
  [[ $output == *"pacman: /usr/bin/pacman exists in filesystem"* ]]
  # A folder whose name only begins as pacman's is another package's.
  installed pacman-mirrorlist-20261101-1
  prep -S --needed --noconfirm archlinux-keyring
  [ "$status" -eq 1 ]
  [[ $output == *"pacman: /usr/bin/pacman exists in filesystem"* ]]
  # The stub pacman checks a transaction only: -Si, -Sl and -Sg are
  # queries, with none to check, whatever is on the disk.
  mkdir -p "$SCRATCH/bin"
  pacman_puts_bash 0
  local query
  for query in -Si -Sl -Sgq; do
    run bash "$SCRATCH/bin/pacman" "$query" -- pacman
    [ "$status" -eq 0 ]
    [[ $output != *"exists in filesystem"* ]]
  done
}

# pacman -Sl in that stub: the release's bash and glibc, marked as pacman
# marks them against the folders installed (by a folder's name, desc or
# not, as libalpm takes a folder cut short), and the lines of more-lists.
lists_stub() {
  cat >"$SCRATCH/lists" <<'STUB'
for name in bash glibc; do
  case $name in bash) version=5.4-1 ;; glibc) version=2.42-1 ;; esac
  mark=''
  for dir in "$NOVA_ROOT/var/lib/pacman/local/$name"-*-*/; do
    [[ -d $dir ]] || continue
    dir=${dir%/}
    dir=${dir##*/}
    [[ ${dir%-*-*} == "$name" ]] || continue
    if [[ $dir == "$name-$version" ]]; then mark=' [installed]'; else mark=" [installed: ${dir#"$name"-}]"; fi
  done
  echo "core $name $version$mark"
done
[[ ! -r $SCRATCH/more-lists ]] || cat "$SCRATCH/more-lists"
STUB
}

@test "a pacman that fails before it changes a package puts the previous files back" {
  prepare_update
  installed_old
  printf '#!/bin/bash\necho "pacman $*" >>"$SCRATCH/calls"\n[[ $1 != -Su* ]]\n' >"$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman could not install v1.1.0, and none of it went in"* ]]
  [ "$(cat "$MIRRORLIST")" = 'old mirror' ]
  [ "$(cat "$REPOFILE")" = 'old repo' ]
  [ ! -e "$REPOFILE.nova-prev" ] && [ ! -e "$REPOFILE.nova-began" ]
}

# A package that would not unpack (the disk, a damaged file): pacman stops
# with the packages before it in, and none of its hooks run.
@test "a pacman that fails partway leaves the update unfinished, not the old lists over new packages" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman stopped with only part of v1.1.0 in: do not restart, and update again to finish it"* ]]
  [[ $output == *"snapshot 7 is the state before this update"* ]]
  [[ $output != *"Nova is now on"* ]]
  # The release's lists stay, beside the copies an update that did not finish
  # keeps: nova update --check says it, and the next nova update finishes it.
  grep -q 2026/10/19 "$MIRRORLIST"
  [ "$(cat "$MIRRORLIST.nova-prev")" = 'old mirror' ]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
  [ -d "$SYNC_DIR.nova-prev" ]
  [ -e "$REPOFILE.nova-began" ]
  fails grep -q -- '-Rns\|limine-update' "$SCRATCH/calls"
}

@test "a pacman Ctrl+C stopped partway, which exits 0, has not put the release in either" {
  prepare_update
  installed_old
  pacman_puts_bash 0
  : >"$SCRATCH/behind"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman ended with packages still to update: glibc"* ]]
  [[ $output == *"do not restart, and update again to finish it"* ]]
  [[ $output != *"Nova is now on"* ]]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
}

# The restart after a power cut, before the network is back: the try that
# finishes the update cannot read the package lists. The copies are of what
# was there before the first try, whose packages may be half in.
@test "a try at an unfinished update that fails before pacman changes anything leaves it unfinished" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  printf '#!/bin/bash\necho "pacman $*" >>"$SCRATCH/calls"\nexit 1\n' >"$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman could not finish the update to v1.1.0, which stays unfinished: what pacman said is why. Do not restart yet, and update again once that is fixed"* ]]
  grep -q 2026/10/19 "$MIRRORLIST"
  [ "$(cat "$MIRRORLIST.nova-prev")" = 'old mirror' ]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
  [ -e "$REPOFILE.nova-began" ]
  # A pin that cannot be written in such a try puts back nothing either.
  cat >"$SCRATCH/bin/mv" <<'STUB'
#!/bin/bash
[[ ${3:-} != "$NOVA_ROOT/etc/pacman.d/nova-repo" || ${2:-} == *.nova-prev ]] || { echo 'mv: No space left on device' >&2; exit 1; }
exec /usr/bin/mv "$@"
STUB
  chmod +x "$SCRATCH/bin/mv"
  run run_update
  [ "$status" -ne 0 ]
  [ "$(cat "$MIRRORLIST.nova-prev")" = 'old mirror' ]
  grep -q 2026/10/19 "$MIRRORLIST"
}

# A cut in the middle of a kernel's update starts the old kernel, whose
# modules pacman took away, the network's among them: the next try cannot
# read the package lists, which an earlier try at the release read whole,
# nor download what it downloaded.
@test "a try at an unfinished update with no network goes on from the lists and packages an earlier try read" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  grep -qx '# lists: v1.1.0 2026/10/19 https://example.org/repo' "$REPOFILE.nova-began"
  pacman_puts_bash 0
  sed -i '1a [[ $1 != -Syy ]] || { echo "error: failed retrieving file core.db from archive.archlinux.org" >&2; exit 1; }' "$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"could not read the package lists again (no network?); going on with the ones an earlier try at v1.1.0 read"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

# A try whose lists an earlier one read goes on without reading them again,
# where pacman cannot: not where Ctrl+C is why.
@test "Ctrl+C as a try at an unfinished update reads the lists stops it there, and says so" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  grep -qx '# lists: v1.1.0 2026/10/19 https://example.org/repo' "$REPOFILE.nova-began"
  pacman_puts_bash 0
  # pacman reading the lists until Ctrl+C, which ends it as pacman ends then.
  sed -i '1a [[ $1 != -Syy ]] || { trap "exit 130" INT; echo reading >"$SCRATCH/reading"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/reading" reading
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  grep -q "the update to v1.1.0 was stopped (Ctrl+C), and stays unfinished: update again to finish it" "$SCRATCH/out"
  fails grep -q "going on with the ones an earlier try" "$SCRATCH/out"
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
}

# pacman ends a transaction Ctrl+C stopped after the package it is at, and
# exits 0: the update ends there all the same, before -Su.
@test "Ctrl+C in the keyrings' transaction stops the update there, though pacman says it went well" {
  prepare_update
  installed_old
  pacman_puts_bash 0
  sed -i '1a [[ $1 != -Syy ]] || { trap "exit 0" INT; echo reading >"$SCRATCH/reading"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  update_in_terminal
  until_line "$SCRATCH/reading" reading
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  grep -q "the update to v1.1.0 was stopped (Ctrl+C) before pacman changed anything. Nothing was changed." "$SCRATCH/out"
  [ "$(cat "$REPOFILE")" = 'old repo' ]
}

@test "with no network, a try at another release, or one whose lists were never read whole, changes nothing" {
  prepare_update
  installed_old
  # The first try's lists not read whole: it stops there.
  printf '#!/bin/bash\necho "pacman $*" >>"$SCRATCH/calls"\n[[ $1 != -Syy ]]\n' >"$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"none of it went in"* ]]
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  sed -i '1a [[ $1 != -Syy ]] || exit 1' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --tag v1.2.0 --version 1.2.0 \
    --arch-date 2026/11/19 --nova-repo https://example.org/repo --noconfirm
  [ "$status" -eq 1 ]
  [[ $output == *"pacman could not finish the update to v1.2.0, which stays unfinished"* ]]
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  # Nor does the record say the lists are any release's now.
  fails grep -q '^# lists:' "$REPOFILE.nova-began"
}

@test "the next try puts in again what the stopped one put in, so that pacman's hooks run for it" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  # A package of the stopped try that the lists no longer have is not named.
  installed gone-1-1
  touch -d "@$(($(date +%s) + 60))" "$NOVA_ROOT/var/lib/pacman/local/gone-1-1/desc"
  rm "$SCRATCH/calls"
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"Putting in again what a try that stopped had put in, so that pacman finishes it: bash"* ]]
  grep -qx 'pacman -Su --noconfirm -- bash' "$SCRATCH/calls"
  [[ $output == *"Nova is now on v1.1.0."* ]]
  [ ! -e "$REPOFILE.nova-prev" ]
  [ ! -e "$REPOFILE.nova-began" ]
  # Finished, the next update, some time later, is a first try again:
  # nothing put in again.
  touch -d @1000000000 "$NOVA_ROOT"/var/lib/pacman/local/*/desc
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm' "$SCRATCH/calls"
}

# pacman's -Su putting bash 5.4 in and writing its log as pacman does, its
# transaction ending as told: completed, or interrupted (Ctrl+C or a hangup,
# after the package it was at), pacman exiting 0 either way.
pacman_logs() { # how the transaction ends
  cat >"$SCRATCH/bin/pacman" <<STUB
#!/bin/bash
echo "pacman \$*" >>"\$SCRATCH/calls"
case \$1 in
  -Su*)
    local=\$NOVA_ROOT/var/lib/pacman/local
    [[ ! -d \$local/bash-5.3-1 ]] || mv "\$local/bash-5.3-1" "\$local/bash-5.4-1"
    mkdir -p "\$NOVA_ROOT/var/log"
    printf '[2026-11-30T10:00:00+0100] [ALPM] %s\n' 'transaction started' 'upgraded bash (5.3-1 -> 5.4-1)' 'transaction $1' >>"\$NOVA_ROOT/var/log/pacman.log"
    ;;
  -Sl) source "\$SCRATCH/lists" ;;
esac
exit 0
STUB
  lists_stub
}

@test "Ctrl+C at the last package, nothing left behind the lists: pacman's log says it stopped, and so does the update" {
  prepare_update
  installed_old
  # An earlier transaction's end is not this one's.
  put "$NOVA_ROOT/var/log/pacman.log" '[2026-11-29T09:00:00+0100] [ALPM] transaction interrupted
'
  pacman_logs interrupted
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman's log says its transaction stopped before its end"* ]]
  [[ $output == *"do not restart, and update again to finish it"* ]]
  [[ $output != *"Nova is now on"* ]]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
  pacman_logs completed
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

@test "a move back stopped partway, with nothing older than the lists, is not called done" {
  prepare_update
  installed bash-5.4-1
  installed glibc-2.43-1
  put "$MIRRORLIST" 'new mirror'
  put "$REPOFILE" 'new repo'
  # bash went down, glibc not yet; pacman wrote nothing in its log.
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
echo "pacman $*" >>"$SCRATCH/calls"
local=$NOVA_ROOT/var/lib/pacman/local
case $1 in
  -Suu*) mv "$local/bash-5.4-1" "$local/bash-5.3-1" ;;
  -Sl) printf '%s\n' 'core glibc 2.42-1 [installed: 2.43-1]' 'core bash 5.3-1 [installed]' 'extra glibc 2.43-1 [installed]' ;;
esac
exit 0
STUB
  run run_update --allow-downgrade
  [ "$status" -eq 1 ]
  [[ $output == *"pacman ended with packages still to update: glibc"* ]]
  [[ $output != *"Nova is now on"* ]]
  [ "$(cat "$REPOFILE.nova-prev")" = 'new repo' ]
  # One IgnorePkg holds back is the owner's to keep.
  printf '#!/bin/bash\ncase $1 in IgnorePkg) echo "gli*" ;; --repo-list) printf "%%s\\n" core extra ;; esac\n' >"$SCRATCH/bin/pacman-conf"
  mv "$NOVA_ROOT/var/lib/pacman/local/bash-5.3-1" "$NOVA_ROOT/var/lib/pacman/local/bash-5.4-1"
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [[ $output == *"Nova is now on v1.1.0."* ]]
}

# What an update whose packages were all in, and whose boot entries did not
# check out, leaves: the copies, and the mark that only the boot check held
# it up.
boot_unchecked() {
  put "$MIRRORLIST.nova-prev" 'older mirror'
  put "$REPOFILE.nova-prev" 'older repo'
  : >"$REPOFILE.nova-boot-unchecked"
}

@test "put in again: only what the lists have at the version installed, never what IgnorePkg holds" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  # Since, by hand: a zsh newer than the lists, which named would go down,
  # and two that IgnorePkg holds, by name and by pattern.
  installed zsh-5.10-1
  installed mesa-26.0-1
  installed linux-nova-7.3-1
  printf '%s\n' 'extra zsh 5.9-1 [installed: 5.10-1]' 'extra mesa 26.0-1 [installed]' 'core linux-nova 7.3-1 [installed]' >"$SCRATCH/more-lists"
  printf '#!/bin/bash\ncase $1 in IgnorePkg) printf "%%s\\n" mesa "linux-*" ;; --repo-list) printf "%%s\\n" core extra ;; esac\n' >"$SCRATCH/bin/pacman-conf"
  rm "$SCRATCH/calls"
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"so that pacman finishes it: bash"$'\n'* ]]
  grep -qx 'pacman -Su --noconfirm -- bash' "$SCRATCH/calls"
}

# The power went as pacman unpacked glibc 2.43: its folder there, no desc or
# files list yet, half of its files on the disk.
@test "the package pacman was unpacking when the power went goes in again whole, over its own files" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/glibc-2.43-1"
  : >"$NOVA_ROOT/var/lib/pacman/local/glibc-2.43-1/mtree"
  put "$NOVA_ROOT/var/cache/pacman/pkg/glibc-2.43-1-x86_64.pkg.tar.zst"
  put "$NOVA_ROOT/var/cache/pacman/pkg/glibc-2.43-1-x86_64.pkg.tar.zst.sig"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) |  -Qlpq) [[ $3 == */glibc-2.43-1-x86_64.pkg.tar.zst ]] \&\& printf "%s\\n" /usr/ /usr/lib/ /usr/lib/libc.so.6 "/usr/share/i18n/locales/[x]" ;;\n&|' "$SCRATCH/bin/pacman"
  # The release's glibc is the one it was unpacking.
  sed -i 's/glibc) version=2.42-1/glibc) version=2.43-1/' "$SCRATCH/lists"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"pacman was putting in glibc-2.43-1 when the update stopped: it goes in again whole, over the files it had unpacked"* ]]
  grep -qx 'pacman -Su --noconfirm --overwrite usr/lib/libc.so.6 --overwrite usr/share/i18n/locales/\\\[x\\\] -- bash glibc' "$SCRATCH/calls"
  # Its folder, with which libalpm refuses the transaction, gone before it.
  [ ! -e "$NOVA_ROOT/var/lib/pacman/local/glibc-2.43-1" ]
}

# Named, pacman puts a package in explicitly. glibc went in as a dependency,
# and openssl-3 is one the release brings: cut short, both are marked
# dependencies again once in, as pacman had them. nano, which was explicit,
# stays so.
@test "a package cut short goes in again as the dependency it was, or the release brings it as" {
  prepare_update
  installed_old
  installed nano-8.0-1
  printf '%%NAME%%\nglibc\n\n%%VERSION%%\n2.42-1\n\n%%REASON%%\n1\n\n' >"$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1/desc"
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  grep -qx '# explicit: bash linux-nova nano' "$REPOFILE.nova-began"
  local db=$NOVA_ROOT/var/lib/pacman/local cache=$NOVA_ROOT/var/cache/pacman/pkg
  rm -r "$db/glibc-2.42-1" "$db/nano-8.0-1"
  mkdir -p "$db/glibc-2.43-1" "$db/nano-8.1-1" "$db/openssl-3-3.5.0-1"
  put "$cache/glibc-2.43-1-x86_64.pkg.tar.zst"
  put "$cache/nano-8.1-1-x86_64.pkg.tar.zst"
  put "$cache/openssl-3-3.5.0-1-x86_64.pkg.tar.zst"
  printf '%s\n' 'extra nano 8.1-1' 'core openssl-3 3.5.0-1' >"$SCRATCH/more-lists"
  pacman_puts_bash 0
  sed -i 's/glibc) version=2.42-1/glibc) version=2.43-1/' "$SCRATCH/lists"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm -- bash glibc nano openssl-3' "$SCRATCH/calls"
  # After the transaction, never with --asdeps on it.
  [ "$(grep -e '^pacman -Su' -e '^pacman -D' "$SCRATCH/calls")" = "pacman -Su --noconfirm -- bash glibc nano openssl-3
pacman -D --noconfirm --asdeps -- glibc openssl-3" ]
}

# glibc has usr/share/i18n/charmaps/ISO_8859-1,GL.gz, linux-firmware-broadcom
# and alsa-ucm-conf more such: pacman splits an --overwrite at its commas,
# and has no escape for one, so the pattern has any character there.
@test "a file of a package cut short whose name has a comma is overwritten all the same" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/glibc-2.43-1"
  put "$NOVA_ROOT/var/cache/pacman/pkg/glibc-2.43-1-x86_64.pkg.tar.zst"
  printf '%s\n' 'glibc usr/lib/libc.so.6' 'glibc usr/share/i18n/charmaps/ISO_8859-1,GL.gz' >"$SCRATCH/unpacked"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) |  -Qlpq) [[ $3 == */glibc-2.43-1-x86_64.pkg.tar.zst ]] \&\& printf "%s\\n" /usr/ /usr/lib/libc.so.6 /usr/share/i18n/charmaps/ISO_8859-1,GL.gz ;;\n&|' "$SCRATCH/bin/pacman"
  sed -i 's/glibc) version=2.42-1/glibc) version=2.43-1/' "$SCRATCH/lists"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  grep -qxF 'pacman -Su --noconfirm --overwrite usr/lib/libc.so.6 --overwrite usr/share/i18n/charmaps/ISO_8859-1?GL.gz -- bash glibc' "$SCRATCH/calls"
}

# The folder taken out, a try that stops before glibc is in: the record keeps
# its name for the next, which finds no folder of it.
@test "a package cut short is put in by a later try too, when the try that took its folder out stopped first" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1"
  put "$NOVA_ROOT/var/cache/pacman/pkg/glibc-2.42-1-x86_64.pkg.tar.zst"
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  [ ! -e "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1" ]
  grep -qx '# cut: glibc' "$REPOFILE.nova-began"
  rm "$SCRATCH/calls"
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm -- bash glibc' "$SCRATCH/calls"
  # In, the record has nothing of it to put in again.
  fails grep -q '^# cut:' "$REPOFILE.nova-began"
}

# The power went as pacman unpacked archlinux-keyring, in the keyrings'
# transaction of a try whose lists were never read whole: the lists alone
# first, then the keyring again over what it had unpacked, its folder out of
# the way, which libalpm refuses, and with its --overwrite, without which
# pacman refuses its files ("exists in filesystem"), every try alike.
@test "a keyring pacman was unpacking goes in again whole before the rest, the lists read alone first" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  sed -i '/^# lists:/d' "$REPOFILE.nova-began"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/archlinux-keyring-20261101-1"
  echo 'archlinux-keyring usr/share/pacman/keyrings/archlinux.gpg' >"$SCRATCH/unpacked"
  echo 'core archlinux-keyring 20261101-1' >"$SCRATCH/more-lists"
  put "$NOVA_ROOT/var/cache/pacman/pkg/archlinux-keyring-20261101-1-any.pkg.tar.zst"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) |  -Qlpq) [[ $3 == */archlinux-keyring-20261101-1-any.pkg.tar.zst ]] \&\& printf "%s\\n" /usr/ /usr/share/pacman/keyrings/archlinux.gpg ;;\n&|' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  [ "$(grep -e '^pacman -Syy' -e '^pacman -S ' -e '^pacman -Su' "$SCRATCH/calls")" = "pacman -Syy --noconfirm
pacman -S --needed --noconfirm --overwrite usr/share/pacman/keyrings/archlinux.gpg -- archlinux-keyring nova-keyring
pacman -Su --noconfirm -- bash" ]
  [ ! -e "$NOVA_ROOT/var/lib/pacman/local/archlinux-keyring-20261101-1" ]
  fails grep -q '^# cut:' "$REPOFILE.nova-began"
}

# The keyring cut short was a dependency: marked one again before -Su, where
# Ctrl+C stops the update as in any of its transactions.
@test "Ctrl+C as a keyring cut short is marked a dependency again stops the update before -Su" {
  prepare_update
  installed_old
  installed archlinux-keyring-20261001-1
  printf '%%NAME%%\narchlinux-keyring\n\n%%REASON%%\n1\n\n' >"$NOVA_ROOT/var/lib/pacman/local/archlinux-keyring-20261001-1/desc"
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/archlinux-keyring-20261001-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/archlinux-keyring-20261101-1"
  echo 'core archlinux-keyring 20261101-1' >"$SCRATCH/more-lists"
  put "$NOVA_ROOT/var/cache/pacman/pkg/archlinux-keyring-20261101-1-any.pkg.tar.zst"
  pacman_puts_bash 0
  sed -i '2a [[ $1 != -D ]] || { trap "exit 130" INT; echo marking >"$SCRATCH/marking"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/marking" marking
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  grep -qx 'pacman -D --noconfirm --asdeps -- archlinux-keyring' "$SCRATCH/calls"
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  grep -q "the update to v1.1.0 was stopped (Ctrl+C), and stays unfinished" "$SCRATCH/out"
}

# Try A cut pacman short, which was explicit; try B put its folder aside and
# stopped before -Su; try C is at a release whose keyring, newer, depends on
# pacman: the keyrings pull pacman in again, as a dependency, with its
# --overwrite, from the lists read alone first; -Su puts it in again, and
# it is explicit again after.
@test "a package an earlier try put aside, which the keyrings pull in, goes in with its --overwrite" {
  prepare_update
  installed_old
  installed archlinux-keyring-20261001-1 pacman-7.0.0-1
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  grep -q '^# explicit: .*\bpacman\b' "$REPOFILE.nova-began"
  rm -r "$NOVA_ROOT/var/lib/pacman/local/pacman-7.0.0-1"
  echo '# cut: pacman' >>"$REPOFILE.nova-began"
  sed -i '/^# lists:/d' "$REPOFILE.nova-began"
  echo 'pacman usr/bin/pacman' >"$SCRATCH/unpacked"
  echo 'archlinux-keyring pacman' >"$SCRATCH/depends"
  printf '%s\n' 'core archlinux-keyring 20261101-1' 'core pacman 7.1.0-1' >"$SCRATCH/more-lists"
  put "$NOVA_ROOT/var/cache/pacman/pkg/pacman-7.1.0-1-x86_64.pkg.tar.zst"
  pacman_puts_bash 0
  # The keyrings' transaction pulls pacman in, as libalpm does a dependency.
  sed -i 's|^  -Sl) |  -S) [[ " $* " != *" archlinux-keyring "* ]] \|\| { mkdir -p "$NOVA_ROOT/var/lib/pacman/local/pacman-7.1.0-1"; printf "%%REASON%%\\n1\\n" >"$NOVA_ROOT/var/lib/pacman/local/pacman-7.1.0-1/desc"; : >"$NOVA_ROOT/var/lib/pacman/local/pacman-7.1.0-1/files"; } ;;\n  -Qlpq) [[ $3 == */pacman-7.1.0-1-x86_64.pkg.tar.zst ]] \&\& printf "%s\\n" /usr/ /usr/bin/pacman ;;\n&|' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  [ "$(grep -e '^pacman -Syy' -e '^pacman -S ' -e '^pacman -Su' -e '^pacman -D' "$SCRATCH/calls")" = "pacman -Syy --noconfirm
pacman -S --needed --noconfirm --overwrite usr/bin/pacman -- archlinux-keyring nova-keyring
pacman -Su --noconfirm --overwrite usr/bin/pacman -- bash pacman
pacman -D --noconfirm --asexplicit -- pacman" ]
}

# The release replaces nano with nano-plus, and nano was explicit: libalpm
# gives a replacement the reason of what it replaces (sync.c), so nano-plus,
# cut short and named again, stays explicit.
@test "a package cut short that replaces an explicit one stays explicit" {
  prepare_update
  installed_old
  installed nano-8.0-1
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/nano-8.0-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/nano-plus-9.0-1"
  put "$NOVA_ROOT/var/cache/pacman/pkg/nano-plus-9.0-1-x86_64.pkg.tar.zst"
  echo 'extra nano-plus 9.0-1' >"$SCRATCH/more-lists"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) |  -Si) [[ $3 != nano-plus ]] \|\| printf "%s\\n" "Name            : nano-plus" "Replaces        : nano<9" "Depends On      : glibc" ;;\n&|' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm -- bash nano-plus' "$SCRATCH/calls"
  fails grep -q '^pacman -D' "$SCRATCH/calls"
}

# Ctrl+C as pacman says what nano-plus replaces, -Su done: no answer is
# taken for "nothing", which would mark it a dependency, and the update
# ends there, unfinished, as in any of its transactions.
@test "Ctrl+C as a package cut short is asked what it replaces keeps its reason, and stops the update" {
  prepare_update
  installed_old
  installed nano-8.0-1
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm -r "$NOVA_ROOT/var/lib/pacman/local/nano-8.0-1"
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/nano-plus-9.0-1"
  put "$NOVA_ROOT/var/cache/pacman/pkg/nano-plus-9.0-1-x86_64.pkg.tar.zst"
  echo 'extra nano-plus 9.0-1' >"$SCRATCH/more-lists"
  pacman_puts_bash 0
  sed -i '2a [[ $1 != -Si || $3 != nano-plus ]] || { trap "exit 130" INT; echo asking >"$SCRATCH/asking"; for _ in $(seq 50); do sleep 0.1; done; printf "%s\\n" "Name            : nano-plus" "Replaces        : nano<9"; exit 0; }' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/asking" asking
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  grep -qx 'pacman -Su --noconfirm -- bash nano-plus' "$SCRATCH/calls"
  fails grep -q '^pacman -D' "$SCRATCH/calls"
  grep -q 'stopped (Ctrl+C)' "$SCRATCH/out"
  [ -e "$REPOFILE.nova-began" ]
}

# pacman cut short in a try's -Su, and the keyrings depend on it: its
# folder, cut short, stands for it until -Su puts it in again. Taken out
# before them, pacman would put it in with the keyring, without --overwrite.
@test "pacman cut short stays out of the keyrings' way, and goes in again with -Su" {
  prepare_update
  installed_old
  installed archlinux-keyring-20261001-1
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  mkdir -p "$NOVA_ROOT/var/lib/pacman/local/pacman-7.1.0-1"
  echo 'pacman usr/bin/pacman' >"$SCRATCH/unpacked"
  echo 'archlinux-keyring pacman' >"$SCRATCH/depends"
  printf '%s\n' 'core archlinux-keyring 20261101-1' 'core pacman 7.1.0-1' >"$SCRATCH/more-lists"
  put "$NOVA_ROOT/var/cache/pacman/pkg/pacman-7.1.0-1-x86_64.pkg.tar.zst"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) |  -Qlpq) [[ $3 == */pacman-7.1.0-1-x86_64.pkg.tar.zst ]] \&\& printf "%s\\n" /usr/ /usr/bin/pacman ;;\n&|' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output != *"could not read the package lists again"* ]]
  grep -qx 'pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring' "$SCRATCH/calls"
  grep -qx 'pacman -Su --noconfirm --overwrite usr/bin/pacman -- bash pacman' "$SCRATCH/calls"
}

# A package cut short whose package is gone from the cache: pacman fetches
# it as any transaction runs, in a session of its own, and Ctrl+C there
# stops the update, which stays unfinished, before -Su.
@test "Ctrl+C while a package cut short is fetched again stops the update there" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1/desc"
  pacman_puts_bash 0
  sed -i '1a [[ $1 != -Sw ]] || { [[ $(ps -o sid= -p $$) -eq $$ ]] \&\& echo "pacman -Sw: a session of its own" >>"$SCRATCH/calls"; trap "exit 130" INT; echo fetching >"$SCRATCH/fetching"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/fetching" fetching
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  grep -qx 'pacman -Sw: a session of its own' "$SCRATCH/calls"
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  grep -q "the update to v1.1.0 was stopped (Ctrl+C), and stays unfinished: update again to finish it" "$SCRATCH/out"
}

# pacman puts its own handlers over an ignored SIGINT and SIGHUP: in the
# terminal's process group, a query (-Sl, -Qu) ended there with half an
# answer, read as the whole: the cut names dropped as "absent", or nothing
# behind, and the record cleared. Out of its session, as a transaction is.
@test "the lists read against a hangup are read whole, and the package cut short goes in" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1/desc"
  put "$NOVA_ROOT/var/cache/pacman/pkg/glibc-2.42-1-x86_64.pkg.tar.zst"
  pacman_puts_bash 0
  sed -i 's|^  -Sl) source|  -Sl) echo listing >"$SCRATCH/listing"; sleep 0.5; source|' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/listing" listing
  kill -HUP -- "-$update"
  wait "$update" || { cat "$SCRATCH/out" "$NOVA_ROOT/var/log/nova-update.log"; false; }
  grep -qx 'pacman -Su --noconfirm -- bash glibc' "$SCRATCH/calls"
}

@test "Ctrl+C while the lists are read against stops the update there, its record kept" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1/desc"
  pacman_puts_bash 0
  sed -i '1a [[ $1 != -Sl ]] || { trap "exit 130" INT; echo listing >"$SCRATCH/listing"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  rm "$SCRATCH/calls"
  update_in_terminal
  until_line "$SCRATCH/listing" listing
  kill -INT -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  fails grep -q '^pacman -Su' "$SCRATCH/calls"
  grep -q "the update to v1.1.0 was stopped (Ctrl+C), and stays unfinished: update again to finish it" "$SCRATCH/out"
  grep -qx '# cut: glibc' "$REPOFILE.nova-began"
}

@test "a hangup as pacman says what is behind leaves the answer whole, and the update unfinished" {
  prepare_update
  installed_old
  pacman_puts_bash 0
  touch "$SCRATCH/behind"
  sed -i 's|^  -Qu) |  -Qu) echo asking >"$SCRATCH/asking"; sleep 0.5; |' "$SCRATCH/bin/pacman"
  update_in_terminal
  until_line "$SCRATCH/asking" asking
  kill -HUP -- "-$update"
  local status=0
  wait "$update" || status=$?
  [ "$status" -eq 1 ]
  grep -q "pacman ended with packages still to update: glibc" "$NOVA_ROOT/var/log/nova-update.log"
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
}

@test "one whose package is gone from the cache is fetched again, and without it that is said" {
  prepare_update
  installed_old
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  rm "$NOVA_ROOT/var/lib/pacman/local/glibc-2.42-1/desc"
  rm "$SCRATCH/calls"
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Sw --noconfirm -- glibc' "$SCRATCH/calls"
  [[ $output == *"pacman was putting in glibc-2.42-1 when the update stopped, and its package is not here to say which of its files it had unpacked"* ]]
  grep -qx 'pacman -Su --noconfirm -- bash glibc' "$SCRATCH/calls"
}

@test "a try that finds the copies without a record makes one, and the next puts in again what it put in" {
  prepare_update
  installed_old
  boot_unchecked
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"pacman stopped with only part of v1.1.0 in"* ]]
  grep -qx 'glibc-2.42-1' "$REPOFILE.nova-began"
  grep -qx 'bash-5.3-1' "$REPOFILE.nova-began"
  # A list, not a time: a clock set back as the network came up makes what
  # the try put in look older than the try.
  touch -d @1000000000 "$NOVA_ROOT"/var/lib/pacman/local/*/desc
  rm "$SCRATCH/calls"
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm -- bash' "$SCRATCH/calls"
}

# 1.0.0-rc.15 kept no record: what its try put in is what is not at the
# version the package lists from before it have.
@test "the copies 1.0.0-rc.15 left: what is not as the lists from before the update have it goes in again" {
  prepare_update
  installed_old
  mv "$NOVA_ROOT/var/lib/pacman/local/bash-5.3-1" "$NOVA_ROOT/var/lib/pacman/local/bash-5.4-1"
  put "$MIRRORLIST.nova-prev" 'older mirror'
  put "$REPOFILE.nova-prev" 'older repo'
  mkdir -p "$SCRATCH/db/bash-5.3-1" "$SCRATCH/db/glibc-2.42-1" "$SYNC_DIR.nova-prev"
  : >"$SCRATCH/db/bash-5.3-1/desc"
  : >"$SCRATCH/db/glibc-2.42-1/desc"
  bsdtar -czf "$SYNC_DIR.nova-prev/core.db" -C "$SCRATCH/db" bash-5.3-1 glibc-2.42-1
  pacman_puts_bash 0
  run run_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Su --noconfirm -- bash' "$SCRATCH/calls"
  # Without those lists nothing can be told, and that is said.
  rm -rf "$SYNC_DIR.nova-prev"
  put "$MIRRORLIST.nova-prev" 'older mirror'
  rm "$SCRATCH/calls"
  run run_update
  [ "$status" -eq 0 ]
  [[ $output == *"could not tell what the update that did not finish put in"* ]]
  grep -qx 'pacman -Su --noconfirm' "$SCRATCH/calls"
}

@test "from the boot check's state, a try that stops is not ended by --check-boot" {
  prepare_update
  installed_old
  boot_unchecked
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  [ ! -e "$REPOFILE.nova-boot-unchecked" ]
  printf '#!/bin/bash\nexit 0\n' >"$SCRATCH/lib/nova-boot-check"
  chmod +x "$SCRATCH/lib/nova-boot-check"
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --check-boot
  [ "$status" -eq 0 ]
  [[ $output != *"The update is finished"* ]]
  [ "$(cat "$REPOFILE.nova-prev")" = 'older repo' ]
}

@test "a try at an unfinished update names the first try's snapshot as the way back, not its own" {
  prepare_update
  installed_old
  # snapper's numbers, one more each time.
  cat >"$SCRATCH/bin/snapper" <<'STUB'
#!/bin/bash
n=$(cat "$SCRATCH/snapno" 2>/dev/null || echo 6); n=$((n + 1)); echo "$n" >"$SCRATCH/snapno"; echo "$n"
STUB
  pacman_puts_bash 1
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"snapshot 7 is the state before this update"* ]]
  printf '#!/bin/bash\necho "pacman $*" >>"$SCRATCH/calls"\nexit 1\n' >"$SCRATCH/bin/pacman"
  run run_update
  [ "$status" -eq 1 ]
  [[ $output == *"snapshot 7 is the state before this update"* ]]
  [[ $output != *"snapshot 9 is"* ]]
  # One without a record of it (1.0.0-rc.15's) has only its own, and says so.
  rm "$REPOFILE.nova-began"
  run run_update
  [[ $output == *"snapshot 11 is the state before this try, which found part of the update in already"* ]]
}

@test "boot verification must finish before recovery copies are dropped" {
  put "$REPOFILE" 'old repo'
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  run whole_update
  [ "$status" -eq 3 ]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
  uki "nova_linux-nova.efi" "$kver"
  run whole_update
  [ "$status" -eq 0 ]
  [ ! -e "$REPOFILE.nova-prev" ]
  [ ! -e "$MIRRORLIST.nova-absent" ]
}

@test "--check-boot ends an update that only its boot entries held up, and no other" {
  put "$REPOFILE" 'old repo'
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  run whole_update
  [ "$status" -eq 3 ]
  # Not yet repaired: the copies stay.
  run check_boot_alone 0
  [ "$status" -eq 3 ]
  [ "$(cat "$REPOFILE.nova-prev")" = 'old repo' ]
  uki "nova_linux-nova.efi" "$kver"
  run check_boot_alone 0
  [ "$status" -eq 0 ]
  [[ $output == *"The update is finished"* ]]
  [ ! -e "$REPOFILE.nova-prev" ]
  [ ! -e "$MIRRORLIST.nova-absent" ]
  [ ! -e "$REPOFILE.nova-boot-unchecked" ]
  # The copies of an update the power cut short say its packages may be half
  # in: boot entries that check out do not end that one.
  put "$REPOFILE.nova-prev" 'older repo'
  run check_boot_alone 0
  [ "$status" -eq 0 ]
  [[ $output != *"The update is finished"* ]]
  [ "$(cat "$REPOFILE.nova-prev")" = 'older repo' ]
}

@test "restoring a pin that did not exist removes the new file" {
  mkdir -p "$NOVA_ROOT/etc/pacman.d"
  backup_config
  put "$MIRRORLIST" 'new mirror'
  put "$REPOFILE" 'new repo'
  restore_config
  [ ! -e "$MIRRORLIST" ]
  [ ! -e "$REPOFILE" ]
  [ ! -e "$REPOFILE.nova-absent" ]
}

@test "a second update cannot change pins while the first verifies boot" {
  prepare_update
  # The first finds an image not rebuilt, and is held in limine-update, which
  # then writes it.
  cp "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova.efi" "$SCRATCH/rebuilt.efi"
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  mkfifo "$SCRATCH/entered" "$SCRATCH/release"
  cat >"$SCRATCH/bin/limine-update" <<'STUB'
#!/bin/bash
echo ready >"$SCRATCH/entered"
read -r -t 10 reply <"$SCRATCH/release"
cp "$SCRATCH/rebuilt.efi" "$NOVA_ROOT/boot/EFI/Linux/nova_linux-nova.efi"
STUB
  run_update >"$SCRATCH/first.log" 2>&1 &
  local first_pid=$!
  # Hold the first process in verification, after pacman released its lock.
  read -r -t 10 reply <"$SCRATCH/entered"
  run run_update
  local second_status=$status second_output=$output
  echo done >"$SCRATCH/release"
  wait "$first_pid"
  [ "$second_status" -ne 0 ]
  [[ $second_output == *"another Nova update is running (nova update v1.1.0); try again once it is done"* ]]
  [ "$(grep -c '^pacman -Syy' "$SCRATCH/calls")" -eq 1 ]
  [ "$(grep -c '^pacman -Su ' "$SCRATCH/calls")" -eq 1 ]
  # Exiting releases the lock, so the next attempt is allowed.
  run run_update
  [ "$status" -eq 0 ]
}

# Chrome and VS Code, built by nova update for Settings before it asks for
# root, go in with the same authentication. Built as nova update has them
# built: by the build user, then moved into root's folder for this account
# and the app, under the scratch root's /var/cache/nova-apps-built, which
# only root opens (0700).
built_package() { # file name [the name inside] -> its path
  local inner=${2:-${1%-*-*-*}} dir=$BUILT_ROOT/${1%-*-*-*}
  mkdir -p "$dir"
  chmod 700 "${BUILT_ROOT%/*}" "$BUILT_ROOT" "$dir"
  mkdir -p "$SCRATCH/build/.pkg"
  printf 'pkgname = %s\npkgver = 1-1\n' "$inner" >"$SCRATCH/build/.pkg/.PKGINFO"
  (cd "$SCRATCH/build/.pkg" && bsdtar -acf "$dir/$1" .PKGINFO)
  # The name inside is pacman's to read (-Qqp), as it installs it: the stub
  # hands that to pacman itself.
  [[ ! -f $SCRATCH/bin/pacman ]] || grep -q -- -Qqp "$SCRATCH/bin/pacman" ||
    sed -i '1a [[ $1 != -Qqp ]] || exec /usr/bin/pacman "$@"' "$SCRATCH/bin/pacman"
  echo "$dir/$1"
}

# The scratch root's /tmp, root's with the sticky bit as the computer's is,
# and in it the build folder nova apps install makes there in a terminal
# (ACCOUNT_BUILT), 0700.
private_tmp() {
  [[ ! -d $ACCOUNT_BUILT ]] || return 0
  mkdir -p "$NOVA_ROOT/tmp" "$ACCOUNT_BUILT"
  chmod 1777 "$NOVA_ROOT/tmp"
  chmod 700 "$ACCOUNT_BUILT"
}

# One repository, whose package list is there.
lists_read() {
  printf '#!/bin/bash\necho core\n' >"$SCRATCH/bin/pacman-conf"
  chmod +x "$SCRATCH/bin/pacman-conf"
  mkdir -p "$SYNC_DIR"
  : >"$SYNC_DIR/core.db"
}

@test "an option that takes a value, given none, is a usage error, and nothing is done" {
  local option
  for option in --lock-fd --pre --package --tag --version --arch-date --nova-repo --from --battery-empty; do
    run main "$option"
    [ "$status" -eq 2 ]
    [ "$output" = "nova update: $option needs a value" ]
    run main --check-power "$option" ""
    [ "$status" -eq 2 ]
  done
  [ ! -e "$SCRATCH/calls" ]
}

@test "--packages-only with no package is a usage error, and does nothing" {
  prepare_update
  run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only
  [ "$status" -eq 2 ]
  [[ $output == *"nova update: --packages-only needs a --package"* ]]
  [ ! -s "$SCRATCH/calls" ]
}

# How 1.0.0-rc.17's nova update reads why the root step failed (its track):
# from a line that begins "nova update: ", and no other. That release runs
# this one's root step once pacman has put it in (run_installed), so its
# errors keep those words until no system updates from rc.17.
rc17_reason() {
  local line last_error=''
  while IFS= read -r line; do
    case $line in
      'nova update: '*) last_error=${line#nova update: } ;;
    esac
  done
  echo "${last_error:-the update failed}"
}

@test "rc.17's nova update reads why this release's root step failed, a usage error too" {
  prepare_update
  printf '#!/bin/bash\necho "${0##*/} $*" >>"$SCRATCH/calls"\n[[ $1 != -Su ]] || exit 1\n' >"$SCRATCH/bin/pacman"
  local status=0
  run_update >"$SCRATCH/out" 2>&1 || status=$?
  [ "$status" -eq 1 ]
  [ "$(rc17_reason <"$SCRATCH/out")" = "pacman could not install v1.1.0, and none of it went in: what pacman said is why. Nothing was changed." ]
  status=0
  PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only >"$SCRATCH/out" 2>&1 || status=$?
  [ "$status" -eq 2 ]
  [ "$(rc17_reason <"$SCRATCH/out")" = "--packages-only needs a --package" ]
}

@test "--packages-only installs a copy of the built packages, which only root could change" {
  prepare_update
  lists_read
  local chrome
  chrome=$(built_package google-chrome-141.0.7390.54-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  [[ $(cat "$SCRATCH/calls") =~ ^"pacman -Qu
pacman -U --needed --noconfirm $NOVA_ROOT/var/tmp/nova-update."[A-Za-z0-9]+"/google-chrome-141.0.7390.54-1-x86_64.pkg.tar.zst"$ ]]
  [[ $output == *"Installing google-chrome"* ]]
  # The copy goes once it is in.
  [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
}

# Chrome installed by itself after an offline install goes in through here: a
# nova update that meets it says what it met.
@test "a run that holds the lock writes what it does there, which one that finds it held says" {
  prepare_update
  lists_read
  local chrome
  chrome=$(built_package google-chrome-141.0.7390.54-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  [ "$(cat "$NOVA_ROOT/run/nova-update.lock")" = "installing google-chrome" ]
  exec {held}<>"$NOVA_ROOT/run/nova-update.lock"
  flock "$held"
  run run_update
  exec {held}>&-
  [ "$status" -ne 0 ]
  [[ $output == *"another Nova update is running (installing google-chrome); try again once it is done"* ]]
  # The one that found it held left its line.
  [ "$(cat "$NOVA_ROOT/run/nova-update.lock")" = "installing google-chrome" ]
}

@test "--packages-only reads the package lists first on a system that has none" {
  prepare_update
  printf '#!/bin/bash\necho core\n' >"$SCRATCH/bin/pacman-conf"
  chmod +x "$SCRATCH/bin/pacman-conf"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.lz4)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  [ "$(grep -oE '^pacman -[A-Za-z]+' "$SCRATCH/calls" | paste -sd' ')" = "pacman -Sy pacman -Qu pacman -U" ]
}

# A release's stick, tested before its [nova] repository is published,
# installs a system whose [nova] list cannot be read (installer/
# install-packages.bash): Chrome and VS Code take what they need from the
# others, which pacman has read, in a session of its own.
@test "--packages-only goes on with the lists there are where one cannot be read" {
  prepare_update
  printf '#!/bin/bash\nprintf "%%s\\n" core nova\n' >"$SCRATCH/bin/pacman-conf"
  chmod +x "$SCRATCH/bin/pacman-conf"
  mkdir -p "$SYNC_DIR"
  sed -i '2a [[ $1 != -Sy ]] || { : >"$NOVA_ROOT/var/lib/pacman/sync/core.db"; echo "error: failed retrieving file '"'"'nova.db'"'"' from example.org : The requested URL returned error: 404" >&2; exit 1; }' "$SCRATCH/bin/pacman"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  [[ $output == *"could not read every package list"* ]]
  grep -qx 'pacman -Sy --noconfirm' "$SCRATCH/calls"
  grep -q '^pacman -U --needed --noconfirm ' "$SCRATCH/calls"
}

@test "Ctrl+C while the apps alone read the package lists stops them there" {
  prepare_update
  printf '#!/bin/bash\nprintf "%%s\\n" core nova\n' >"$SCRATCH/bin/pacman-conf"
  chmod +x "$SCRATCH/bin/pacman-conf"
  mkdir -p "$SYNC_DIR"
  sed -i '2a [[ $1 != -Sy ]] || { trap "exit 130" INT; echo reading >"$SCRATCH/reading"; for _ in $(seq 50); do sleep 0.1; done; exit 0; }' "$SCRATCH/bin/pacman"
  local chrome apply status=0
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  PATH="$SCRATCH/bin:$PATH" setsid env --default-signal=INT,HUP "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome" >"$SCRATCH/out" 2>&1 &
  apply=$!
  until_line "$SCRATCH/reading" reading
  kill -INT -- "-$apply"
  wait "$apply" || status=$?
  [ "$status" -eq 1 ]
  grep -q "stopped (Ctrl+C) while the package lists were read, before anything went in" "$SCRATCH/out"
  fails grep -q 'going on with those there are' "$SCRATCH/out"
  fails grep -q '^pacman -U' "$SCRATCH/calls"
}

# Chrome's dependencies come from the pinned lists: with packages behind
# them, a library newer than what uses it.
@test "the apps alone go in neither while an update is unfinished nor while packages are behind" {
  prepare_update
  lists_read
  printf '#!/bin/bash
[[ $1 != -Qqp ]] || exec /usr/bin/pacman "$@"
echo "${0##*/} $*" >>"$SCRATCH/calls"
[[ $1 != -Qu || ! -e $SCRATCH/behind ]] || printf "glibc 2.42-1 -> 2.43-1\\nlinux 7.2-1 -> 7.3-1 [ignored]\\n"
' >"$SCRATCH/bin/pacman"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  : >"$SCRATCH/behind"
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 1 ]
  [[ $output == *"this computer's packages are older than its package lists (glibc), and installing google-chrome now would be a partial upgrade"* ]]
  fails grep -q '^pacman -U' "$SCRATCH/calls"
  rm "$SCRATCH/behind"
  put "$REPOFILE.nova-prev" 'old repo'
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 1 ]
  [[ $output == *"the last update did not finish: nova update finishes it. Nothing was changed."* ]]
  fails grep -q '^pacman -U' "$SCRATCH/calls"
  [ -z "$(ls "$NOVA_ROOT/var/tmp")" ]
  rm "$REPOFILE.nova-prev"
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  grep -q '^pacman -U ' "$SCRATCH/calls"
}

@test "a release goes in with the built packages after it, under one authentication" {
  prepare_update
  local code
  code=$(built_package visual-studio-code-bin-1.106.0-1-x86_64.pkg.tar.zst)
  run run_update --package "$code"
  [ "$status" -eq 0 ]
  [[ $(cat "$SCRATCH/calls") =~ ^"pacman -Syy --needed --noconfirm archlinux-keyring nova-keyring
pacman -Su --noconfirm
pacman -Qu
pacman -U --needed --noconfirm $NOVA_ROOT/var/tmp/nova-update."[A-Za-z0-9]+"/visual-studio-code-bin-1.106.0-1-x86_64.pkg.tar.zst"$ ]]
}

@test "an app that will not go in leaves the release installed, which ends with problems" {
  prepare_update
  printf '#!/bin/bash\necho "${0##*/} $*" >>"$SCRATCH/calls"\n[[ $1 != -U ]]\n' >"$SCRATCH/bin/pacman"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run run_update --package "$chrome"
  [ "$status" -eq 4 ]
  [[ $output == *"could not install google-chrome; nova apps install tries again"* ]]
  [[ $output == *"Boot entries look right"* ]]
  [[ $output == *"Nova is now on v1.1.0."* ]]
  [ ! -e "$MIRRORLIST.nova-prev" ]
  # The boot entries outweigh it.
  uki "nova_linux-nova.efi" 7.2.10-arch-nova
  run run_update --package "$chrome"
  [ "$status" -eq 3 ]
}

@test "the apps alone, one of which will not go in, end with problems too" {
  prepare_update
  lists_read
  printf '#!/bin/bash\n[[ $1 != -U ]]\n' >"$SCRATCH/bin/pacman"
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 4 ]
}

@test "anything but a package file is refused before anything changes" {
  prepare_update
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  ln -s "$chrome" "$BUILT/google-chrome-142.0-1-x86_64.pkg.tar.zst"
  mkfifo "$BUILT/google-chrome-143.0-1-x86_64.pkg.tar.zst"
  for bad in /etc/passwd "build/google-chrome-141.0-1-x86_64.pkg.tar.zst" "$BUILT/google-chrome-142.0-1-x86_64.pkg.tar.zst" \
    "$BUILT/google-chrome-143.0-1-x86_64.pkg.tar.zst" "$BUILT/missing-1-1-x86_64.pkg.tar.zst"; do
    run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$bad"
    [ "$status" -ne 0 ]
    [[ $output == *"bad --package: $bad"* ]]
  done
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "a file named for Chrome that holds another package goes nowhere" {
  prepare_update
  lists_read
  local fake
  fake=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst pam)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$fake"
  [ "$status" -ne 0 ]
  [[ $output == *"bad --package: $fake holds another package than its name says"* ]]
  fails grep -q '^pacman -U' "$SCRATCH/calls"
  [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
  # Nor one that is no package at all.
  : >"$fake"
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$fake"
  [ "$status" -ne 0 ]
  [[ $output == *"holds another package than its name says"* ]]
}

@test "a package with two names inside goes nowhere: its name is the one pacman installs" {
  prepare_update
  lists_read
  local fake
  fake=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  # Chrome's .PKGINFO first, which bsdtar reads, and pam's after it, which
  # pacman takes.
  mkdir -p "$SCRATCH/build/.other"
  printf 'pkgname = pam\npkgver = 1-1\n' >"$SCRATCH/build/.other/.PKGINFO"
  (cd "$SCRATCH/build/.pkg" && bsdtar -cf "$SCRATCH/build/two.tar" .PKGINFO)
  (cd "$SCRATCH/build/.other" && bsdtar -rf "$SCRATCH/build/two.tar" .PKGINFO)
  zstd -qf "$SCRATCH/build/two.tar" -o "$fake"
  [ "$(pacman -Qqp -- "$fake")" = pam ]
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$fake"
  [ "$status" -ne 0 ]
  [[ $output == *"bad --package: $fake holds another package than its name says"* ]]
  fails grep -q '^pacman -U' "$SCRATCH/calls"
}

@test "only Chrome and VS Code, and only the files of the user who asked" {
  prepare_update
  local pam chrome
  pam=$(built_package pam-1.7.1-1-x86_64.pkg.tar.zst)
  run env PATH="$SCRATCH/bin:$PATH" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$pam"
  [ "$status" -ne 0 ]
  [[ $output == *"bad --package: $pam"* ]]
  # Through sudo, from the account's folder in /tmp: another account's is
  # refused.
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  private_tmp
  cp "$chrome" "$ACCOUNT_BUILT/"
  chrome=$ACCOUNT_BUILT/${chrome##*/}
  run env PATH="$SCRATCH/bin:$PATH" SUDO_UID=$(($(id -u) + 1)) "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -ne 0 ]
  [[ $output == *"bad --package: $chrome"* ]]
  [ ! -e "$SCRATCH/calls" ]
  [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
}

# The follow-up to the recheck of 2026-12-05: a package handed through
# pkexec (nova update, Settings, the App Center) came from a folder of the
# account's own in /tmp, built there by a git and a makepkg that a program of
# the account's could put first on its PATH. It is built now by a user of
# its own, and taken only from root's folder for the account and app, where
# nova-apps-build moves it once that build is over: not from the build
# user's own folder, which every build, whoever asked for it, could write
# (review192), nor another account's. Through sudo (nova apps install in a
# terminal, the installer), only from a build folder of the account's own
# directly in /tmp, which only it can open: B2 of the security sweep of
# 2026-12-04, where nova update built Chrome in ~/.cache, and a Flatpak app
# given the home or cache folder could swap the package while the password
# was asked. The copy root makes is what is checked and installed.
@test "a package handed through pkexec is taken only from root's folder for that account and app, and through sudo only from a build folder of the account's own in /tmp" {
  prepare_update
  lists_read
  local chrome name=google-chrome-141.0-1-x86_64.pkg.tar.zst bad uid other folder
  uid=$(id -u)
  other=$NOVA_ROOT/var/cache/nova-apps-built/$((uid + 1))/google-chrome
  chrome=$(built_package "$name")
  private_tmp
  cp "$chrome" "$ACCOUNT_BUILT/"
  # As nova update built it before 12-04: the account's own file, in
  # ~/.cache.
  mkdir -p "$SCRATCH/home/.cache/nova/update-build.Test01"
  chmod 700 "$SCRATCH/home/.cache/nova/update-build.Test01"
  cp "$chrome" "$SCRATCH/home/.cache/nova/update-build.Test01/"
  # Through pkexec: the account's folder in /tmp, as nova update built it
  # until 12-05; the build user's own folder for the app, which every build
  # writes, as it was taken from until now, and through the link systemd
  # makes to it; another account's folder; another app's of this account's,
  # or deeper in its own.
  mkdir -p "$NOVA_ROOT/var/cache/private/nova-apps-build/google-chrome" "$other" "$BUILT_ROOT/visual-studio-code-bin" "$BUILT/deeper"
  chmod 700 "$NOVA_ROOT/var/cache/private" "${other%/*}" "$other" "$BUILT_ROOT/visual-studio-code-bin" "$BUILT/deeper"
  ln -s private/nova-apps-build "$NOVA_ROOT/var/cache/nova-apps-build"
  for folder in "$NOVA_ROOT/var/cache/private/nova-apps-build/google-chrome" "$other" "$BUILT_ROOT/visual-studio-code-bin" "$BUILT/deeper"; do
    cp "$chrome" "$folder/"
  done
  for bad in "$ACCOUNT_BUILT/$name" "$SCRATCH/home/.cache/nova/update-build.Test01/$name" \
    "$NOVA_ROOT/var/cache/private/nova-apps-build/google-chrome/$name" "$NOVA_ROOT/var/cache/nova-apps-build/google-chrome/$name" \
    "$other/$name" "$BUILT_ROOT/visual-studio-code-bin/$name" "$BUILT/deeper/$name"; do
    rm -f "$SCRATCH/calls"
    run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$bad"
    [ "$status" -eq 1 ]
    [[ $output == *"bad --package: $bad is not in root's folder for it and the account that asked, in /var/cache/nova-apps-built"* ]]
    [ ! -e "$SCRATCH/calls" ]
    [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
  done
  # A folder on the way that others can open would let them change it; nor
  # is one a link.
  for folder in "${BUILT_ROOT%/*}" "$BUILT_ROOT" "$BUILT"; do
    chmod 0755 "$folder"
    run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
    [ "$status" -eq 1 ]
    chmod 0700 "$folder"
  done
  mv "$BUILT" "$BUILT_ROOT/real"
  ln -s real "$BUILT"
  run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/calls" ]
  rm "$BUILT"
  mv "$BUILT_ROOT/real" "$BUILT"
  # From there, through pkexec, it goes in.
  run env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  [ "$status" -eq 0 ]
  grep -qE "^pacman -U --needed --noconfirm $NOVA_ROOT/var/tmp/nova-update\.[A-Za-z0-9]+/$name\$" "$SCRATCH/calls"
  # Through sudo: the build user's folder, one in ~/.cache, a folder of /tmp
  # that others can open, deeper in one, or through a link to one.
  mkdir -p "$NOVA_ROOT/tmp/open" "$ACCOUNT_BUILT/deeper"
  chmod 755 "$NOVA_ROOT/tmp/open"
  cp "$chrome" "$NOVA_ROOT/tmp/open/"
  cp "$chrome" "$ACCOUNT_BUILT/deeper/"
  ln -s "$ACCOUNT_BUILT" "$NOVA_ROOT/tmp/link"
  for bad in "$chrome" "$SCRATCH/home/.cache/nova/update-build.Test01/$name" "$NOVA_ROOT/tmp/open/$name" \
    "$ACCOUNT_BUILT/deeper/$name" "$NOVA_ROOT/tmp/link/$name"; do
    rm -f "$SCRATCH/calls"
    run env PATH="$SCRATCH/bin:$PATH" SUDO_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$bad"
    [ "$status" -eq 1 ]
    [[ $output == *"bad --package: $bad is not in a build folder in /tmp that only the account that asked can open"* ]]
    [ ! -e "$SCRATCH/calls" ]
    [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
  done
  # A /tmp without its sticky bit would let another account rename the
  # folder.
  chmod 0777 "$NOVA_ROOT/tmp"
  run env PATH="$SCRATCH/bin:$PATH" SUDO_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$ACCOUNT_BUILT/$name"
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/calls" ]
  chmod 1777 "$NOVA_ROOT/tmp"
  # From the account's own folder in /tmp, through sudo, it goes in.
  run env PATH="$SCRATCH/bin:$PATH" SUDO_UID="$uid" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$ACCOUNT_BUILT/$name"
  [ "$status" -eq 0 ]
  grep -qE "^pacman -U --needed --noconfirm $NOVA_ROOT/var/tmp/nova-update\.[A-Za-z0-9]+/$name\$" "$SCRATCH/calls"
}

@test "nothing of a package is read before root copies it: one swapped for a FIFO or a link meanwhile is refused at once" {
  prepare_update
  lists_read
  local chrome name=google-chrome-141.0-1-x86_64.pkg.tar.zst kind
  chrome=$(built_package "$name")
  cp "$chrome" "$SCRATCH/chrome"
  for kind in fifo link folder; do
    rm -rf "$chrome"
    cp "$SCRATCH/chrome" "$chrome"
    # The swap comes between the check of the arguments and the copy: dd
    # makes it first, then is the real one.
    cat >"$SCRATCH/bin/dd" <<STUB
#!/bin/bash
if [[ \$* == *of=*/var/tmp/nova-update.*/$name* ]]; then
  /usr/bin/rm -f -- "$chrome"
  case $kind in
    fifo) /usr/bin/mkfifo -- "$chrome" ;;
    link) /usr/bin/ln -s -- "$SCRATCH/chrome" "$chrome" ;;
    folder) /usr/bin/mkdir -- "$chrome" && /usr/bin/cp -- "$SCRATCH/chrome" "$chrome/" ;;
  esac
fi
exec /usr/bin/dd "\$@"
STUB
    chmod +x "$SCRATCH/bin/dd"
    rm -f "$SCRATCH/calls"
    run timeout 60 env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
    [ "$status" -eq 1 ]
    [[ $output == *"bad --package: $chrome"* ]]
    fails grep -q '^pacman -U' "$SCRATCH/calls"
    [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
  done
}

# W2 of the review of 2026-12-04: cp -RP looked at the package first and
# opened it after, so a FIFO swapped in between held root until something
# wrote to it (45 of the review's 200 racing copies). Root now opens it
# without waiting for anything: a file its owner holds a lease on, which
# held cp's open in the same way, every time, is refused at once.
@test "root waits for nothing an account hands it: a package its owner holds a lease on is refused at once" {
  prepare_update
  lists_read
  local chrome
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  hold_lease "$chrome"
  SECONDS=0
  run timeout 30 env PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$chrome"
  kill "$LEASE_PID"
  [ "$status" -eq 1 ]
  [[ $output == *"bad --package: $chrome"* ]]
  ((SECONDS < 10))
  fails grep -q '^pacman -U' "$SCRATCH/calls"
  [ -z "$(ls "$NOVA_ROOT/var/tmp" 2>/dev/null)" ]
}

# N5 of the review of 2026-12-04: the name check let a newline or a
# terminal's escape code through in a package's version, out to what root
# said and its log. A version is ASCII letters, digits and ._+~, as
# pacman's are, in any locale, and a name refused is said back quoted where
# it holds a control character.
@test "a package whose version holds a newline, an escape code or a letter outside ASCII is refused, and said back quoted" {
  prepare_update
  lists_read
  local chrome bad said
  chrome=$(built_package google-chrome-141.0-1-x86_64.pkg.tar.zst)
  for bad in $'google-chrome-141\n0-1-x86_64.pkg.tar.zst' $'google-chrome-141\e[2J0-1-x86_64.pkg.tar.zst' 'google-chrome-141é0-1-x86_64.pkg.tar.zst'; do
    cp "$chrome" "$BUILT/$bad"
    rm -f "$SCRATCH/calls"
    run env LC_ALL=C.UTF-8 PATH="$SCRATCH/bin:$PATH" PKEXEC_UID="$(id -u)" "$SCRATCH/lib/nova-update-apply" --packages-only --package "$BUILT/$bad"
    [ "$status" -eq 1 ]
    said=$BUILT/$bad
    [[ $bad != *[$'\n\e']* ]] || said=$(printf %q "$said")
    [[ $output == *"bad --package: $said"* ]]
    [[ $output != *$'\e'* ]]
    fails grep -q '^pacman -U' "$SCRATCH/calls"
  done
}

# A model's packages after an update, with nova-hw-packages beside the script
# and nova-hw-detect naming the model and its folder, whose list is $LIST or
# the P1's, and
# pacman stubbed: -T says each one is missing, but for linux-nova unless
# $NO_LINUX_NOVA. $DOWNGRADE=1 makes it a move back.
hardware_update() {
  mkdir -p "$SCRATCH/lib" "$SCRATCH/bin"
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$REPO_ROOT/data/hardware/bin/nova-hw-packages" "$SCRATCH/lib/"
  printf '#!/bin/bash\nif [[ ${1:-} == --folders ]]; then echo "%s"; else echo thinkpad-p1-gen4i; fi\n' \
    "$NOVA_ROOT/usr/share/nova/hardware/profiles/lenovo/thinkpad/thinkpad-p1-gen4i" >"$SCRATCH/lib/nova-hw-detect"
  printf '#!/bin/bash\nif [[ $* == "-T linux-nova" && -z $NO_LINUX_NOVA ]]; then exit 0; fi\nif [[ $1 == -T ]]; then shift; printf "%%s\\n" "$@"; exit 127; fi\necho "pacman $*" >>"%s/calls"\n' "$SCRATCH" >"$SCRATCH/bin/pacman"
  chmod +x "$SCRATCH/lib/nova-hw-detect" "$SCRATCH/bin/pacman"
  put "$NOVA_ROOT/usr/share/nova/hardware/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/packages" "${LIST:-$'# the P1\nnvidia-open-nova\nfprintd\n'}"
  # $0 beside the script, so its nova-hw-detect is found and its main stays put.
  PATH="$SCRATCH/bin:$PATH" bash -c 'source "$1"; downgrade=${DOWNGRADE:-0} install_hardware_packages 1' "$SCRATCH/lib/test" "$SCRATCH/lib/nova-update-apply"
}

@test "a move back installs nothing for the model, and warns of nothing, whatever the older release's helper knows" {
  # The older release's nova-hw-packages, from before --profile: its usage.
  DOWNGRADE=1 run hardware_update
  [ "$status" -eq 0 ]
  [[ $output != *"Installing for this computer"* && $output != *"could not tell"* ]]
  [ ! -e "$SCRATCH/calls" ]
  printf '#!/bin/bash\necho "usage: nova-hw-packages [--graphics]" >&2\nexit 2\n' >"$SCRATCH/lib/nova-hw-packages"
  DOWNGRADE=1 PATH="$SCRATCH/bin:$PATH" run bash -c 'source "$1"; downgrade=1 install_hardware_packages 1' "$SCRATCH/lib/test" "$SCRATCH/lib/nova-update-apply"
  [ "$status" -eq 0 ]
  [[ $output != *"could not tell"* && $output != *usage* ]]
}

@test "an update installs what the computer's model needs and is missing" {
  run hardware_update
  [ "$status" -eq 0 ]
  [[ $output == *"Installing for this computer: nvidia-open-nova fprintd"* ]]
  grep -qx 'pacman -S --needed --noconfirm nvidia-open-nova fprintd' "$SCRATCH/calls"
  # Without linux-nova, Arch's NVIDIA modules, as the installer and nova doctor
  # read the list: never nvidia-open-nova, which would bring linux-nova.
  rm "$SCRATCH/calls"
  NO_LINUX_NOVA=1 run hardware_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --noconfirm nvidia-open fprintd' "$SCRATCH/calls"
  # A line that is no package's name never reaches pacman, which would take
  # it for an option.
  rm "$SCRATCH/calls"
  LIST=$'fprintd\n-rf\n' run hardware_update
  [[ $output == *"ignoring '-rf'"* ]]
  grep -qx 'pacman -S --needed --noconfirm fprintd' "$SCRATCH/calls"
}

@test "a portable Nova takes no model's packages, whichever computer it is updated on" {
  put "$NOVA_ROOT/etc/nova/portable" "# portable"
  run hardware_update
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$SCRATCH/calls" ]
}

# What Nova stopped needing, after an update: pacman stubbed, with -Qdtq naming
# the packages in $UNNEEDED as dependencies nothing needs.
retired_update() {
  mkdir -p "$SCRATCH/lib" "$SCRATCH/bin"
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$SCRATCH/lib/"
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
if [[ $1 == -Qdtq ]]; then
  [[ " $UNNEEDED " == *" $2 "* ]] && echo "$2" && exit 0
  exit 1
fi
echo "pacman $*" >>"$CALLS"
exit "${PACMAN_FAILS:-0}"
STUB
  chmod +x "$SCRATCH/bin/pacman"
  CALLS="$SCRATCH/calls" PATH="$SCRATCH/bin:$PATH" bash -c 'source "$1"; drop_retired' "$SCRATCH/lib/test" "$SCRATCH/lib/nova-update-apply"
}

@test "an update removes what Nova stopped needing, where nothing else needs it" {
  put "$NOVA_ROOT/usr/share/nova/retired" $'# what went\nold-effects   # why\nold-library\nkept-by-hand\n'
  UNNEEDED="old-effects old-library" run retired_update
  [ "$status" -eq 0 ]
  [[ $output == *"Removing what Nova no longer needs: old-effects old-library"* ]]
  grep -qx 'pacman -Rns --noconfirm old-effects old-library' "$SCRATCH/calls"
}

@test "what was installed by name, or is still needed, or is not there, stays" {
  put "$NOVA_ROOT/usr/share/nova/retired" $'old-effects\nold-library\n'
  UNNEEDED="" run retired_update
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$SCRATCH/calls" ]
  rm "$NOVA_ROOT/usr/share/nova/retired"
  UNNEEDED="old-effects" run retired_update
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "a name that is no package's is passed over, and a removal that fails says how to try again" {
  put "$NOVA_ROOT/usr/share/nova/retired" $'--nodeps\nold-effects; rm -rf /\nold-library\n'
  UNNEEDED="old-library --nodeps" PACMAN_FAILS=1 run retired_update
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Rns --noconfirm old-library' "$SCRATCH/calls"
  [[ $output == *"could not remove old-library; try again with: sudo pacman -Rns old-library"* ]]
}

# Only depends=() is what Nova depends on once installed: a tool the build
# uses (makedepends) or the tests (checkdepends) is never on the system for
# Nova's sake, and an update may remove it.
@test "the retired list names packages, one a line, and none Nova still depends on" {
  local name depends
  depends=$(sed -n '/^depends=(/,/^)/p' "$REPO_ROOT/packaging/nova/PKGBUILD")
  [[ $depends == *nova-keyring* ]]
  while read -r name _; do
    [[ -n $name && $name != \#* ]] || continue
    [[ $name =~ ^[a-z0-9@._+-]+$ ]]
    fails grep -qE "^  $name( |\$)" <<<"$depends"
  done <"$REPO_ROOT/src/cli/retired"
}

# The graphics drivers after an update, with nova-hw-packages beside the script
# reading a bus of the test's own, and pacman stubbed as a system with the
# packages in $INSTALLED (name:e for one asked for by name, name:d for a
# dependency): -T says which of those named are missing.
graphics_setup() { # pci-device...: class:vendor:device
  mkdir -p "$SCRATCH/lib" "$SCRATCH/bin" "$SCRATCH/pci"
  cp "$REPO_ROOT/src/cli/bin/nova-update-apply" "$REPO_ROOT/data/hardware/bin/nova-hw-packages" "$SCRATCH/lib/"
  local i=0 dev
  for dev; do
    mkdir -p "$SCRATCH/pci/0000:0$i:00.0"
    IFS=: read -r class vendor device <<<"$dev"
    echo "$class" >"$SCRATCH/pci/0000:0$i:00.0/class"
    echo "$vendor" >"$SCRATCH/pci/0000:0$i:00.0/vendor"
    echo "$device" >"$SCRATCH/pci/0000:0$i:00.0/device"
    i=$((i + 1))
  done
  printf 'vendor_id\t: GenuineIntel\n' >"$SCRATCH/cpuinfo"
  local p
  for p in $INSTALLED; do installed "${p%:*}-1-1"; done
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
have() { local p; for p in $INSTALLED; do [[ ${p%:*} == "$1" && ( -z ${2:-} || ${p#*:} == "$2" ) ]] && return 0; done; return 1; }
# Every NVIDIA module package provides NVIDIA-MODULE.
provided() { [[ $1 != NVIDIA-MODULE ]] && { have "$1"; return; }; local m; for m in nvidia-open-nova nvidia-open nvidia-open-lts nvidia-open-dkms; do have "$m" && return 0; done; return 1; }
case $1 in
  -Qq)
    if (($# == 1)); then for p in $INSTALLED; do echo "${p%:*}"; done; exit 0; fi
    shift; [[ $1 == -- ]] && shift
    found=1; for n; do have "$n" && echo "$n" && found=0; done; exit $found ;;
  -Qqd) have "$3" d && echo "$3"; exit 0 ;;
  -T) shift; missing=0; for n; do provided "$n" || { echo "$n"; missing=127; }; done; exit $missing ;;
  # Nothing behind its list.
  -Qu) exit 0 ;;
esac
echo "pacman $*" >>"$CALLS"
STUB
  chmod +x "$SCRATCH/bin/pacman"
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/lib/nova-hw-detect"
  chmod +x "$SCRATCH/lib/nova-hw-detect"
  printf '#!/bin/bash\nprintf "%%s\\n" core extra ${MULTILIB:+multilib}\n' >"$SCRATCH/bin/pacman-conf"
  chmod +x "$SCRATCH/bin/pacman-conf"
}

graphics_update() { # pci-device...
  graphics_setup "$@"
  CALLS="$SCRATCH/calls" NOVA_PCI_DEVICES_PATH="$SCRATCH/pci" NOVA_CPUINFO="$SCRATCH/cpuinfo" PATH="$SCRATCH/bin:$PATH" \
    bash -c 'source "$1"; keep_graphics_drivers 1' "$SCRATCH/lib/test" "$SCRATCH/lib/nova-update-apply"
}

INTEL=0x030000:0x8086:0x9a49
AMD=0x030000:0x1002:0x73df
NVIDIA=0x030200:0x10de:0x25b8
BASE="mesa:d vulkan-intel:e intel-media-driver:e"

@test "Steam on an Intel laptop: 32-bit Intel drivers in, the NVIDIA ones pacman picked out" {
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run graphics_update "$INTEL"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm lib32-vulkan-intel' "$SCRATCH/calls"
  grep -qx 'pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils' "$SCRATCH/calls"
  # The install before the removal: Steam's Vulkan driver is never missing.
  [ "$(grep -n -- '-S ' "$SCRATCH/calls" | cut -d: -f1)" -lt "$(grep -n -- '-Rns' "$SCRATCH/calls" | cut -d: -f1)" ]
}

@test "Steam on an AMD desktop: RADV's 32-bit driver" {
  INSTALLED="mesa:d vulkan-radeon:e steam:e lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run graphics_update "$AMD"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm lib32-vulkan-radeon' "$SCRATCH/calls"
  grep -qx 'pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils' "$SCRATCH/calls"
}

@test "the P1 as it is: lib32-vulkan-intel added, NVIDIA's drivers kept for the card" {
  INSTALLED="$BASE nvidia-open-nova:e nvidia-utils:e steam:e lib32-mesa:d lib32-nvidia-utils:d" run graphics_update "$INTEL" "$NVIDIA"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm lib32-vulkan-intel' "$SCRATCH/calls"
  fails grep -q -- '-R' "$SCRATCH/calls"
}

@test "the P1 on battery, its card off the bus: its modules keep NVIDIA's drivers in" {
  INSTALLED="$BASE nvidia-open-nova:e nvidia-utils:e steam:e lib32-mesa:d lib32-vulkan-intel:d lib32-nvidia-utils:d" run graphics_update "$INTEL"
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "nothing 32-bit installed: nothing to do" {
  INSTALLED="$BASE" run graphics_update "$INTEL"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "NVIDIA's driver asked for by name stays, wherever it is" {
  INSTALLED="$BASE steam:e lib32-mesa:d lib32-vulkan-intel:d nvidia-utils:e lib32-nvidia-utils:d" run graphics_update "$INTEL"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Rns --noconfirm lib32-nvidia-utils' "$SCRATCH/calls"
  fails grep -q 'Rns.* nvidia-utils' "$SCRATCH/calls"
}

@test "a portable Nova: every Mesa driver, 32-bit too, and NVIDIA's out, since it blacklists nouveau" {
  put "$NOVA_ROOT/etc/nova/portable" "# portable"
  INSTALLED="mesa:d steam:e lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run graphics_update "$NVIDIA"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm vulkan-intel vulkan-radeon vulkan-nouveau lib32-vulkan-intel lib32-vulkan-radeon lib32-vulkan-nouveau' "$SCRATCH/calls"
  grep -qx 'pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils' "$SCRATCH/calls"
}

@test "an NVIDIA card run on nouveau, no NVIDIA module installed: NVK in, the NVIDIA ones Steam brought out" {
  INSTALLED="mesa:d steam:e lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run graphics_update "$NVIDIA"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm vulkan-nouveau lib32-vulkan-nouveau' "$SCRATCH/calls"
  grep -qx 'pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils' "$SCRATCH/calls"
}

@test "a virtual machine with Steam: Mesa's software Vulkan in place of NVIDIA's" {
  INSTALLED="mesa:d steam:e lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run graphics_update 0x030000:0x1af4:0x1050
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm vulkan-swrast lib32-vulkan-swrast' "$SCRATCH/calls"
  grep -qx 'pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils' "$SCRATCH/calls"
}

# --repairs and --repair, as nova update runs them on a system that is
# already on the newest release: the Intel laptop with Steam, above.
repair_cli() { # option...
  CALLS="$SCRATCH/calls" NOVA_PCI_DEVICES_PATH="$SCRATCH/pci" NOVA_CPUINFO="$SCRATCH/cpuinfo" PATH="$SCRATCH/bin:$PATH" \
    "$SCRATCH/lib/nova-update-apply" "$@"
}

@test "--repairs says what a repair would do, as anyone, and changes nothing" {
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" graphics_setup "$INTEL"
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run repair_cli --repairs
  [ "$status" -eq 0 ]
  [ "$output" = "Installing this computer's graphics drivers: lib32-vulkan-intel
Removing NVIDIA drivers this computer cannot use: nvidia-utils lib32-nvidia-utils" ]
  [ ! -e "$SCRATCH/calls" ]
  [ ! -e "$NOVA_ROOT/run/nova-update.lock" ]
  # Nothing to do, nothing said.
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-vulkan-intel:d" run repair_cli --repairs
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--repairs says no graphics drivers that this computer's NVIDIA module, still to go in, changes" {
  # NVIDIA's drivers came with Steam, with no module to run them yet: the
  # model's list brings one, and with it in nothing is stray.
  INSTALLED="$BASE linux-nova:e steam:e lib32-mesa:d lib32-vulkan-intel:d lib32-nvidia-utils:d nvidia-utils:d" graphics_setup "$INTEL" "$NVIDIA"
  printf '#!/bin/bash\nif [[ ${1:-} == --folders ]]; then echo "%s"; else echo a-model; fi\n' \
    "$NOVA_ROOT/usr/share/nova/hardware/profiles/a-model" >"$SCRATCH/lib/nova-hw-detect"
  put "$NOVA_ROOT/usr/share/nova/hardware/profiles/a-model/packages" $'nvidia-open-nova\n'
  # pacman -Si answers as pacman does: in the user's language (Italian,
  # here), unless it is run with LC_ALL=C.
  cat >"$SCRATCH/si" <<'EOF'
#!/bin/bash
[[ $* == *nvidia-open-nova* ]] || exit 0
field=Fornisce
[[ ${LC_ALL:-} != C ]] || field=Provides
printf 'Name            : nvidia-open-nova\n%-16s: NVIDIA-MODULE\n' "$field"
EOF
  chmod +x "$SCRATCH/si"
  sed -i 's|^case \$1 in$|&\n  -Si) exec "$SCRATCH/si" "$@" ;;|' "$SCRATCH/bin/pacman"
  INSTALLED="$BASE linux-nova:e steam:e lib32-mesa:d lib32-vulkan-intel:d lib32-nvidia-utils:d nvidia-utils:d" run repair_cli --repairs
  [ "$status" -eq 0 ]
  [ "$output" = "Installing for this computer: nvidia-open-nova" ]
  # Without it in the list, they are stray.
  put "$NOVA_ROOT/usr/share/nova/hardware/profiles/a-model/packages" $'fprintd\n'
  INSTALLED="$BASE linux-nova:e steam:e lib32-mesa:d lib32-vulkan-intel:d lib32-nvidia-utils:d nvidia-utils:d" run repair_cli --repairs
  [[ $output == *"Removing NVIDIA drivers this computer cannot use: nvidia-utils lib32-nvidia-utils"* ]]
}

@test "--repair makes them without a release, and not while an update is unfinished" {
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" graphics_setup "$INTEL"
  lists_read
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run repair_cli --repair --noconfirm
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -S --needed --asdeps --noconfirm lib32-vulkan-intel
pacman -Rns --noconfirm nvidia-utils lib32-nvidia-utils" ]
  fails grep -q -e -Su -e -Syy "$SCRATCH/calls"
  : >"$SCRATCH/calls"
  put "$REPOFILE.nova-prev" 'older repo'
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" run repair_cli --repair --noconfirm
  [ "$status" -eq 1 ]
  [[ $output == *"the last update did not finish: nova update finishes it"* ]]
  [ ! -s "$SCRATCH/calls" ]
}

# greetd's config as the installer writes it, its boot autologin on <line>.
greetd_config() { # line
  put "$NOVA_ROOT/etc/greetd/config.toml" "[terminal]
vt = 1

[initial_session]
$1
user = \"alice\"

[default_session]
command = \"/usr/lib/nova/bin/nova-greeter-session\"
"
  chmod 640 "$NOVA_ROOT/etc/greetd/config.toml"
}

session_start_installed() {
  put "$NOVA_ROOT/usr/lib/nova/bin/nova-session-start" '#!/bin/bash'
  chmod +x "$NOVA_ROOT/usr/lib/nova/bin/nova-session-start"
}

@test "greetd's boot autologin follows the installed Nova, both ways, written beside and renamed" {
  local uwsm nova inode
  uwsm=$(sed -n 's/^LOGIN_UWSM=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  nova=$(sed -n 's/^LOGIN_NOVA=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  [[ $uwsm == 'command = "env NOVA_LOGIN=autologin UWSM_SILENT_START=1 uwsm start'* ]]
  # The template the installer renders has the new line.
  grep -qxF "$nova" "$REPO_ROOT/data/session/greetd/config.toml"
  # Forward, with nova-session-start installed: the old line goes.
  session_start_installed
  greetd_config "$uwsm"
  inode=$(stat -c %i "$NOVA_ROOT/etc/greetd/config.toml")
  run login_command
  [ "$status" -eq 0 ]
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$nova" ]
  [ "$(grep -c . "$NOVA_ROOT/etc/greetd/config.toml")" -eq 7 ]
  [ "$(stat -c '%a %u' "$NOVA_ROOT/etc/greetd/config.toml")" = "640 $(id -u)" ]
  [ "$(stat -c %i "$NOVA_ROOT/etc/greetd/config.toml")" != "$inode" ]
  [ -z "$(find "$NOVA_ROOT/etc/greetd" -name 'config.toml.*')" ]
  # Again: nothing to do.
  run login_command
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$nova" ]
  # Back, after a move to a release without it.
  rm "$NOVA_ROOT/usr/lib/nova/bin/nova-session-start"
  run login_command
  [ "$status" -eq 0 ]
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$uwsm" ]
  [ "$(stat -c %a "$NOVA_ROOT/etc/greetd/config.toml")" = 640 ]
}

@test "/etc/os-release goes back to Arch's link where nova-os-release is gone, and is left alone otherwise" {
  put "$NOVA_ROOT/etc/os-release" "$(printf 'NAME="Nova"\nID=nova\n')"
  # nova-os-release installed: its hooks keep the file.
  put "$NOVA_ROOT/usr/lib/nova/bin/nova-os-release" '#!/bin/bash'
  run os_release_back
  [ "$status" -eq 0 ]
  [ -f "$NOVA_ROOT/etc/os-release" ]
  [ ! -L "$NOVA_ROOT/etc/os-release" ]
  # Gone with a move back: Arch's link, renamed over the file.
  rm "$NOVA_ROOT/usr/lib/nova/bin/nova-os-release"
  run os_release_back
  [ "$status" -eq 0 ]
  [ "$(readlink "$NOVA_ROOT/etc/os-release")" = ../usr/lib/os-release ]
  [ "$(ls -A "$NOVA_ROOT/etc")" = os-release ]
  # A link already, or a file not Nova's: nothing.
  run os_release_back
  [ "$(readlink "$NOVA_ROOT/etc/os-release")" = ../usr/lib/os-release ]
  rm "$NOVA_ROOT/etc/os-release"
  put "$NOVA_ROOT/etc/os-release" 'ID=mine'
  run os_release_back
  [ "$(cat "$NOVA_ROOT/etc/os-release")" = ID=mine ]
}

@test "a boot autologin changed by hand is left alone, either way" {
  local hand='command = "env NOVA_LOGIN=autologin uwsm start -D Hyprland hyprland.desktop"'
  greetd_config "$hand"
  run login_command
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$hand" ]
  session_start_installed
  run login_command
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$hand" ]
  # No config at all: nothing.
  rm "$NOVA_ROOT/etc/greetd/config.toml"
  run login_command
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/greetd/config.toml" ]
}

@test "a rewrite that cannot be written whole leaves greetd's config as it was" {
  local uwsm before
  uwsm=$(sed -n 's/^LOGIN_UWSM=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  session_start_installed
  greetd_config "$uwsm"
  before=$(cat "$NOVA_ROOT/etc/greetd/config.toml")
  # A disk that fills halfway through.
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\nprintf "[terminal]\\nvt"\nexit 1\n' >"$SCRATCH/bin/awk"
  chmod +x "$SCRATCH/bin/awk"
  PATH="$SCRATCH/bin:$PATH" run login_command
  [ "$status" -eq 0 ]
  [[ $output == *"could not set greetd's login command"*"it is as it was"* ]]
  [ "$(cat "$NOVA_ROOT/etc/greetd/config.toml")" = "$before" ]
  [ -z "$(find "$NOVA_ROOT/etc/greetd" -name 'config.toml.*')" ]
}

@test "the nova package's post_upgrade runs the one rewrite, which takes no lock" {
  grep -qx '  /usr/lib/nova/bin/nova-update-apply --login-command || true' "$REPO_ROOT/packaging/nova/nova.install"
  sh -n "$REPO_ROOT/packaging/nova/nova.install"
  prepare_update
  local uwsm
  uwsm=$(sed -n 's/^LOGIN_UWSM=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  session_start_installed
  greetd_config "$uwsm"
  # Inside an update's pacman transaction, whose lock is held.
  mkdir -p "$NOVA_ROOT/run"
  exec {held}>"$NOVA_ROOT/run/nova-update.lock"
  flock "$held"
  run "$SCRATCH/lib/nova-update-apply" --login-command
  exec {held}>&-
  [ "$status" -eq 0 ]
  grep -q 'nova-session-start"$' "$NOVA_ROOT/etc/greetd/config.toml"
}

@test "a move back to a release without nova-session-start puts its boot autologin back" {
  prepare_update
  new_copy older
  local nova uwsm
  nova=$(sed -n 's/^LOGIN_NOVA=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  uwsm=$(sed -n 's/^LOGIN_UWSM=.\(.*\).$/\1/p' "$REPO_ROOT/src/cli/bin/nova-update-apply")
  session_start_installed
  greetd_config "$nova"
  # pacman -Suu takes nova-session-start away, as the older nova has none.
  sed -i 's|^exit 0$|[[ $1 != -Suu ]] \|\| rm -f "$NOVA_ROOT/usr/lib/nova/bin/nova-session-start"\nexit 0|' "$SCRATCH/bin/pacman"
  run run_update --allow-downgrade
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/usr/lib/nova/bin/nova-session-start" ]
  fails grep -q '^# nova:after-pacman=1$' "$SCRATCH/lib/nova-update-apply"
  fails grep -q 'after pacman: the new copy' "$SCRATCH/calls"
  [ "$(sed -n 5p "$NOVA_ROOT/etc/greetd/config.toml")" = "$uwsm" ]
}

@test "a driver that will not install leaves NVIDIA's in place: Steam keeps a Vulkan driver" {
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" graphics_setup "$INTEL"
  # pacman -S fails (a package missing from the snapshot, a full disk).
  sed -i 's|^echo "pacman \$\*" >>"\$CALLS"$|&\n[[ $1 != -S ]]|' "$SCRATCH/bin/pacman"
  INSTALLED="$BASE steam:e lib32-glibc:d lib32-mesa:d lib32-nvidia-utils:d nvidia-utils:d" \
    CALLS="$SCRATCH/calls" NOVA_PCI_DEVICES_PATH="$SCRATCH/pci" NOVA_CPUINFO="$SCRATCH/cpuinfo" PATH="$SCRATCH/bin:$PATH" \
    run bash -c 'source "$1"; keep_graphics_drivers 1' "$SCRATCH/lib/test" "$SCRATCH/lib/nova-update-apply"
  [ "$status" -eq 0 ]
  grep -qx 'pacman -S --needed --asdeps --noconfirm lib32-vulkan-intel' "$SCRATCH/calls"
  fails grep -q -- '-Rns' "$SCRATCH/calls"
  [[ $output == *"could not install lib32-vulkan-intel"* ]]
  [[ $output == *"NVIDIA's stay until they do"* ]]
}

@test "game controllers' rules: installed where multilib is on and they are missing, never asked for with it off" {
  INSTALLED="$BASE" graphics_setup "$INTEL"
  lists_read
  printf '#!/bin/bash\nprintf "%%s\\n" core extra ${MULTILIB:+multilib}\n' >"$SCRATCH/bin/pacman-conf"
  : >"$SYNC_DIR/extra.db"
  : >"$SYNC_DIR/multilib.db"
  MULTILIB=1 INSTALLED="$BASE" run repair_cli --repairs
  [ "$output" = "Installing game controllers' rules: steam-devices" ]
  MULTILIB=1 INSTALLED="$BASE" run repair_cli --repair --noconfirm
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/calls")" = "pacman -S --needed --noconfirm steam-devices" ]
  # Off, or there already: nothing.
  rm "$SCRATCH/calls"
  INSTALLED="$BASE" run repair_cli --repair --noconfirm
  [ "$status" -eq 0 ]
  MULTILIB=1 INSTALLED="$BASE steam-devices:e" run repair_cli --repair --noconfirm
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "nova depends on nothing from multilib, which an update may find switched off" {
  local deps name
  deps=$(sed -n '/^depends=(/,/^)/p' "$REPO_ROOT/packaging/nova/PKGBUILD" | sed 's/#.*//; s/depends=(//; s/)//' | tr -s ' \t' '\n' | grep .)
  [[ $deps == *hyprland* ]]
  while IFS= read -r name; do
    [[ $name != lib32-* && $name != steam* ]] || { echo "multilib's: $name"; false; }
  done <<<"$deps"
}

# multilib's own list, where pacman has it: CI turns multilib on (ci.yml).
@test "nova depends on nothing in multilib's list" {
  local deps listed
  listed=$(pacman -Slq multilib 2>/dev/null) || true
  [[ -n $listed ]] || needs "pacman with multilib's list"
  deps=$(sed -n '/^depends=(/,/^)/p' "$REPO_ROOT/packaging/nova/PKGBUILD" | sed 's/#.*//; s/depends=(//; s/)//' | tr -s ' \t' '\n' | grep .)
  [[ $deps == *hyprland* ]]
  grep -q "^lib32-" <<<"$listed"
  fails grep -qxF -f <(printf '%s\n' "$listed") <<<"$deps"
}

# As root nothing of the environment named NOVA_ is read, by it or by what it
# runs (nova-hw-packages, nova-hw-detect, and pacman's hooks, which honour
# NOVA_ROOT, NOVA_BOOT_ESP and others): pkexec empties the environment, but
# sudo -E or a root shell would hand them on.
@test "as root the test seams are dropped before anything reads one" {
  local drop first
  drop=$(grep -n "compgen -e -X '!NOVA_\*'" "$REPO_ROOT/src/cli/bin/nova-update-apply" | cut -d: -f1)
  first=$(grep -nE '\$\{?NOVA_' "$REPO_ROOT/src/cli/bin/nova-update-apply" | head -1 | cut -d: -f1)
  [ -n "$drop" ]
  [ -n "$first" ]
  [ "$drop" -lt "$first" ]
}

@test "as root no NOVA_ variable is left for the script or what it runs; as anyone else they are the tests'" {
  unshare -r true 2>/dev/null || skip "no user namespaces here to run it as root"
  local script=$REPO_ROOT/src/cli/bin/nova-update-apply
  local probe='source "$1"; echo "root=$ROOT snapper=$SNAPPER_CONFIG"; compgen -e -X "!NOVA_*" || true'
  run env NOVA_ROOT="$SCRATCH/root" NOVA_SNAPPER_CONFIG=evil NOVA_FREE_SPACE=/x NOVA_PROC_STAT=/y NOVA_PCI_DEVICES_PATH=/z \
    unshare -r bash -c "$probe" _ "$script"
  [ "$status" -eq 0 ]
  [ "$output" = "root= snapper=root" ]
  run env NOVA_ROOT="$SCRATCH/root" NOVA_SNAPPER_CONFIG=evil bash -c "$probe" _ "$script"
  [[ $output == "root=$SCRATCH/root snapper=evil"* ]]
}
