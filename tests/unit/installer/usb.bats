#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export NOVA_USB_HOME="$SCRATCH/home"
  export NOVA_USB_CACHE="$SCRATCH/cache"
  export NOVA_USB_SYSROOT="$SCRATCH/sys"
  export NOVA_USB_UDEV_RULE="$SCRATCH/rules.d/90-nova-usb.rules"
  # Where the writer copies the ISO, which is root's /var/tmp.
  export NOVA_USB_ISO_COPIES="$SCRATCH/var-tmp"
  mkdir -p "$NOVA_USB_HOME" "$NOVA_USB_SYSROOT" "$SCRATCH/plan"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/installer/nova-usb"
  PLAN=$SCRATCH/plan
}

teardown() { teardown_scratch; }

GB=$((1000 * 1000 * 1000))

# lsblk -J for the disks on stdin, one per line: name size rm ro tran [model]
disks_json() {
  local name size rm ro tran model sep=
  printf '{"blockdevices":['
  while read -r name size rm ro tran model; do
    [[ $tran == null ]] || tran="\"$tran\""
    printf '%s{"name":"%s","path":"/dev/%s","size":%s,"model":"%s","serial":"S-%s","type":"disk","rm":%s,"ro":%s,"tran":%s}' \
      "$sep" "$name" "$name" "$size" "$model" "$name" "$rm" "$ro" "$tran"
    sep=,
  done
  printf ']}\n'
}

@test "stick_candidates: removable or USB disks only, never the system's own" {
  lsblk_disks() {
    disks_json <<EOF
nvme0n1 $((512 * GB)) 0 0 nvme Internal
sda $((32 * GB)) 1 0 usb SanDisk
sdb $((64 * GB)) 0 0 usb SSD
sdc $((16 * GB)) 1 1 usb Locked
sdd $((1 * GB)) 1 0 usb Tiny
mmcblk0 $((64 * GB)) 0 0 null Card
sde $((32 * GB)) 1 0 usb Booted
EOF
  }
  system_disks() { printf '%s\n' /dev/nvme0n1 /dev/sde; }
  [ "$(stick_candidates | cut -f1 | tr '\n' ' ')" = "/dev/sda /dev/sdb " ]
  [ "$(stick_candidates | awk -F'\t' '$1 == "/dev/sda" { print $3, $4 }')" = "SanDisk S-sda" ]
  # Allowing any disk lets the card reader in; the system disks stay out.
  [ "$(NOVA_USB_ALLOW_ANY=1 stick_candidates | cut -f1 | tr '\n' ' ')" = "/dev/sda /dev/sdb /dev/mmcblk0 " ]
}

@test "system_disks: each file system it runs from is looked up on its own" {
  mkdir -p "$NOVA_USB_CACHE"
  findmnt() { echo "${@: -1}" >>"$SCRATCH/asked"; }
  swapon() { :; }
  system_disks
  [ "$(paste -sd' ' "$SCRATCH/asked")" = "/ /boot /efi /boot/efi /home /usr /var /opt /srv $NOVA_USB_HOME $NOVA_USB_CACHE" ]
}

@test "disk_contents: one line per partition, with or without a label" {
  lsblk() {
    echo '{"blockdevices":[{"name":"sdb","size":"114.6G","fstype":null,"label":null,"children":[
      {"name":"sdb1","size":"114.6G","fstype":"exfat","label":"andre backups"},
      {"name":"sdb2","size":"16M","fstype":null,"label":null}]}]}'
  }
  [ "$(disk_contents /dev/sdb)" = $'sdb1  114.6G  exfat  "andre backups"\nsdb2  16M  no file system' ]
}

@test "writer_cleanup: a mount that will not let go does not stop the rest" {
  mkdir -p "$SCRATCH/work/stick" "$SCRATCH/work/iso"
  touch "$SCRATCH/rule"
  run bash -c 'source "$1"; WORK=$2/work UDEV_RULE=$2/rule
    mountpoint() { return 0; }
    umount() { return 32; }
    udevadm() { :; }
    writer_cleanup
    echo finished' _ "$REPO_ROOT/installer/nova-usb" "$SCRATCH"
  [ "$status" -eq 0 ]
  [ "$output" = finished ]
  [ ! -e "$SCRATCH/work" ] && [ ! -e "$SCRATCH/rule" ]
}

@test "stick_matches: the writer refuses a disk that changed since it was picked" {
  json=$(disks_json <<<"sda $((32 * GB)) 1 0 usb SanDisk")
  stick_matches $((32 * GB)) S-sda <<<"$json"
  fails stick_matches $((64 * GB)) S-sda <<<"$json"
  fails stick_matches $((32 * GB)) S-other <<<"$json"
  internal=$(disks_json <<<"nvme0n1 $((32 * GB)) 0 0 nvme Disk")
  fails stick_matches $((32 * GB)) S-nvme0n1 <<<"$internal"
  NOVA_USB_ALLOW_ANY=1 stick_matches $((32 * GB)) S-nvme0n1 <<<"$internal"
}

@test "while writing, the stick and its partitions are hidden from the desktop's automounter" {
  UDEV_RULE="$SCRATCH/rules.d/90-nova-usb.rules"
  udevadm() { :; }
  hide_from_desktop /dev/sdb
  grep -qx 'KERNEL=="sdb|sdb\[0-9\]\*", ENV{UDISKS_IGNORE}="1"' "$UDEV_RULE"
  # A portable stick's encrypted root, as it is opened.
  grep -qx 'ENV{DM_NAME}=="nova-usb-root", ENV{UDISKS_IGNORE}="1"' "$UDEV_RULE"
  hide_from_desktop /dev/nvme1n1
  grep -q 'KERNEL=="nvme1n1|nvme1n1p\[0-9\]\*"' "$UDEV_RULE"
  writer_cleanup
  [ ! -e "$UDEV_RULE" ]
}

