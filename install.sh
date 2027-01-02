#!/bin/bash
# Puts Nova, a desktop, on a computer with CachyOS:
#
#   curl -fsSL https://andre-cmd-rgb.github.io/nova/install | bash
#
#   --yes                 asks nothing but the password
#   --package <file>...   installs these packages, built from a clone, and adds no repository
#
# On CachyOS's stick, once its installer is done, it puts Nova into the system
# on the disk, whose first start is Nova's then.
# Run again, it updates Nova and repairs it. `nova remove` takes it off.
# Everything is in functions, called on the last line: a download cut off half
# way does nothing.

set -euo pipefail

site=${NOVA_REPO:-https://nova-packages.piserver.stream/cachyos/x86_64}
key=${NOVA_KEY:-E517699D1B31F918EB8C9969640F350B639AD61A}
log=/var/log/nova-install.log
state=/var/lib/nova/install # what was here before Nova, for `nova remove`
modules=/usr/lib/modules
inside='' # running from the stick, in the system on the disk

# --- What is seen ---------------------------------------------------------

looks() {
  local columns
  bar='-' wide=28 accent='' soft='' bold='' bad='' off='' live=''
  [[ $(locale charmap 2>/dev/null) != UTF-8 ]] || bar='━'
  # The console's own font has the thin line only.
  [[ $bar != '━' || ${TERM:-} != linux ]] || bar='─'
  [[ -t 1 && ${TERM:-dumb} != dumb ]] || return 0
  live=yes
  # A line that wraps cannot be drawn over: the bar gives way to the words.
  read -r _ columns < <({ stty size </dev/tty; } 2>/dev/null) || columns=0
  ((columns == 0 || columns >= wide + 38)) || wide=$((columns > 38 ? columns - 38 : 0))
  [[ -z ${NO_COLOR:-} ]] || return 0
  accent=$'\e[94m' soft=$'\e[90m' bold=$'\e[1m' bad=$'\e[91m' off=$'\e[0m'
}

say() { printf '  %s\n' "$*"; }

# One line, drawn over itself: how far it is, and what is being done.
at=''
progress() { # percent text
  local full=$(($1 * wide / 100)) drawn rest step=$1$2
  [[ -n $live ]] || step=${2%%,*}
  [[ $step != "$at" ]] || return 0
  at=$step
  [[ -n $live ]] || { say "$step"; return 0; }
  printf -v drawn '%*s' "$full" ''
  printf -v rest '%*s' "$((wide - full))" ''
  printf '\r\e[K  %s%s%s%s%s  %s' "$accent" "${drawn// /$bar}" "$soft" "${rest// /$bar}" "$off" "$2"
}

show() { progress "$@" >&3 2>/dev/null || true; }

progress_end() { [[ -z $live ]] || printf '\r\e[K'; }

stop() { # message...
  printf '\n  %s%s%s\n' "$bad" "$1" "$off" >&2
  shift
  (($# == 0)) || printf '  %s\n' "$@" >&2
  echo >&2
  exit 1
}

# --- As the person --------------------------------------------------------

# Which of these are installed. Ctrl+C does not reach it: pacman answers that
# with control codes, which would pass for a name.
installed() { setsid -w pacman -Qq "$@" 2>/dev/null; }

has() { [[ -n $(installed "$@") ]]; }

# The login screen this computer starts with, by name, or nothing. The link
# stays when its package goes.
login_screen() {
  local unit
  unit=$(readlink -e /etc/systemd/system/display-manager.service) || {
    ! compgen -G '/etc/systemd/system/*.wants/ly@*.service' >/dev/null || echo 'Ly'
    return 0
  }
  unit=${unit##*/}
  case ${unit%.service} in
    plasmalogin) echo 'Plasma Login Manager' ;;
    sddm) echo 'SDDM' ;;
    gdm) echo 'GDM' ;;
    lightdm) echo 'LightDM' ;;
    *) echo "${unit%.service}" ;;
  esac
}