@test "console_keymap: this computer's console layout, quoted or not, or nothing" {
  run console_keymap
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$NOVA_USB_SYSROOT/etc"
  printf 'KEYMAP=es\nXKBLAYOUT=es\n' >"$NOVA_USB_SYSROOT/etc/vconsole.conf"
  [ "$(console_keymap)" = es ]
  printf 'FONT=ter-v16n\nKEYMAP="de-latin1"\n' >"$NOVA_USB_SYSROOT/etc/vconsole.conf"
  [ "$(console_keymap)" = de-latin1 ]
  printf 'KEYMAP=$(reboot)\n' >"$NOVA_USB_SYSROOT/etc/vconsole.conf"
  run console_keymap
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "the installer partition: the ISO, and room to spare" {
  [ "$(installer_mib $((1200 * MiB)))" = 1388 ]
  [ "$(installer_mib $((3000 * MiB)))" = 3278 ]
}

@test "iso_has_packages: an ISO carries its packages when its repository's database is on it" {
  mkdir -p "$SCRATCH/iso/nova/repo"
  echo db >"$SCRATCH/iso/nova/repo/nova-offline.db"
  bsdtar -cf "$SCRATCH/with.iso" --format iso9660 -C "$SCRATCH/iso" .
  iso_has_packages "$SCRATCH/with.iso"
  rm "$SCRATCH/iso/nova/repo/nova-offline.db"
  bsdtar -cf "$SCRATCH/without.iso" --format iso9660 -C "$SCRATCH/iso" .
  fails iso_has_packages "$SCRATCH/without.iso"
  fails iso_has_packages "$SCRATCH/missing.iso"
}

# ------------------------------------------------------------ the wizard

# A wizard ready to run: one 32 GB stick, and an ISO.
wizard_setup() {
  ISO=$SCRATCH/nova.iso DRY=1
  head -c 1000 /dev/zero >"$ISO"
  ISO_SHA256=$(sha256sum <"$ISO") ISO_SHA256=${ISO_SHA256%% *} ISO_SIZE=1000 ISO_SIGNED=0
  stick_candidates() { printf '/dev/sdx\t%s\tCruzer\tS1\n' "$((32 * GB))"; }
  disk_contents() { echo 'sdx1  28G  exfat  "old"'; }
  mounted_partitions() { :; }
  console_keymap() { echo es; }
  # The summary checks the writer's tools are there; where this machine lacks
  # one, a stand-in at the end of PATH answers for it.
  local tool
  mkdir -p "$SCRATCH/writer-bin"
  for tool in sudo sfdisk wipefs mkfs.fat diff chroot mount umount; do
    printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/writer-bin/$tool"
    chmod +x "$SCRATCH/writer-bin/$tool"
  done
  PATH=$PATH:$SCRATCH/writer-bin
}

@test "wizard: Clean, its summary, and the plan for the writer" {
  wizard_setup
  stub_gum 0 clean
  wizard 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$MODE" = clean ]
  [ "$(plan_value "$PLAN" device)" = /dev/sdx ]
  [ "$(plan_value "$PLAN" size)" = $((32 * GB)) ]
  [ "$(plan_value "$PLAN" serial)" = S1 ]
  [ "$(plan_value "$PLAN" iso)" = "$ISO" ]
  [[ $(plan_value "$PLAN" installer_mib) =~ ^[1-9][0-9]*$ ]]
  [ "$(plan_value "$PLAN" keymap)" = es ]
  # The writer's orders and nothing else.
  [ "$(cut -d= -f1 "$PLAN/plan.env" | paste -sd' ')" = "device size serial iso iso_sha256 iso_size iso_signed installer_mib keymap" ]
  # The ISO as the wizard saw it, which the writer's own copy must be.
  [ "$(plan_value "$PLAN" iso_sha256)" = "$(sha256sum <"$ISO" | cut -d' ' -f1)" ]
  [ "$(plan_value "$PLAN" iso_size)" = 1000 ]
  [ "$(plan_value "$PLAN" iso_signed)" = 0 ]
  # The stick's list shows what is on each; the summary what is erased, and
  # how much of the stick the installer takes.
  grep -q -- 'sdx  32.0 GB  Cruzer  ·  sdx1  28G  exfat  "old"' "$GUM_LOG"
  grep -q 'Erased     sdx  32.0 GB  Cruzer' "$SCRATCH/screens"
  grep -q 'now holds sdx1' "$SCRATCH/screens"
  grep -q 'Installer  nova.iso' "$SCRATCH/screens"
  grep -q 'packages download while installing' "$SCRATCH/screens"
  grep -q 'of 32.0 GB' "$SCRATCH/screens"
  fails grep -q -- --password "$GUM_LOG"
}

@test "wizard: Esc goes back a question, and on the first one stops" {
  wizard_setup
  DRY=0
  stick_candidates() { printf '/dev/sdx\t%s\tExtreme\tS1\n' "$((64 * GB))"; }
  # stick, mode Portable, Esc on its name typed back, then Clean instead.
  stub_gum 0 portable '!1' clean sdx
  wizard 2>/dev/null
  [ "$(gum_replies_left)" = 0 ]
  [ "$MODE" = clean ]
  [ "$(grep -c '^choose .*What goes on the stick' "$GUM_LOG")" = 2 ]
  # The plan is Clean's now.
  [ -z "$(plan_value "$PLAN" mode)" ]
  stub_gum '!1'
  run wizard
  [ "$status" -eq 1 ]
  [[ $output == *"nothing was written"* ]]
}

@test "wizard: Ctrl+C stops anywhere, with nothing written" {
  wizard_setup
  stub_gum 0 '!130'
  run wizard
  [ "$status" -eq 130 ]
  [[ $output == *"nova usb stopped; nothing was written."* ]]
  [ ! -e "$PLAN/plan.env" ]
}

@test "wizard: the stick's name is typed back before anything is written" {
  wizard_setup
  DRY=0
  stub_gum 0 clean sdy sdx
  wizard 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  grep -q 'That is not sdx' "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  # Esc there goes back to the question before.
  MODE='' STICK=''
  stub_gum 0 clean '!1' '!1' '!1'
  run wizard
  [ "$status" -eq 1 ]
  [ "$(grep -c '^choose .*What goes on the stick' "$GUM_LOG")" = 2 ]
}

@test "wizard: an installer bigger than the stick is not written, and another stick may be picked" {
  wizard_setup
  stick_candidates() { printf '/dev/sdx\t%s\tCruzer\tS1\n' "$((3 * GB))"; }
  installer_mib() { echo 2900; }
  # No to going back: it ends, with nothing written.
  stub_gum 0 clean '!1'
  run wizard
  [ "$status" -eq 1 ]
  [[ $output == *"The installer is more than sdx holds."* ]]
  [[ $(said "$output") == *"the installer is more than the stick holds; nothing was written."* ]]
  [ ! -e "$PLAN/plan.env" ]
  # Yes: back to what goes on the stick, as for a portable stick too small.
  stub_gum 0 clean yes '!1'
  run wizard
  [ "$status" -eq 1 ]
  [ "$(grep -c '^choose .*What goes on the stick' "$GUM_LOG")" = 2 ]
  [ ! -e "$PLAN/plan.env" ]
}

@test "wizard: Portable leaves the questions to the installer, and the plan says it is portable" {
  wizard_setup
  stick_candidates() { printf '/dev/sdx\t%s\tExtreme\tS1\n' "$((64 * GB))"; }
  stub_gum 0 portable
  wizard 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$MODE" = portable ]
  fails grep -q -- --password "$GUM_LOG"
  [ "$(cut -d= -f1 "$PLAN/plan.env" | paste -sd' ')" = "mode device size serial iso iso_sha256 iso_size iso_signed keymap" ]
  [ "$(plan_value "$PLAN" mode)" = portable ]
  [ "$(plan_value "$PLAN" device)" = /dev/sdx ]
  [ "$(plan_value "$PLAN" keymap)" = es ]
  grep -q 'Erased     sdx  64.0 GB  Extreme' "$SCRATCH/screens"
  grep -q 'Nova       installed on it, from nova.iso' "$SCRATCH/screens"
  # Where its packages come from, as for an install: this ISO carries none.
  grep -q 'packages download while installing' "$SCRATCH/screens"
  grep -q 'Asked next your name and password' "$SCRATCH/screens"
  grep -q '14.0 GB of 64.0 GB' "$SCRATCH/screens"
  grep -q 'Nova runs as fast as the stick' "$SCRATCH/screens"
}

@test "wizard: a portable Nova needs a stick of 32 GB or more" {
  wizard_setup
  stick_candidates() { printf '/dev/sdx\t%s\tCruzer\tS1\n' "$((16 * GB))"; }
  stub_gum 0 portable '!1'
  run wizard
  [ "$status" -eq 1 ]
  [[ $output == *"A portable Nova needs a stick of 32 GB or more."* ]]
  [[ $output == *"it does not fit on the stick; nothing was written."* ]]
  [ ! -e "$PLAN/plan.env" ]
}

@test "step_mode: Clean or Portable, Clean first, then the one chosen before" {
  stub_gum portable
  step_mode 2>/dev/null
  [ "$MODE" = portable ]
  grep -q -- '--selected Clean: only the installer ' "$GUM_LOG"
  grep -q $'Clean: only the installer\tclean Portable: Nova itself, to start any PC from the stick\tportable$' "$GUM_LOG"
  stub_gum clean
  step_mode 2>/dev/null
  [ "$MODE" = clean ]
  grep -q -- '--selected Portable: Nova itself' "$GUM_LOG"
}

@test "usb_speed: the link of the USB device above the disk, and nothing off USB" {
  export NOVA_USB_SYSFS=$SCRATCH/sysfs
  local usb=$NOVA_USB_SYSFS/devices/pci0000:00/0000:00:14.0/usb2/2-1
  mkdir -p "$usb/2-1:1.0/host0/target0:0:0/0:0:0:0" "$NOVA_USB_SYSFS/block/sdx" "$NOVA_USB_SYSFS/block/nvme0n1" \
    "$NOVA_USB_SYSFS/devices/pci0000:00/0000:00:1d.0/nvme/nvme0"
  echo 480 >"$usb/speed"
  echo 0781 >"$usb/idVendor"
  echo 5000 >"$usb/../speed"
  echo 1d6b >"$usb/../idVendor"
  ln -s "$usb/2-1:1.0/host0/target0:0:0/0:0:0:0" "$NOVA_USB_SYSFS/block/sdx/device"
  ln -s "$NOVA_USB_SYSFS/devices/pci0000:00/0000:00:1d.0/nvme/nvme0" "$NOVA_USB_SYSFS/block/nvme0n1/device"
  [ "$(usb_speed /dev/sdx)" = 480 ]
  [ -z "$(usb_speed /dev/nvme0n1)" ]
  [ -z "$(usb_speed /dev/sdz)" ]
}

@test "wizard: a portable stick on a USB 2 link is called slow" {
  wizard_setup
  stick_candidates() { printf '/dev/sdx\t%s\tExtreme\tS1\n' "$((64 * GB))"; }
  usb_speed() { echo 480; }
  stub_gum 0 portable
  wizard 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  grep -q 'sdx is connected at USB 2 speed' "$SCRATCH/screens"
  usb_speed() { echo 10000; }
  MODE='' STICK=''
  stub_gum 0 portable
  wizard 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  fails grep -q 'USB 2 speed' "$SCRATCH/screens"
}

@test "installer_term: the terminal's own type when the live system knows it, else xterm-256color" {
  mkdir -p "$SCRATCH/root/usr/share/terminfo/x"
  touch "$SCRATCH/root/usr/share/terminfo/x/xterm-kitty"
  [ "$(TERM=xterm-kitty installer_term "$SCRATCH/root")" = xterm-kitty ]
  [ "$(TERM=foot installer_term "$SCRATCH/root")" = xterm-256color ]
  [ "$(TERM=../x/xterm-kitty installer_term "$SCRATCH/root")" = xterm-256color ]
  [ "$(TERM='' installer_term "$SCRATCH/root")" = xterm-256color ]
}

@test "installer_processes: what runs in the installer's root or below it, and nothing else" {
  export NOVA_USB_PROC=$SCRATCH/proc
  ROOTFS=$SCRATCH/work/root
  mkdir -p "$NOVA_USB_PROC"/{10,11,12,13,self}
  ln -s "$ROOTFS" "$NOVA_USB_PROC/10/root"
  ln -s "$ROOTFS/mnt" "$NOVA_USB_PROC/11/root"
  ln -s / "$NOVA_USB_PROC/12/root"
  ln -s "${ROOTFS}2" "$NOVA_USB_PROC/13/root"
  [ "$(installer_processes | paste -sd' ')" = "10 11" ]
}

@test "installer_down: the installer's root comes apart even when a mount will not let go" {
  WORK=$SCRATCH/work ROOTFS=$SCRATCH/work/root
  mkdir -p "$ROOTFS"
  installer_processes() { :; }
  mountpoint() { return 0; }
  umount() { echo "umount $*" >>"$SCRATCH/calls"; return 32; }
  run installer_down
  [ "$status" -eq 0 ]
  grep -qx "umount -R $ROOTFS" "$SCRATCH/calls"
  grep -qx "umount -R -l $ROOTFS" "$SCRATCH/calls"
  grep -qx "umount $WORK/lower" "$SCRATCH/calls"
}

@test "the nova-usb on a release page carries its look and wordmark inside" {
  "$REPO_ROOT/tools/inline-ui" >"$SCRATCH/nova-usb"
  bash -n "$SCRATCH/nova-usb"
  fails grep -q '^source ' "$SCRATCH/nova-usb"
  run bash -c 'source "$1"; ui_wordmark; declare -F ui_choose ui_box step_stick' _ "$SCRATCH/nova-usb"
  [ "$status" -eq 0 ]
  [ "${lines[3]}" = "$(sed -n 4p "$REPO_ROOT/theme/wordmark/nova.txt")" ]
  [[ $output == *ui_choose*ui_box*step_stick* ]]
  run bash "$SCRATCH/nova-usb" --help
  [ "$status" -eq 0 ]
  [[ $output == *"nova usb --dry-run"* ]]
  # Nova's key too, to check the release's files with on a system without it.
  [ "$(NOVA_USB_KEY=/nonexistent bash -c 'source "$1"; release_key' _ "$SCRATCH/nova-usb")" = "$(cat "$REPO_ROOT/packaging/nova-keyring/nova.gpg")" ]
}

# GitHub with one release, v1.0.0, and its package repository at
# https://packages.example.org/v1.0.0, both serving $SCRATCH/served: the
# release page has release.toml and the ISO's .sha256, the repository the rest,
# the ISO among it. `serve_release iso-on-page` has the ISO on the page, as
# releases up to 1.0.0-rc.11 did; `serve_release page` everything, as releases
# before 1.0.0-beta.6 did. Each file but the ISO is signed by the test's key,
# which stands in for Nova's.
serve_release() { # [iso-on-page | page]
  test_key
  export NOVA_USB_KEY=$TEST_KEY
  local served=$SCRATCH/served name assets=''
  local page=(release.toml release.toml.sig nova-1.0.0-x86_64.iso.sha256)
  mkdir -p "$served"
  printf 'version = "1.0.0"\nnova_repo = "https://packages.example.org/v1.0.0"\n' >"$served/release.toml"
  echo 'an ISO' >"$served/nova-1.0.0-x86_64.iso"
  (cd "$served" && sha256sum -- nova-1.0.0-x86_64.iso >nova-1.0.0-x86_64.iso.sha256)
  for name in release.toml nova-1.0.0-x86_64.iso.sha256; do test_sign "$served/$name"; done
  [[ ${1:-} != iso-on-page ]] || page+=(nova-1.0.0-x86_64.iso)
  [[ ${1:-} != page ]] || page=("$served"/*)
  for name in "${page[@]}"; do
    name=${name##*/}
    assets+="${assets:+,}{\"name\":\"$name\",\"size\":7,\"browser_download_url\":\"https://dl.example.org/$name\"}"
  done
  echo "[{\"tag_name\":\"v1.0.0\",\"draft\":false,\"prerelease\":false,\"assets\":[$assets]}]" >"$SCRATCH/releases.json"
  curl() {
    local url=${*: -1} out='' prev='' arg
    for arg; do [[ $prev != -o ]] || out=$arg; prev=$arg; done
    if [[ $1 == -fsSIL ]]; then
      [[ $url == https://packages.example.org/v1.0.0/* && -e $SCRATCH/served/${url##*/} ]] || return 22
      printf 'HTTP/2 200\r\ncontent-length: %s\r\n\r\n' "$(stat -c %s -- "$SCRATCH/served/${url##*/}")"
      return 0
    fi
    case $url in
      *'?per_page='*) cat "$SCRATCH/releases.json" ;;
      https://dl.example.org/* | https://packages.example.org/v1.0.0/*)
        echo "$url" >>"$SCRATCH/downloaded"
        [[ " $* " != *" -C "* ]] || echo "$url" >>"$SCRATCH/resumed"
        [[ -e $SCRATCH/served/${url##*/} ]] && cp -- "$SCRATCH/served/${url##*/}" "$out"
        ;;
      *) return 22 ;;
    esac
  }
}

@test "fetch_release: the release's files are Nova's, and the ISO, from beside the packages, matches its checksum" {
  serve_release
  run fetch_release
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso" ]
  [ "$(cat "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso")" = 'an ISO' ]
  [[ $output == *"Downloading the installer (7 B)"* ]]
  # The page for release.toml, the package repository for the rest.
  [ "$(paste -sd' ' "$SCRATCH/downloaded")" = "https://dl.example.org/release.toml https://dl.example.org/release.toml.sig \
https://packages.example.org/v1.0.0/nova-1.0.0-x86_64.iso.sha256 https://packages.example.org/v1.0.0/nova-1.0.0-x86_64.iso.sha256.sig \
https://packages.example.org/v1.0.0/nova-1.0.0-x86_64.iso" ]
}

@test "fetch_release: a release with its ISO on its page, up to 1.0.0-rc.11, still works" {
  serve_release iso-on-page
  run fetch_release
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso" ]
  [ "$(tail -n 1 "$SCRATCH/downloaded")" = https://dl.example.org/nova-1.0.0-x86_64.iso ]
}

@test "fetch_release_files: a selected release gets the same signature and ISO checks" {
  serve_release
  release=$(jq -c '.[0]' "$SCRATCH/releases.json")
  run fetch_release_files "$release"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso" ]
  rm -rf "$NOVA_USB_CACHE"
  echo changed >>"$SCRATCH/served/release.toml"
  run fetch_release_files "$release"
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"release.toml is not signed by Nova's key"* ]]
}

@test "fetch_release: a release from before beta.6, with everything on its page, still works" {
  serve_release page
  run fetch_release
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso" ]
  fails grep -q packages.example.org "$SCRATCH/downloaded"
}

@test "fetch_release: a file changed after it was signed stops it before the ISO" {
  serve_release
  sed -i 's/^[0-9a-f]*/0000/' "$SCRATCH/served/nova-1.0.0-x86_64.iso.sha256"
  run fetch_release
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"nova-1.0.0-x86_64.iso.sha256 is not signed by Nova's key"* ]]
  [ ! -e "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso.sha256" ]
  fails grep -q '/nova-1.0.0-x86_64.iso$' "$SCRATCH/downloaded"
}

@test "fetch_release: a release whose files are not signed is not used" {
  serve_release
  rm "$SCRATCH/served/release.toml.sig"
  sed -i 's/,{"name":"release.toml.sig"[^}]*}//; s/{"name":"release.toml.sig"[^}]*},//' "$SCRATCH/releases.json"
  run fetch_release
  [ "$status" -ne 0 ]
  [[ $output == *"has no release.toml.sig"* ]]
  [ ! -e "$SCRATCH/downloaded" ]
}

@test "fetch_release: a signature by some other key is refused" {
  serve_release
  export NOVA_USB_KEY=$SCRATCH/other-key.asc
  GNUPGHOME=$SCRATCH/gnupg-other
  mkdir -m 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'Other <other@example.org>' ed25519 sign never 2>/dev/null
  gpg --batch --armor --export >"$NOVA_USB_KEY"
  gpgconf --kill all
  run fetch_release
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"release.toml is not signed by Nova's key"* ]]
}

# B8 of the security sweep of 2026-12-04: the writer, as root, mounted the
# ISO where the wizard had checked it as the account, minutes before, and a
# Flatpak app given the cache folder could have changed it meanwhile; in
# portable mode root then runs the ISO's installer. Root copies it into a
# folder of its own and checks that copy, and mounts nothing else.

# What nova-usb said with no spaces at all. It wraps what it says at 64
# columns, a path longer than that broken where it gets there, which a
# TMPDIR longer than about 13 characters makes of the tests' paths: a path
# is looked for in this, with the spaces of what is looked for taken out
# too (${want// /}).
unspaced() { said "$1" | tr -d ' '; }

# checked_iso as the writer runs it, in a shell of its own that cleans up as
# the writer's does, within the seconds given (60): what it said, and its
# status, as run gives them.
check_as_writer() { # [seconds]
  run timeout "${1:-60}" bash -c 'source "$1"; trap writer_cleanup EXIT; checked_iso "$2"; echo "checked: $ISO_CHECKED"' _ \
    "$REPO_ROOT/installer/nova-usb" "$PLAN"
}

# A release's ISO from fetch_release, and the plan the wizard writes for it.
release_plan() {
  serve_release
  ISO=$(fetch_release 2>/dev/null)
  HASH=$(listed_sha256 "$ISO.sha256" "${ISO##*/}")
  write_plan_env "$PLAN" device=/dev/sdx "size=$((32 * GB))" "iso=$ISO" "iso_sha256=$HASH" "iso_size=$(stat -c %s "$ISO")" iso_signed=1
}