# Quickshell, which draws Nova's bar and menus, goes with the Qt it was built
# for and that one's patch releases, and CachyOS can have one of the two days
# before the other. nova-update-check looks the same way; this file comes alone.
# Says both versions where they are apart, and nothing where it cannot tell.
apart() (
  # What was cut off is finished, whatever it brings.
  [[ ! -s $state/begun ]] || exit 0
  lists=$(mktemp -d) as=()
  trap 'rm -rf "$lists"' EXIT
  # Root's pacman downloads as a user that owns nothing.
  chmod 755 "$lists"
  ((EUID == 0)) || as=(fakeroot --)
  timeout 60 "${as[@]}" pacman -Sy --disable-sandbox-filesystem --dbpath "$lists" --logfile /dev/null &>/dev/null || exit 0
  found=$(pacman -Sddp --print-format '= %n %v %l' --dbpath "$lists" qt6-base quickshell 2>/dev/null) || exit 0
  qt=$(sed -nE 's/^= qt6-base ([0-9]+\.[0-9]+).*/\1/p' <<<"$found")
  url=$(sed -n 's/^= quickshell [^ ]* //p' <<<"$found")
  built=$(curl -fsS --max-time 30 "$url" 2>/dev/null | bsdtar -xOqf - .BUILDINFO 2>/dev/null |
    sed -nE 's/^installed = qt6-base-([0-9]+\.[0-9]+).*/\1/p') || true
  [[ -z $qt || -z $built || $qt == "$built" ]] || echo "$qt $built"
)