@test "the writer's ISO is a copy of root's own, checked there against the hash the wizard saw and Nova's signature" {
  release_plan
  [[ $HASH =~ ^[0-9a-f]{64}$ ]]
  checked_iso "$PLAN" 2>/dev/null
  [[ $ISO_CHECKED == "$NOVA_USB_ISO_COPIES"/nova-usb-iso.*/nova-1.0.0-x86_64.iso ]]
  [ "$(stat -c %a "${ISO_CHECKED%/*}")" = 700 ]
  cmp "$ISO" "$ISO_CHECKED"
  # What the account changes afterwards is not what is mounted.
  echo trojan >"$ISO"
  [ "$(cat "$ISO_CHECKED")" = 'an ISO' ]
  # The copy goes with the writer.
  writer_cleanup
  [ ! -e "${ISO_CHECKED%/*}" ]
  # --iso's ISO, which nothing signed, is held to the hash alone.
  write_plan_env "$PLAN" "size=$((32 * GB))" "iso=$SCRATCH/served/nova-1.0.0-x86_64.iso" "iso_sha256=$HASH" \
    "iso_size=$(stat -c %s "$SCRATCH/served/nova-1.0.0-x86_64.iso")" iso_signed=0
  check_as_writer
  [ "$status" -eq 0 ]
  [[ ${lines[-1]} == "checked: $NOVA_USB_ISO_COPIES"/nova-usb-iso.*/nova.iso ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
}

@test "an ISO that changed, or was swapped for a link or a FIFO, after the wizard checked it is never mounted" {
  release_plan
  cp "$ISO" "$SCRATCH/good.iso"
  # Changed: a release's file that no longer matches its .sha256.
  echo trojan >"$ISO"
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"nova-1.0.0-x86_64.iso changed since it was checked; nothing was written"* ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  # A link to a file that matches: copied as the link, and refused.
  rm "$ISO"
  ln -s "$SCRATCH/good.iso" "$ISO"
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"is not a file; nothing was written"* ]]
  # A FIFO: refused at once, never read.
  rm "$ISO"
  mkfifo "$ISO"
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"is not a file; nothing was written"* ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  # --iso's: a hash that is not the wizard's.
  write_plan_env "$PLAN" "size=$((32 * GB))" "iso=$SCRATCH/good.iso" "iso_sha256=$(printf 0%.0s {1..64})" \
    "iso_size=$(stat -c %s "$SCRATCH/good.iso")" iso_signed=0
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"good.iso changed since it was checked"* ]]
}

@test "a release's ISO whose .sha256 changed, or was signed by another key, is never mounted" {
  release_plan
  local other
  # Another ISO and its .sha256, whose old signature no longer fits.
  echo 'another ISO' >"$ISO"
  (cd "${ISO%/*}" && sha256sum -- "${ISO##*/}" >"${ISO##*/}.sha256")
  write_plan_env "$PLAN" device=/dev/sdx "size=$((32 * GB))" "iso=$ISO" "iso_sha256=$(sha256sum <"$ISO" | cut -d' ' -f1)" \
    "iso_size=$(stat -c %s "$ISO")" iso_signed=1
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"nova-1.0.0-x86_64.iso.sha256 is not signed by Nova's key; nothing was written"* ]]
  # Signed again, by a key that is not Nova's.
  other=$SCRATCH/gnupg-other
  mkdir -m 700 "$other"
  GNUPGHOME=$other gpg --batch --quiet --passphrase '' --quick-gen-key 'Other <other@example.org>' ed25519 sign never 2>/dev/null
  GNUPGHOME=$other gpg --batch --quiet --yes --detach-sign --output "$ISO.sha256.sig" -- "$ISO.sha256"
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"is not signed by Nova's key"* ]]
  # Nova's signature, on a .sha256 that names another ISO than the plan's.
  test_sign "$ISO.sha256"
  write_plan_env "$PLAN" device=/dev/sdx "size=$((32 * GB))" "iso=$ISO" "iso_sha256=$(printf 0%.0s {1..64})" \
    "iso_size=$(stat -c %s "$ISO")" iso_signed=1
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"names another ISO than the one checked before"* ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
}

# N2 of the review of 2026-12-04: root hashed whatever it found in the ISO's
# place, for as long as that took, a sparse file of a terabyte for hours.
# The plan has the size the wizard saw, and a copy of another size is
# refused before it is read; so is a plan whose ISO the stick cannot hold.
@test "an ISO of another size than the wizard saw is refused before root reads it, a sparse terabyte at once" {
  release_plan
  local size
  size=$(stat -c %s "$ISO")
  rm "$ISO"
  truncate -s 1T "$ISO"
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"nova-1.0.0-x86_64.iso changed since it was checked; nothing was written"* ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  write_plan_env "$PLAN" device=/dev/sdx "size=$((size - 1))" "iso=$ISO" "iso_sha256=$HASH" "iso_size=$size" iso_signed=1
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"nova-1.0.0-x86_64.iso is more than the stick holds; nothing was written"* ]]
  # A plan without the size is no plan.
  write_plan_env "$PLAN" device=/dev/sdx "size=$((32 * GB))" "iso=$ISO" "iso_sha256=$HASH" iso_signed=1
  check_as_writer
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"the plan is incomplete"* ]]
}