check() {
  local ID='' PRETTY_NAME='this system' free file qt='' built=''
  [[ -n $inside ]] || ((EUID != 0)) || stop 'Run this as yourself, not as root.' 'It asks for your password once, when it needs it.'
  [[ $(uname -m) == x86_64 ]] || stop "Nova needs a 64-bit Intel or AMD computer. This one is $(uname -m)."
  # shellcheck source=/dev/null
  [[ ! -r /etc/os-release ]] || . /etc/os-release
  command -v pacman >/dev/null || stop "Nova is a desktop for CachyOS, and this is $PRETTY_NAME." 'CachyOS is at https://cachyos.org'
  [[ $ID == cachyos || -n $(pacman-conf --repo-list | grep -x cachyos) ]] ||
    stop "Nova is a desktop for CachyOS, and this is $PRETTY_NAME." \
      "Arch works too once it has CachyOS's repositories: https://wiki.cachyos.org/features/optimized_repos"
  # The boot partition is not in a snapshot: a kernel put there from one would
  # find no modules after the restart.
  ! grep -qsE 'subvol=[^ ,]*/[0-9]+/snapshot([ ,]|$)' "${NOVA_CMDLINE:-/proc/cmdline}" ||
    stop 'This is a snapshot, and what is installed in it does not last.' \
      'Restore it first, with limine-snapper-restore, and run this then.'
  command -v sudo >/dev/null || stop 'This needs sudo, which is not installed.'
  free=$(df --output=avail -BM / | tail -n 1)
  ((${free//[!0-9]/} >= 3000)) || stop "There is not enough space on the disk: ${free// /}B is free, and Nova needs 3 GB." 'Free some, and run this again.'
  for file in "${files[@]}"; do [[ -r $file ]] || stop "$file cannot be read."; done
  ((${#files[@]})) || curl -fsSL --max-time 20 -o /dev/null "$site/nova.db" ||
    stop "Nova's packages cannot be reached." "Is the network on? They are at $site"
  [[ -z $live ]] || progress 0 "Looking at CachyOS's packages"
  read -r qt built < <(apart) || true
  progress_end
  [[ -z $built ]] || stop "Nova's bar and menus would not start today: CachyOS has Qt $qt, and Quickshell for Qt $built." \
    'Run this again in a day or two.'
}

plan() {
  if has nova; then
    say "${bold}Nova is on this computer already.${off} This will:"
    echo
    say '  update CachyOS and Nova (pacman -Syu)'
    say '  put back what is missing of Nova'
  else
    say "${bold}Nova${off}, a desktop for CachyOS. This will:"
    echo
    say '  update CachyOS, as before any installation (pacman -Syu)'
    ((${#files[@]})) || say "  add Nova's signed repository to /etc/pacman.conf"
    say "  install Nova and what it needs"
    [[ -n $screen ]] || ((${#extra[@]} == 0)) || say '  add an app for each everyday thing that has none here'
    if [[ -n $screen ]]; then
      say "  leave your desktop and login screen ($screen) as they are"
    else
      say "  switch on Nova's login screen, as this computer has none"
      say "  show Nova's name when the computer starts"
    fi
  fi
  echo
  [[ -z $snapshot ]] || say 'A snapshot of the system is made first.'
  say "Where it changes a setting of yours, it keeps the original. ${bold}nova remove${off} puts everything back."
}

# One question is enough: where sudo asks for the password, that is it.
agreed() {
  local answer
  [[ -z $yes ]] || return 0
  { exec 4</dev/tty; } 2>/dev/null || stop 'There is no terminal to ask on. Run it with --yes to go ahead.'
  if [[ -z $inside ]] && ! sudo -n true 2>/dev/null; then
    exec 4<&-
    prompt="Password for $(id -un) to go ahead, or Ctrl+C: "
    echo
    return 0
  fi
  printf '\n  Go ahead? [Y/n] '
  read -r answer <&4 || answer=n
  exec 4<&-
  [[ -z $answer || $answer == [yY]* ]]
}

# An installation must not be cut off. It goes on by itself as the charger is
# connected.
charger() {
  local left status
  ! systemd-ac-power || return 0
  left=$(cat "${NOVA_SYS:-/sys}"/class/power_supply/BAT*/capacity 2>/dev/null | sort -n | sed -n 1p) || true
  ((${left:-100} < 30)) || return 0
  if [[ -n $yes ]]; then
    printf '\n  The battery is at %s%%: connect the charger now.\n' "$left"
    return 0
  fi
  printf '\n  The battery is at %s%%: connect the charger, or press Return to go on without it. ' "$left"
  exec 4</dev/tty
  until systemd-ac-power; do
    status=0
    read -r -t 1 <&4 || status=$?
    ((status > 128)) || break
  done
  exec 4<&-
  echo
}

main() {
  local yes='' files=() extra=() screen snapshot='' console='' prompt status=0 root=(sudo -p)
  while (($#)); do
    case $1 in
      --yes | -y) yes=yes ;;
      --package)
        while [[ -n ${2:-} && $2 != -* ]]; do files+=("$(realpath -- "$2")"); shift; done
        ((${#files[@]})) || { echo '--package needs a file' >&2; exit 2; }
        ;;
      *) echo 'Usage: install.sh [--yes] [--package <file>...]' >&2; exit 2 ;;
    esac
    shift
  done
  looks
  echo
  trap 'printf "\n\n  Nothing was changed.\n\n"; exit 130' INT
  if [[ -d /run/archiso && -z $inside ]]; then
    onto_disk
    return
  fi
  check
  screen=$(login_screen)
  # snap-pac makes one around every pacman run.
  if [[ -e /etc/snapper/configs/root ]]; then
    if has snap-pac; then snapshot=pacman; else snapshot=snapper; fi
  fi
  # A computer with no desktop has no app for the everyday things either.
  # Each of these is one of nova's optional packages.
  if [[ -z $screen ]] && ! has nova; then
    has dolphin nautilus thunar nemo pcmanfm-qt || extra+=(nautilus gvfs-mtp gvfs-smb)
    has gwenview loupe eog imv nomacs || extra+=(loupe)
    has mpv vlc haruna celluloid showtime || extra+=(mpv mpv-mpris)
    has kate gnome-text-editor gedit mousepad || extra+=(gnome-text-editor)
    has okular evince papers zathura || extra+=(papers)
    has firefox chromium google-chrome brave-bin microsoft-edge-stable-bin vivaldi librewolf cachy-browser zen-browser-bin ||
      extra+=(firefox)
    has pipewire-jack jack2 || extra+=(pipewire-jack)
    has power-profiles-daemon tuned tlp auto-cpufreq || extra+=(power-profiles-daemon)
    extra+=(gpu-screen-recorder tesseract-data-eng)
    # Files' "Format…" for a USB stick.
    has gnome-disk-utility partitionmanager gparted || extra+=(gnome-disk-utility)
    # What the App Center would ask a password for.
    extra+=(flatpak archlinux-appstream-data)
    # An iPhone and a camera; the computer's firmware; docks on Thunderbolt.
    extra+=(gvfs-afc gvfs-gphoto2 fwupd bolt)
    mapfile -t -O "${#extra[@]}" extra < <(dictionaries)
  fi
  # Where the login opens no KWallet, apps keep their passwords in gnome-keyring.
  has nova || has kwallet-pam gnome-keyring || extra+=(gnome-keyring)
  plan
  prompt="Password for $(id -un): "
  agreed || { printf '\n  Nothing was changed.\n\n'; exit 0; }
  charger
  echo
  trap ':' INT
  # Somebody at a text login of this computer's own: the login screen can open there.
  [[ -n $yes || ${TERM:-} != linux || -n ${SSH_CONNECTION:-} ]] || console=yes
  root+=("  $prompt")
  [[ -z $inside ]] || root=()
  # All that needs root is one program, so the password is asked for once.
  "${root[@]}" bash -c "$(declare -f); $(declare -p \
    site key log state modules inside console bar wide accent soft bold bad off live files extra screen snapshot); as_root" </dev/null || status=$?
  ((status != 0)) || return 0
  ((status == 3)) || printf '\n  Nothing was changed.\n\n'
  exit 1
}

# Spelling, in the languages this computer is set to: it_IT is hunspell-it,
# and en_GB is hunspell-en_gb.
dictionaries() {
  local code known
  known=$(pacman -Slq | grep '^hunspell-') || return 0
  for code in $(sed -nE 's/^(LANG|LC_TIME)="?([a-z]+_[A-Z]+).*/\L\2/p' "${NOVA_LOCALE:-/etc/locale.conf}" 2>/dev/null | sort -u); do
    grep -xm 1 -e "hunspell-$code" <<<"$known" || grep -xm 1 -E "hunspell-${code%_*}(-comprehensive)?" <<<"$known" || true
  done
}

# --- On CachyOS's stick ---------------------------------------------------

# Its installer is done, and the system it made is on the disk. Nova goes in
# there the same way, with that system for the whole computer.
onto_disk() {
  local status=0
  trap ':' INT
  sudo bash -c "$(declare -f); $(declare -p site key log state modules yes files); on_stick" || status=$?
  ((status == 0)) || exit 1
}

on_stick() {
  export PATH=/usr/bin
  set -euo pipefail
  umask 022
  cd /
  local disks=() name kind where status=0 again=()
  looks
  disk=/run/nova-disk
  mkdir -p "$disk"
  trap 'umount -R "$disk" 2>/dev/null || umount -Rl "$disk" 2>/dev/null || true; rmdir "$disk"; rm -f "$disk.fstab"' EXIT
  trap 'printf "\n\n  Nothing was changed.\n\n"; exit 130' INT
  find_disks
  if ((${#disks[@]} == 0)); then
    while read -r name kind; do
      [[ $kind == crypto_LUKS && $(lsblk -rno TYPE "$name") != *crypt* ]] || continue
      say 'The disk is encrypted. Its password opens it.'
      cryptsetup open "$name" "luks-$(cryptsetup luksUUID "$name")" </dev/tty || stop 'The disk was not opened.'
    done < <(lsblk -rnpo NAME,FSTYPE)
    udevadm settle
    find_disks
    echo
  fi
  ((${#disks[@]})) || stop 'There is no CachyOS on a disk of this computer yet.' \
    'Install it, with No Desktop, and run this here again once the installer is done.'
  ((${#disks[@]} == 1)) || stop 'There is more than one CachyOS on this computer.' 'Start the one that is to have Nova, and run this there.'
  where=$(findmnt -rno TARGET "${disks[0]}" | grep -v '^/run/media/' | sed -n 1p) || true
  [[ -z $where ]] || stop "The system on the disk is in use still, at $where." "Let CachyOS's installer finish, and run this again."
  # The name it has for an encrypted disk.
  name=$(findmnt -rno SOURCE --tab-file "$disk.fstab" /)
  if [[ $name == /dev/mapper/* && ! -e $name ]]; then
    dmsetup rename "${disks[0]##*/}" "${name##*/}"
    udevadm settle
  fi
  mount --all --fstab "$disk.fstab" --target-prefix "$disk" && [[ -x $disk/usr/bin/pacman ]] ||
    stop 'The system on the disk cannot be opened.' 'Start it, and run this there.'
  if ((${#files[@]})); then
    mkdir -p "$disk/var/cache/nova-install"
    cp -- "${files[@]}" "$disk/var/cache/nova-install/"
    again=(--package "${files[@]/#*\//\/var\/cache\/nova-install\/}")
  fi
  [[ -z $yes ]] || again+=(--yes)
  trap ':' INT
  systemd-inhibit --what=shutdown:sleep:handle-lid-switch --who=Nova --why='Installing packages' \
    arch-chroot "$disk" env PATH=/usr/bin LC_ALL=C.UTF-8 bash -c "$(declare -f); $(declare -p site key log state modules)
      set -euo pipefail; inside=yes at=''; main \"\$@\"" nova "${again[@]}" || status=$?
  rm -rf "$disk/var/cache/nova-install"
  return "$status"
}

# Each partition with a CachyOS on it, and what that has mounted where.
find_disks() {
  local name kind folder
  while read -r name kind; do
    [[ $kind =~ ^(btrfs|ext4|xfs|f2fs)$ ]] && mount -o ro "$name" "$disk" 2>/dev/null || continue
    for folder in "$disk/@" "$disk"; do
      grep -qsx 'ID=cachyos' "$folder"/{etc,usr/lib}/os-release && cp "$folder/etc/fstab" "$disk.fstab" || continue
      disks+=("$name")
      break
    done
    umount "$disk"
  done < <(lsblk -rnpo NAME,FSTYPE)
}

# --- As root --------------------------------------------------------------

as_root() {
  # CachyOS's own mkinitcpio is in /usr/local, and only that one writes the boot menu.
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin LC_ALL=C
  set -euo pipefail
  umask 022
  cd /
  alone
  at='' doing='getting ready' job='' whole=()
  exec 3>&1 >>"$log" 2>&1
  printf '\n%s\n' "$(date)"
  begun=$(wc -l <"$log")
  trap ended EXIT
  trap interrupted INT TERM HUP
  trap : PIPE
  # Neither a logout nor a computer switched off leaves half an installation.
  [[ -n $inside || ! -d /run/systemd/system ]] || whole=(systemd-run --quiet --scope systemd-inhibit
    --what=shutdown:sleep:handle-lid-switch --who=Nova --why='Installing packages')

  show 0 'Getting ready'
  mkdir -p "$state"
  local again=() from=5 needed=(--needed)
  mend
  has nova || remember
  # For the package, which has the initramfs built with Nova's picture in it.
  if [[ -n $screen ]]; then rm -f "$state/login-screen"; else touch "$state/login-screen"; fi
  [[ $snapshot != snapper ]] || { snapper -c root create -c number -d 'before Nova' && settled; }
  if ((${#files[@]} == 0)); then
    doing="adding Nova's repository"
    repository
  fi
  doing="reading the repositories' lists"
  pacman -Sy
  doing='installing'
  # Files that went missing come back only when the package is put on again.
  ! has nova || pacman -Qkq nova || needed=()
  if ((${#again[@]})); then
    # Files of theirs are no package's yet, and would be in the way.
    ((${#files[@]} == 0)) || needed=(--overwrite '*')
    mapfile -t again < <(pacman -Qq | grep -xFf <(printf '%s\n' "${again[@]}") | grep -xFf <(pacman -Slq))
    ((${#again[@]} == 0)) || transaction 5 50 -S --overwrite '*' "${again[@]}"
    from=50
  fi
  if ((${#files[@]})); then
    transaction "$from" 60 -Su --needed "${extra[@]}"
    transaction 60 95 -U "${needed[@]}" "${files[@]}"
  else
    transaction "$from" 95 -Su "${needed[@]}" nova/nova "${extra[@]}"
  fi
  rm -f "$state/begun"
  # Where a hook failed, the boot menu may have the old kernel still.
  (($(since "$begun" 'error: command failed to execute correctly') > 0)) || let_go

  doing='finishing'
  show 96 'Finishing'
  if [[ -e $state/unfinished ]]; then
    settle
    screen_on
    rm -f "$state/login-screen"
    rm "$state/unfinished"
  else
    screen=''
  fi
  settled
  trap - EXIT
  finished >&3
  if [[ $screen == here ]]; then
    sleep 3
    systemctl start --no-block display-manager.service
  fi
}

# Nothing else installs or removes meanwhile. A lock of pacman's that nobody
# holds open is left of a run that was cut off.
alone() {
  local lock=/var/lib/pacman/db.lck
  exec 9>/run/nova-install.lock
  flock -n 9 || stop 'Nova is being installed or removed already, in another window.'
  [[ -e $lock ]] || return 0
  [[ -z $(find /proc/[0-9]*/fd -lname "$lock" 2>/dev/null) ]] ||
    stop 'Something else is installing or updating right now.' 'Let it finish, and run this again.'
  rm -f "$lock"
}

# The boot menu, on the disk at once. Around each pacman run a service writes
# it anew, with the snapshots in it, to the boot partition, a FAT: if the power
# goes before that has reached the disk, the computer does not start again.
# On a FAT sync -f alone leaves it in the disk's own memory, and the menu's
# file empty; the sync of a folder has the disk empty that too.
boot_written() {
  local folder
  for folder in /boot /efi /boot/efi; do
    [[ $(stat -f -c %T "$folder" 2>/dev/null) != msdos ]] || { sync -f "$folder" && sync "$folder"; } || true
  done
}

# And everything else, once that service is done, which goes on after pacman.
# A plain sync would wait for every stick and network drive too.
settled() {
  local i
  for ((i = 0; i < 600; i++)); do
    pgrep -f '/limine-snapper-syn[c]' >/dev/null || break
    sleep 0.1 || true
  done
  boot_written # first: it is quick, and everything else is not
  sync -f / /var || true
  boot_written
}

# With its old package pacman takes a kernel's modules away, and that kernel is
# the boot menu's until the last hooks have run: cut off in between, the
# computer would start to a root prompt and no further. So pacman is told to
# leave them, and what other packages had in there is linked aside and put back,
# without what calls it an installed kernel, until all is through. `nova update`
# does the same, and each lets go of what the other held.
hold_modules() { # what pacman is told to install
  local kernel name
  rm -rf "$modules/.held"
  echo '[options]' >"$state/pacman.conf"
  if mkdir "$modules/.held" 2>/dev/null; then
    for kernel in "$modules"/*/pkgbase; do
      [[ -e $kernel ]] || continue
      name=$(<"$kernel") kernel=${kernel%/*}
      cp -al "$kernel" "$modules/.held/" || true
      # One that is installed once more is to be replaced where it is.
      [[ " $* " != *" $name "* ]] || pacman -Qu "$name" >/dev/null 2>&1 || continue
      touch "$kernel/.held" || true
      kernel=usr/lib/modules/${kernel##*/}
      echo "NoUpgrade = $kernel/kernel/* $kernel/modules.*" >>"$state/pacman.conf"
    done
    rm -rf "$modules"/.held/*/{pkgbase,vmlinuz,build,source}
  fi
  echo 'Include = /etc/pacman.conf' >>"$state/pacman.conf"
}

put_back() { # [all]: also what another package had in there
  local kernel to
  for kernel in "$modules"/.held/*/; do
    kernel=${kernel%/} to=$modules/${kernel##*/}
    [[ -d $kernel && ! -e $to/pkgbase && (-n ${1:-} || ! -d $to/kernel) ]] || continue
    { mkdir -p "$to" && touch "$to/.held" && cp -al --update=none "$kernel/." "$to/"; } || true
  done
}

let_go() {
  local held
  for held in "$modules"/*/.held; do
    if [[ -e ${held%/*}/pkgbase ]]; then rm -f "$held"; elif [[ -e $held ]]; then rm -rf "${held%/*}"; fi
  done
}

# What the power going in the middle of an installation left: $again is to be
# installed once more, as pacman takes all of it for installed, the package
# that is half there and those whose hooks never ran.
mend() {
  local entry name version
  [[ -s $state/begun ]] || return 0
  for entry in /var/lib/pacman/local/*; do
    # pacman writes it last, and without one leaves the package half there for good.
    [[ -d $entry && ! -s $entry/desc ]] || continue
    version=${entry##*/}
    name=${version%-*-*}
    version=${version#"$name"-}
    {
      printf '%%NAME%%\n%s\n\n%%VERSION%%\n%s\n\n' "$name" "$version"
      # Nova's own needs go with it; what was here before stays as if asked for.
      grep -qxFe "$name" "$state/packages" || printf '%%REASON%%\n1\n\n'
    } >"$entry/desc"
    touch "$entry/files"
    echo "installing $name..." # to the log, which is read next, and by a run after this
  done
  mapfile -t again < <(tail -n "+$(<"$state/begun")" "$log" |
    sed -nE 's/^(re)?(installing|upgrading|downgrading) (.*)\.\.\.$/\3/p' | sort -u)
}

# What `nova remove` must know to leave everything as it was: kept from the
# first time on, and so never written over.
remember() {
  touch "$state/unfinished" "$state/extra"
  printf '%s\n' "${extra[@]}" | sort -u -o "$state/extra" - "$state/extra"
  [[ ! -s $state/packages ]] || return 0
  getent passwd | cut -d: -f1 >"$state/users"
  getent group | cut -d: -f1 >"$state/groups"
  # A folder that goes while it looks is no reason to stop. `nova remove` deletes
  # none that is deeper than this looks.
  find /var/lib /var/lib/flatpak/exports /var/cache /var/log /etc /usr/local/share -maxdepth 2 -type d \
    >"$state/folders" 2>/dev/null || true
  pacman -Qq >"$state/packages.new"
  sync "$state"/*
  mv "$state/packages.new" "$state/packages"
}

repository() {
  local dir found
  dir=$(mktemp -d)
  curl -fsSL --retry 3 --max-time 60 -o "$dir/nova.gpg" "$site/nova.gpg"
  # Only the key this script names is trusted. It has to be the one key of the
  # file: somebody else's can carry Nova's as a subkey, and answer to its name.
  found=$(gpg --homedir "$dir" --batch --with-colons --show-keys "$dir/nova.gpg" |
    awk -F: '$1 == "pub" { primary = 1 } $1 == "fpr" && primary { print $10; primary = 0 }')
  [[ $found == "$key" ]] || { echo "error: $site/nova.gpg is not Nova's key"; return 1; }
  pacman-key --add "$dir/nova.gpg"
  rm -r "$dir"
  pacman-key --lsign-key "$key"
  servers >/etc/pacman.d/nova-mirrorlist
  if ! grep -q '^# nova: begin' /etc/pacman.conf; then
    cp -a /etc/pacman.conf /etc/pacman.conf.nova
    {
      [[ -z $(tail -c 1 /etc/pacman.conf) ]] || echo
      printf '%s\n' '# nova: begin (nova remove takes these lines out)' '[nova]' 'SigLevel = Required' \
        'Include = /etc/pacman.d/nova-mirrorlist' '# nova: end'
    } >>/etc/pacman.conf.nova
    mv /etc/pacman.conf.nova /etc/pacman.conf
  fi
}

# pacman updates nothing at all while one repository's list cannot be had. So
# where Nova's server does not answer, the list it gave last does, which pacman
# keeps: CachyOS is updated all the same.
servers() {
  local db
  db=$(pacman-conf DBPath)
  printf '%s\n' "# Nova's repository. \`nova remove\` deletes this file." "Server = $site" \
    "# Where that does not answer: what it said last, so that the rest is updated." "Server = file://${db%/}/sync"
}

no_repository() {
  # Without its end the block would reach to the end of the file.
  ! grep -q '^# nova: end' /etc/pacman.conf ||
    sed -i --follow-symlinks '/^# nova: begin/,/^# nova: end/d' /etc/pacman.conf
  rm -f /etc/pacman.d/nova-mirrorlist /var/lib/pacman/sync/nova.db{,.sig}
  pacman-key --delete "$key"
}

# One pacman run, as two: the download, which may be stopped, and then the
# installation, which no Ctrl+C or closed window reaches.
transaction() { # percent from, to, pacman's operation and targets
  local from=$1 to=$2 size count start line now ran mid cache keyrings noted=0 hooks=0 status=0
  shift 2
  mid=$((from + (to - from) * 2 / 3))
  cache=$(pacman-conf CacheDir | sed -n 1p)
  # What is in the way of it, pacman says in place of the sizes.
  pacman "$@" --noconfirm --print --print-format '%s' >"$state/sizes" || { cat "$state/sizes"; return 1; }
  size=$(awk '/^[0-9]+$/ { sum += $1 } END { printf "%d", sum / 1e6 }' "$state/sizes")
  count=$(grep -cE '^[0-9]+$' "$state/sizes" || true)
  rm "$state/sizes"
  ((count)) || return 0

  if ! download "$@"; then
    # One not updated for months does not know the packagers' newer keys.
    (($(since "$line" 'error: .*(signature|invalid or corrupted|required key)') > 0)) || return 1
    doing="fetching the packagers' new keys"
    show "$from" "Fetching the packagers' new keys"
    mapfile -t keyrings < <(pacman -Qq archlinux-keyring cachyos-keyring)
    pacman -S --noconfirm --needed "${keyrings[@]}"
    settled
    download "$@"
  fi

  doing='installing'
  line=$(wc -l <"$log")
  # Where in the log it begins: that is what mend goes by after a power cut.
  [[ -s $state/begun ]] || { echo "$((line + 1))" >"$state/begun"; sync "$state/begun"; }
  # From here it is seen through. What runs beside it to show how far it is
  # hears no Ctrl+C either: one that died would end this script.
  trap '' INT TERM HUP
  hold_modules "$@"
  (trap - INT TERM HUP; exec setsid "${whole[@]}" pacman "$@" --noconfirm --config "$state/pacman.conf") &
  job=$!
  while kill -0 "$job" 2>/dev/null; do
    now=$(since "$line" '(re)?(installing|upgrading|downgrading) ')
    ((now == noted)) || sync -d "$log" || true
    put_back
    # One of the last hooks puts the new kernel into the boot menu: its modules,
    # and the list of them that the hook before makes, are on the disk by then.
    ran=$(since "$line" '\( *[0-9]+/')
    if ((ran != hooks)); then
      hooks=$ran
      put_back all
      sync -f "$modules" || true
    fi
    boot_written
    noted=$now
    if ((now == 0)); then
      show "$mid" 'Checking the packages'
    elif ((now < count)); then
      show $((mid + (to - mid) * now / count)) "Installing, $now of $count packages"
    else
      show "$to" 'Setting up'
    fi
    sleep 0.3 || true
  done
  wait "$job" || status=$?
  put_back all
  rm -rf "$modules/.held" "$state/pacman.conf"
  settled
  ((status == 0)) || return "$status"
  job=''
  trap interrupted INT TERM HUP
}

download() { # as transaction, whose numbers it goes by
  doing='downloading'
  start=$(megabytes "$cache") line=$(wc -l <"$log")
  pacman "$@" --noconfirm --downloadonly &
  job=$!
  while kill -0 "$job" 2>/dev/null; do
    now=$(($(megabytes "$cache") - start))
    ((now <= size)) || now=$size
    if (($(since "$line" 'checking ') > 0)); then
      show "$mid" 'Checking the packages'
    elif ((size > 0)); then
      show $((from + (mid - from) * now / size)) "Downloading, $now of $size MB"
    fi
    sleep 0.5 || true
  done
  wait "$job"
}

# How many lines of the log begin so, after this one.
since() { # line, pattern
  tail -n "+$(($1 + 1))" "$log" | grep -cE "^$2" || true
}

megabytes() { # of a folder that files move about in
  { du -sm "$1" 2>/dev/null || true; } | awk '{ sum = $1 } END { print sum + 0 }'
}

# What came with Nova goes with it, and works at once.
settle() {
  local came=()
  was_here() { grep -qxF "$1" "$state/packages"; }
  mapfile -t came < <(pacman -Qq | grep -xFf <(printf '%s\n' nova-keyring nova-wallpapers; cat "$state/extra") |
    grep -vxFf "$state/packages")
  ((${#came[@]} == 0)) || pacman -D --asdeps "${came[@]}"
  # A Flatpak that was used before has the sources somebody chose. Without the
  # network it is the App Center that adds this one.
  [[ " ${came[*]} " != *' flatpak '* ]] || grep -qxF /var/lib/flatpak "$state/folders" ||
    timeout 60 flatpak remote-add --system --if-not-exists flathub /usr/share/flatpak/remotes.d/flathub.flatpakrepo || true
  was_here bluez || ! has bluez || systemctl enable bluetooth.service
}

screen_on() {
  [[ -z $screen ]] || return 0
  if nova login on; then screen=nova; else
    echo 'nova login on failed'
    screen=none
  fi
}

interrupted() {
  # By INT pacman takes its lock away with it.
  [[ -z $job ]] || { kill -INT "$job" && wait "$job"; } || true
  doing='stopped'
  exit 130
}

ended() {
  local why tip='Run the same command again to go on.'
  trap - EXIT
  trap '' INT TERM HUP PIPE
  set +e
  why=$(tail -n "+$begun" "$log" |
    grep -E '^(error|curl|==> ERROR): ?|^:: .*(are in conflict|unable to satisfy|breaks dependency)| exists in filesystem' | tail -n 1)
  exec 5>&1 >&3
  progress_end
  if has nova; then
    printf '\n  %sNova is installed, but this went wrong: %s.%s\n' "$bad" "$doing" "$off"
    tip+=' Or take Nova off: nova remove'
  elif [[ $doing == stopped ]]; then
    printf '\n  Stopped.\n'
  else
    printf '\n  %sThis did not work: %s.%s\n' "$bad" "$doing" "$off"
  fi
  [[ -z $why || $doing == stopped ]] || say "$why"
  if ! has nova; then
    if [[ ! -e $state/packages || $(installed) == "$(<"$state/packages")" ]]; then
      ((${#files[@]})) || no_repository >&5
      rm -rf /var/lib/nova
      say 'Nothing of Nova is on this computer.'
    else
      say 'Some of the packages Nova needs are installed already.'
      [[ -z $snapshot ]] || say 'To go back instead, start the snapshot made before this from the boot menu.'
    fi
  fi
  say "$tip"
  say "${soft}Details: $log${off}"
  echo
  exit 3
}

# Whether the kernel that runs has its modules still: an update takes them.
same_kernel() { [[ -e $modules/$(uname -r)/pkgbase ]]; }

finished() {
  local restart='Restart the computer' ready="${bold}Nova is ready.${off}" command="${bold}reboot${off}"
  [[ -z $inside ]] || restart='Restart the computer, and take the stick out'
  progress 100 'Done'
  [[ -z $live ]] || echo
  echo
  if [[ -z $screen ]]; then
    say "Nova is up to date. What is new shows after you log in again."
  elif [[ $screen == none ]]; then
    say "${bold}Nova is installed,${off} but its login screen could not be switched on."
    say "Try it with: sudo nova login on"
  elif [[ $screen == nova && -n $inside ]]; then
    say "$ready $restart: it starts with Nova."
  elif [[ $screen == nova && -n $console ]] && same_kernel; then
    say "$ready Its login screen opens now."
    screen=here
  elif [[ $screen == nova ]]; then
    say "$ready Type $command to restart the computer, and log in."
  elif [[ -z $inside ]] && same_kernel; then
    say "$ready Log out, and choose Nova on the login screen."
  else
    say "$ready $restart. Then choose Nova on the login screen."
  fi
  echo
}

main "$@"