# W2 of the review of 2026-12-04: cp -RP looked at the ISO first and opened
# it after, so a FIFO swapped in between held the writer until something
# wrote to it (10 of the review's 40 racing writers). The writer opens it
# without waiting for anything: a FIFO, a link or a folder swapped in as it
# copies gives nothing to mount, and a file the account holds a lease on,
# which held cp's open in the same way, every time, is refused at once.
@test "the writer waits for nothing the account hands it: an ISO swapped as it is copied, or held by a lease, is refused at once" {
  release_plan
  cp "$ISO" "$SCRATCH/good.iso"
  # A lease: cp waited out the kernel's 45 seconds.
  hold_lease "$ISO"
  SECONDS=0
  check_as_writer 30
  kill "$LEASE_PID"
  [ "$status" -eq 1 ]
  want="could not copy $ISO"
  [[ $(unspaced "$output") == *"${want// /}"* ]]
  ((SECONDS < 10))
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  mkdir -p "$SCRATCH/stubs"
  local kind
  for kind in fifo link folder; do
    rm -f "$ISO"
    cp "$SCRATCH/good.iso" "$ISO"
    # The swap comes after the writer looked, as dd starts its copy.
    cat >"$SCRATCH/stubs/dd" <<STUB
#!/bin/bash
if [[ \$* == *of=*/nova-usb-iso.*/nova-1.0.0-x86_64.iso\ * ]]; then
  /usr/bin/rm -f -- "$ISO"
  case $kind in
    fifo) /usr/bin/mkfifo -- "$ISO" ;;
    link) /usr/bin/ln -s -- "$SCRATCH/good.iso" "$ISO" ;;
    folder) /usr/bin/mkdir -- "$ISO" && /usr/bin/cp -- "$SCRATCH/good.iso" "$ISO/" ;;
  esac
fi
exec /usr/bin/dd "\$@"
STUB
    chmod +x "$SCRATCH/stubs/dd"
    PATH=$SCRATCH/stubs:$PATH check_as_writer
    [ "$status" -eq 1 ]
    [[ $(said "$output") == *"nothing was written"* ]]
    [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  done
}

# recheck164 (2026-12-05): what the writer checks a release's ISO against,
# its .sha256 and that file's signature, is root's own copy of each too.
# Either swapped for a FIFO, a link or a folder as root copies it is
# refused at once; either, or the ISO, changed once root has its copies
# changes nothing of what is checked.
@test "the writer checks a release's ISO against its own copies of the .sha256 and its signature, whatever becomes of theirs" {
  release_plan
  local file kind f
  mkdir -p "$SCRATCH/stubs" "$SCRATCH/kept"
  cp "$ISO.sha256" "$ISO.sha256.sig" "$SCRATCH/kept/"
  for file in "$ISO.sha256" "$ISO.sha256.sig"; do
    for kind in fifo link folder; do
      for f in "$ISO.sha256" "$ISO.sha256.sig"; do
        if [[ -d $f && ! -L $f ]]; then rmdir -- "$f"; else rm -f -- "$f"; fi
        cp "$SCRATCH/kept/${f##*/}" "$f"
      done
      # The swap comes after the writer looked, as dd starts its copy.
      cat >"$SCRATCH/stubs/dd" <<STUB
#!/bin/bash
if [[ \$* == *of=*/nova-usb-iso.*/${file##*/}\ * ]]; then
  /usr/bin/rm -f -- "$file"
  case $kind in
    fifo) /usr/bin/mkfifo -- "$file" ;;
    link) /usr/bin/ln -s -- "$SCRATCH/kept/${file##*/}" "$file" ;;
    folder) /usr/bin/mkdir -- "$file" ;;
  esac
fi
exec /usr/bin/dd "\$@"
STUB
      chmod +x "$SCRATCH/stubs/dd"
      PATH=$SCRATCH/stubs:$PATH check_as_writer 20
      [ "$status" -eq 1 ]
      [[ $(said "$output") == *"nothing was written"* ]]
      [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
    done
  done
  for f in "$ISO.sha256" "$ISO.sha256.sig"; do
    if [[ -d $f && ! -L $f ]]; then rmdir -- "$f"; else rm -f -- "$f"; fi
    cp "$SCRATCH/kept/${f##*/}" "$f"
  done
  # Once root has its copies, the account names another ISO, signs it with
  # nothing, and changes the ISO: what root checks is what it copied.
  cat >"$SCRATCH/stubs/dd" <<STUB
#!/bin/bash
/usr/bin/dd "\$@" || exit
if [[ \$* == *of=*/nova-usb-iso.*/${ISO##*/}.sha256.sig\ * ]]; then
  printf '%064d  %s\\n' 0 "${ISO##*/}" >"$ISO.sha256"
  echo junk >"$ISO.sha256.sig"
  echo trojan >"$ISO"
fi
STUB
  PATH=$SCRATCH/stubs:$PATH check_as_writer 20
  [ "$status" -eq 0 ]
  [[ ${lines[-1]} == "checked: $NOVA_USB_ISO_COPIES"/nova-usb-iso.*/${ISO##*/} ]]
  [ "$(cat "$ISO")" = trojan ]
}

# N1 of the review of 2026-12-04: a writer killed before its cleanup ran
# (SIGKILL, a power cut) left its copy of the ISO, gigabytes, in /var/tmp.
# Each writer locks its folder while it runs, and the next takes away every
# such folder that no writer holds and that has not changed for ten
# minutes, and nothing else.
@test "the copy a killed writer left behind is taken away by the next writer, and one a running writer holds is not" {
  release_plan
  local left held other young holder i
  run bash -c 'source "$1"; trap writer_cleanup EXIT; checked_iso "$2"; echo "$ISO_COPY_DIR"; kill -KILL $$' _ \
    "$REPO_ROOT/installer/nova-usb" "$PLAN"
  left=${lines[-1]}
  [[ $left == "$NOVA_USB_ISO_COPIES"/nova-usb-iso.* && -f $left/nova-1.0.0-x86_64.iso ]]
  # A running writer's, which it holds; one of another mode, which no
  # writer made; a link to the left one; and one made a minute ago, which
  # its writer may be about to lock.
  held=$(mktemp -d -p "$NOVA_USB_ISO_COPIES" nova-usb-iso.XXXXXX)
  other=$(mktemp -d -p "$NOVA_USB_ISO_COPIES" nova-usb-iso.XXXXXX)
  young=$(mktemp -d -p "$NOVA_USB_ISO_COPIES" nova-usb-iso.XXXXXX)
  chmod 0755 "$other"
  ln -s "$left" "$NOVA_USB_ISO_COPIES/nova-usb-iso.link"
  touch -d '-11 minutes' "$left" "$held" "$other"
  touch -d '-1 minute' "$young"
  flock -w 10 "$held" sleep 300 3>&- &
  holder=$!
  for ((i = 0; i < 100; i++)); do
    flock -n "$held" true || break
    sleep 0.05
  done
  ((i < 100))
  check_as_writer
  kill "$holder"
  [ "$status" -eq 0 ]
  [ ! -e "$left" ]
  [ -d "$held" ]
  [ -d "$other" ]
  [ -L "$NOVA_USB_ISO_COPIES/nova-usb-iso.link" ]
  [ -d "$young" ]
  # The new writer's own went at its end.
  [ "$(ls -A "$NOVA_USB_ISO_COPIES" | wc -l)" -eq 4 ]
}

# The recheck of 2026-12-05: a writer stopped hard (the power went) left its
# copy, 3.7 GB, in /var/tmp until the next nova usb, and every snapshot of
# / that pacman took meanwhile kept it as long as it was kept. At boot no
# writer runs, and systemd-tmpfiles takes such folders away then, and
# never else (a pacman hook's run, say, while a writer copies).
@test "a copy a writer stopped hard left in /var/tmp goes at the next boot, and only then" {
  command -v systemd-tmpfiles >/dev/null || needs systemd-tmpfiles
  local root=$SCRATCH/root copies left
  # Where the writer makes its folder, and the name it gives it.
  copies=$(sed -nE 's/^ISO_COPIES=\$\{NOVA_USB_ISO_COPIES:-(\/[^}]+)\}$/\1/p' "$REPO_ROOT/installer/nova-usb")
  [ "$copies" = /var/tmp ]
  grep -qF 'mktemp -d -p "$ISO_COPIES" nova-usb-iso.XXXXXX' "$REPO_ROOT/installer/nova-usb"
  mkdir -p "$root$copies/other" "$root/etc/sudoers.d"
  left=$(mktemp -d -p "$root$copies" nova-usb-iso.XXXXXX)
  echo an ISO >"$left/nova-1.0.0-x86_64.iso"
  systemd-tmpfiles --remove --root="$root" "$REPO_ROOT/data/systemd/tmpfiles.d/nova.conf"
  [ -f "$left/nova-1.0.0-x86_64.iso" ]
  systemd-tmpfiles --boot --remove --root="$root" "$REPO_ROOT/data/systemd/tmpfiles.d/nova.conf"
  [ ! -e "$left" ]
  [ -d "$root$copies/other" ]
}

# The recheck of 2026-12-05: a writer's folder is there a moment before it
# holds the lock on it, and a second writer starting in that moment took it
# away as a killed writer's, so the first one failed.
@test "a second writer starting as the first makes its folder leaves that folder alone" {
  release_plan
  mkdir -p "$SCRATCH/stubs"
  # The second writer runs as the first's mktemp returns, before its flock.
  cat >"$SCRATCH/stubs/mktemp" <<STUB
#!/bin/bash
dir=\$(/usr/bin/mktemp "\$@") || exit
if [[ \$dir == */nova-usb-iso.* && ! -e "$SCRATCH/second" ]]; then
  : >"$SCRATCH/second"
  /usr/bin/bash -c 'source "\$1"; trap writer_cleanup EXIT; checked_iso "\$2"; echo "second: \$ISO_CHECKED"' _ \
    "$REPO_ROOT/installer/nova-usb" "$PLAN" >"$SCRATCH/second" 2>&1
fi
printf '%s\n' "\$dir"
STUB
  chmod +x "$SCRATCH/stubs/mktemp"
  PATH=$SCRATCH/stubs:$PATH check_as_writer
  [[ $(cat "$SCRATCH/second") == *"second: $NOVA_USB_ISO_COPIES"/nova-usb-iso.*/nova-1.0.0-x86_64.iso ]]
  [ "$status" -eq 0 ]
  [[ ${lines[-1]} == "checked: $NOVA_USB_ISO_COPIES"/nova-usb-iso.*/nova-1.0.0-x86_64.iso ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
}

# W5 of the review of 2026-12-04: the writer's copy of the ISO shares no
# blocks with it, as cp's reflink did on btrfs, so it needs the ISO's size
# free in /var/tmp. A disk without that room is said before the first
# question, and again by the writer before it copies, never as a failed
# copy halfway.
@test "without room in /var/tmp for the ISO's copy, nova usb says so before it asks or copies anything" {
  release_plan
  mkdir -p "$NOVA_USB_ISO_COPIES" "$SCRATCH/stubs"
  printf '#!/bin/bash\n[[ $* == *"$NOVA_USB_ISO_COPIES"* ]] || exec /usr/bin/df "$@"\nprintf "%%s\\n" Avail 1\n' >"$SCRATCH/stubs/df"
  chmod +x "$SCRATCH/stubs/df"
  PATH=$SCRATCH/stubs:$PATH check_as_writer
  [ "$status" -eq 1 ]
  want="nova usb copies the ISO into $NOVA_USB_ISO_COPIES before it writes the stick, which needs"
  [[ $(unspaced "$output") == *"${want// /}"*"andithas1B;nothingwaswritten."* ]]
  [ -z "$(ls -A "$NOVA_USB_ISO_COPIES")" ]
  # The wizard's own check, as main makes it once it has the ISO.
  run env PATH="$SCRATCH/stubs:$PATH" bash -c 'source "$1"; check_room "$2"' _ "$REPO_ROOT/installer/nova-usb" "$(stat -c %s "$ISO")"
  [ "$status" -eq 1 ]
  [[ $(said "$output") == *"and it has 1 B; nothing was written."* ]]
  # With room, nothing is said.
  run bash -c 'source "$1"; check_room 1' _ "$REPO_ROOT/installer/nova-usb"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# review189: a writer run as the account said to run "sudo nova-usb write
# <plan>", a name sudo no longer finds, as root's PATH (secure_path) has no
# /usr/lib/nova/bin, and that a copy from a release's page never had. It
# names this file by its full path instead, however it was started.
@test "a writer run as you names the command that runs it as root by this file's full path" {
  said() { sed -E 's/\x1b\[[0-9;]*m//g' <<<"$output" | tr -s ' \n' '  ' | sed -E 's/^ //; s/ $//'; }
  run bash "$REPO_ROOT/installer/nova-usb" write "$PLAN"
  [ "$status" -eq 1 ]
  [[ $(said) == *"the writer runs as root: sudo bash $(realpath "$REPO_ROOT/installer/nova-usb") write <plan>" ]]
  # The release page's copy, in a folder with a space in its name, run from
  # there by its bare name, as docs/install.md has it.
  mkdir "$SCRATCH/Down loads"
  "$REPO_ROOT/tools/inline-ui" >"$SCRATCH/Down loads/nova-usb"
  cd "$SCRATCH/Down loads"
  run bash nova-usb write-portable "$PLAN"
  [ "$status" -eq 1 ]
  [[ $(said) == *"the writer runs as root: sudo bash $(printf %q "$(realpath nova-usb)") write-portable <plan>" ]]
  fails grep -q 'sudo nova-usb' <<<"$output"
}

# What runs as root can only be read here: each writer checks its copy
# before it touches the stick, and mounts that copy alone.
@test "the writers mount no ISO but the copy checked_iso checked" {
  local writer body
  for writer in write_stick write_portable; do
    body=$(declare -f "$writer")
    grep -q 'checked_iso "$plan"' <<<"$body"
    # checked first, then the stick.
    [ "$(grep -nE 'checked_iso|check_stick' <<<"$body" | cut -d: -f2- | sed -E 's/^ +//; s/ .*//' | paste -sd' ')" = "checked_iso check_stick" ]
  done
  [ "$(declare -f write_stick | grep -cE 'mount .*loop')" -eq 1 ]
  declare -f write_stick | grep -qE 'mount -o loop,ro -- "\$ISO_CHECKED"'
  declare -f write_portable | grep -qE 'installer_up "\$ISO_CHECKED"'
  # installer_up mounts the ISO it is given, and the live system inside it.
  [ "$(declare -f installer_up | grep -cE 'mount .*loop')" -eq 2 ]
  declare -f installer_up | grep -qE 'mount -o loop,ro -- "\$1"'
  fails grep -qE '\$\{?iso\}?' <<<"$(declare -f write_stick write_portable)"
}

@test "fetch_release: a link an app put at a part's name or a file's is never written through, and no part is resumed" {
  serve_release
  local dir=$NOVA_USB_CACHE/v1.0.0 name
  printf 'mine\n' >"$SCRATCH/bashrc"
  mkdir -p "$dir"
  # At the names a download's part once had, and at a file's own.
  for name in release.toml release.toml.sig nova-1.0.0-x86_64.iso.sha256 nova-1.0.0-x86_64.iso; do
    ln -s "$SCRATCH/bashrc" "$dir/$name.part"
  done
  ln -s "$SCRATCH/bashrc" "$dir/release.toml.sig"
  run fetch_release
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$dir/nova-1.0.0-x86_64.iso" ]
  [ "$(cat "$SCRATCH/bashrc")" = mine ]
  [ ! -L "$dir/release.toml.sig" ]
  [ "$(cat "$dir/nova-1.0.0-x86_64.iso")" = 'an ISO' ]
  [ ! -e "$SCRATCH/resumed" ]
  # An older nova usb's parts, links or files, are gone.
  [ -z "$(find "$dir" -name '*.part')" ]
  printf 'half an ISO' >"$dir/nova-1.0.0-x86_64.iso.part"
  run fetch_release
  [ "$status" -eq 0 ]
  [ ! -e "$dir/nova-1.0.0-x86_64.iso.part" ]
  # Nothing of the writing left beside them; a part of a download killed
  # midway, of a process that is gone, goes at the next.
  [ -z "$(find "$dir" -name '.nova-*')" ]
  : >"$dir/.nova-999999999-1.part"
  rm "$dir/nova-1.0.0-x86_64.iso"
  run fetch_release
  [ "$status" -eq 0 ]
  [ -z "$(find "$dir" -name '.nova-*')" ]
}

@test "fetch_release: once the ISO is checked, an older release's folder goes, and nothing else" {
  serve_release
  local older=$NOVA_USB_CACHE/v0.9.0-rc.1
  mkdir -p "$older" "$SCRATCH/elsewhere" "$NOVA_USB_CACHE/notes"
  echo 'an older ISO' >"$older/nova-0.9.0-rc.1-x86_64.iso"
  printf 'mine\n' >"$SCRATCH/elsewhere/file"
  ln -s "$SCRATCH/elsewhere" "$older/link"
  # A link named as a release, and a folder that is not one's, stay.
  ln -s "$SCRATCH/elsewhere" "$NOVA_USB_CACHE/v0.8.0"
  run fetch_release
  [ "$status" -eq 0 ]
  [ ! -e "$older" ]
  [ "$(cat "$SCRATCH/elsewhere/file")" = mine ]
  [ -L "$NOVA_USB_CACHE/v0.8.0" ]
  [ -d "$NOVA_USB_CACHE/notes" ]
  [ "$(cat "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso")" = 'an ISO' ]
  # Not before: a download that fails leaves the older one.
  mkdir "$older"
  echo 'an older ISO' >"$older/nova-0.9.0-rc.1-x86_64.iso"
  echo 'another ISO' >"$SCRATCH/served/nova-1.0.0-x86_64.iso"
  rm "$NOVA_USB_CACHE/v1.0.0/nova-1.0.0-x86_64.iso"
  run fetch_release
  [ "$status" -ne 0 ]
  [ -e "$older/nova-0.9.0-rc.1-x86_64.iso" ]
}

@test "fetch_release: a link in place of the release's folder, or of one above it, is never written through" {
  serve_release
  mkdir -p "$SCRATCH/victim" "$NOVA_USB_CACHE"
  ln -s "$SCRATCH/victim" "$NOVA_USB_CACHE/v1.0.0"
  run fetch_release
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"a link is in its way"* ]]
  [ -z "$(ls -A "$SCRATCH/victim")" ]
  # The cache's own folders, nova and usb, likewise.
  unset NOVA_USB_CACHE
  export XDG_CACHE_HOME=$SCRATCH/xdg-cache
  # shellcheck source=/dev/null
  source "$REPO_ROOT/installer/nova-usb"
  mkdir -p "$XDG_CACHE_HOME/nova"
  ln -s "$SCRATCH/victim" "$XDG_CACHE_HOME/nova/usb"
  run fetch_release
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$SCRATCH/victim")" ]
  # The cache itself, the user's own, is followed where it is a link.
  rm "$XDG_CACHE_HOME/nova/usb"
  mv "$XDG_CACHE_HOME" "$SCRATCH/elsewhere"
  ln -s "$SCRATCH/elsewhere" "$XDG_CACHE_HOME"
  run fetch_release
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$XDG_CACHE_HOME/nova/usb/v1.0.0/nova-1.0.0-x86_64.iso" ]
  [ "$(cat "$SCRATCH/elsewhere/nova/usb/v1.0.0/nova-1.0.0-x86_64.iso")" = 'an ISO' ]
  [ "$(stat -c %a "$SCRATCH/elsewhere/nova/usb")" = 700 ]
}
