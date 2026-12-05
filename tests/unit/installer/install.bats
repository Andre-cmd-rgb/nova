#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export NOVA_INSTALLER_SHARE="$SCRATCH/share"
  export NOVA_CPUINFO="$SCRATCH/cpuinfo"
  export NOVA_MEMINFO="$SCRATCH/meminfo"
  export NOVA_PCI_DEVICES_PATH="$SCRATCH/pci"
  export NOVA_OFFLINE_REPO="$SCRATCH/repo"
  export NOVA_RELEASE_FILE="$SCRATCH/release.toml"
  export NOVA_ZONEINFO="$SCRATCH/zoneinfo"
  export NOVA_EFI_PATH="$SCRATCH/efi"
  # The computer's DMI fields: none, unless a test gives some.
  export NOVA_DMI_PATH="$SCRATCH/dmi"
  mkdir -p "$NOVA_INSTALLER_SHARE/hardware" "$NOVA_PCI_DEVICES_PATH" "$NOVA_EFI_PATH/efivars" "$NOVA_DMI_PATH"
  cp "$REPO_ROOT/installer/packages" "$NOVA_INSTALLER_SHARE/packages"
  # The hardware helpers and the profiles' files, those tools/build-iso puts
  # on the stick: the helpers by its install lines, the profiles' by its own
  # find, run here.
  local from to find file
  while read -r from to; do
    cp "$REPO_ROOT/$from" "$NOVA_INSTALLER_SHARE/hardware/$to"
  done < <(sed -nE 's|^install -Dm[0-7]+ "\$root/([^"]+)" "\$share/hardware/([^"/]+)"$|\1 \2|p' "$REPO_ROOT/tools/build-iso")
  find=$(sed -n 's|^done < <(cd "\$root/data/hardware/profiles" \&\& \(find .*\))$|\1|p' "$REPO_ROOT/tools/build-iso")
  [[ $find == find* ]]
  while IFS= read -r -d '' file; do
    install -Dm644 "$REPO_ROOT/data/hardware/profiles/$file" "$NOVA_INSTALLER_SHARE/hardware/profiles/$file"
  done < <(cd "$REPO_ROOT/data/hardware/profiles" && eval "$find")
  # shellcheck source=/dev/null
  source "$REPO_ROOT/installer/nova-install"
}

teardown() { teardown_scratch; }

GiB=$((1024 * 1024 * 1024))

# On the stick nova-install sources what it shares from its share
# (/usr/share/nova-installer), where tools/build-iso puts it: each by name,
# the install-*.bash stages by their glob.
@test "tools/build-iso puts on the stick each file the installer sources from its share" {
  local file missing=()
  for file in $(sed -nE 's|^[[:space:]]*source "\$SHARE/([^"]+)"$|\1|p' "$REPO_ROOT/installer/nova-install"); do
    [[ $file == install-*.bash && -f $REPO_ROOT/installer/$file ]] && continue
    grep -qF "\"\$share/$file\"" "$REPO_ROOT/tools/build-iso" || missing+=("$file")
  done
  grep -qF 'for stage in "$root"/installer/install-*.bash; do' "$REPO_ROOT/tools/build-iso" || missing+=(install-*.bash)
  [ "${#missing[@]}" -eq 0 ] || { printf 'not on the stick: %s\n' "${missing[@]}"; false; }
}
V3_FLAGS="flags : fpu sse avx avx2 bmi1 bmi2 f16c fma abm movbe xsave"

pci() { # name class vendor device
  mkdir -p "$NOVA_PCI_DEVICES_PATH/$1"
  echo "$2" >"$NOVA_PCI_DEVICES_PATH/$1/class"
  echo "$3" >"$NOVA_PCI_DEVICES_PATH/$1/vendor"
  echo "$4" >"$NOVA_PCI_DEVICES_PATH/$1/device"
}

# lsblk -J for the disks on stdin, one per line: name size rm ro tran [model]
disks_json() {
  local name size rm ro tran model sep=
  printf '{"blockdevices":['
  while read -r name size rm ro tran model; do
    [[ $tran == null ]] || tran="\"$tran\""
    printf '%s{"name":"%s","path":"/dev/%s","size":%s,"model":"%s","serial":null,"type":"disk","rm":%s,"ro":%s,"tran":%s}' \
      "$sep" "$name" "$name" "$size" "$model" "$rm" "$ro" "$tran"
    sep=,
  done
  printf ']}\n'
}

# mkarchiso copies the image's files without their modes: each that is run
# is named in profiledef.sh, or it is not one there.
@test "the stick: every program tools/build-iso puts on it is run as one" {
  local path checked=0 wrong=()
  while read -r path; do
    checked=$((checked + 1))
    grep -qF "[\"$path\"]=\"0:0:755\"" "$REPO_ROOT/installer/iso/profiledef.sh" || wrong+=("$path")
  done < <(sed -nE 's|^install -Dm755 "[^"]+" "\$(airootfs\|share)(/[^"]+)"$|\1 \2|p' "$REPO_ROOT/tools/build-iso" |
    sed -E 's|^airootfs ||; s|^share |/usr/share/nova-installer|')
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # nova-install and the hardware helpers.
  [ "$checked" -ge 4 ]
}

# The hardware helpers find what they run beside them there, not on PATH.
@test "the stick: nova-hw-packages says its help from there" {
  PATH=/usr/bin:/bin run "$NOVA_INSTALLER_SHARE/hardware/nova-hw-packages" --help
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Usage: nova-hw-packages "* ]]
  # The setup copied what tools/build-iso puts there: the three hardware
  # helpers and nova-cmd-help, beside the profiles' folder.
  [ "$(find "$NOVA_INSTALLER_SHARE/hardware" -maxdepth 1 -type f | wc -l)" -ge 4 ]
  [ -d "$NOVA_INSTALLER_SHARE/hardware/profiles" ]
}

@test "partition_path: NVMe and MMC disks get a p before the number" {
  [ "$(partition_path /dev/nvme0n1 2)" = /dev/nvme0n1p2 ]
  [ "$(partition_path /dev/mmcblk0 1)" = /dev/mmcblk0p1 ]
  [ "$(partition_path /dev/sda 2)" = /dev/sda2 ]
  [ "$(partition_path /dev/vda 1)" = /dev/vda1 ]
}

@test "human_size: the units a disk label uses" {
  [ "$(human_size 512110190592)" = "512.1 GB" ]
  [ "$(human_size 1000204886016)" = "1.0 TB" ]
  [ "$(human_size 2048)" = "2 KB" ]
}

@test "candidate_disks: offers an internal NVMe disk" {
  boot_disk() { echo /dev/sdb; }
  lsblk_disks() { disks_json <<<"nvme0n1 $((1000 * GiB)) false false nvme WD_Black"; }
  run candidate_disks
  [ "$status" -eq 0 ]
  [ "$output" = "/dev/nvme0n1"$'\t'"$((1000 * GiB))"$'\t'"WD_Black"$'\t-\t'"nvme" ]
}

@test "candidate_disks: never the stick it booted from, USB, removable, read-only, virtual or small disks" {
  boot_disk() { echo /dev/sdb; }
  lsblk_disks() {
    disks_json <<END
sdb $((64 * GiB)) false false sata stick
sdc $((500 * GiB)) false false usb external
sdd $((500 * GiB)) true false sata removable
sde $((500 * GiB)) false true sata readonly
sdf $((32 * GiB)) false false sata small
zram0 $((500 * GiB)) false false null
nvme0n1 $((512 * GiB)) false false nvme internal
END
  }
  run candidate_disks
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ $output == /dev/nvme0n1$'\t'* ]]
}

@test "candidate_disks: NOVA_ALLOW_USB=1 lets a USB disk through" {
  boot_disk() { :; }
  lsblk_disks() { disks_json <<<"sdc $((500 * GiB)) false false usb external"; }
  run candidate_disks
  [ -z "$output" ]
  NOVA_ALLOW_USB=1 run candidate_disks
  [[ $output == /dev/sdc$'\t'* ]]
}

@test "candidate_disks: unknown fields read as - so the columns never shift" {
  boot_disk() { :; }
  lsblk_disks() { disks_json <<<"vda $((100 * GiB)) false false null"; }
  run candidate_disks
  IFS=$'\t' read -r path size model serial tran <<<"$output"
  [ "$path" = /dev/vda ]
  [ "$size" = $((100 * GiB)) ]
  [ "$model" = - ]
  [ "$serial" = - ]
  [ "$tran" = - ]
}

@test "candidate_disks: exactly 64 GiB is enough" {
  boot_disk() { :; }
  lsblk_disks() { disks_json <<<"vda $((64 * GiB)) false false null"; }
  run candidate_disks
  [[ $output == /dev/vda$'\t'* ]]
}

@test "disk_in_use: a mounted partition or an LVM on it counts, an idle disk does not" {
  lsblk() {
    case "$*" in
      *MOUNTPOINTS*/dev/busy) printf '\n/run/media/x\n' ;;
      *MOUNTPOINTS*) printf '\n\n' ;;
      *TYPE*/dev/lvm) printf 'disk\npart\nlvm\n' ;;
      *TYPE*) printf 'disk\npart\n' ;;
    esac
  }
  disk_in_use /dev/busy
  disk_in_use /dev/lvm
  fails disk_in_use /dev/idle
}

@test "swap_gib: the size of RAM, rounded up to a GiB" {
  echo "MemTotal:       32562364 kB" >"$NOVA_MEMINFO"
  [ "$(swap_gib $((1000 * GiB)))" -eq 32 ]
}

@test "swap_gib: never more than an eighth of the disk" {
  echo "MemTotal:       67108864 kB" >"$NOVA_MEMINFO"
  [ "$(swap_gib $((128 * GiB)))" -eq 16 ]
}

@test "main_kernel: linux-nova on x86-64-v3, Arch's linux on anything older" {
  echo "$V3_FLAGS" >"$NOVA_CPUINFO"
  [ "$(main_kernel)" = linux-nova ]
  echo "flags : fpu sse avx" >"$NOVA_CPUINFO"
  [ "$(main_kernel)" = linux ]
  rm "$NOVA_CPUINFO"
  [ "$(main_kernel)" = linux ]
}

@test "hardware_packages: microcode and drivers from the CPU and the display controllers" {
  printf 'vendor_id\t: GenuineIntel\n' >"$NOVA_CPUINFO"
  pci 0000:00:02.0 0x030000 0x8086 0x9a60
  pci 0000:00:1f.3 0x040380 0x8086 0xa0c8
  pci 0000:01:00.0 0x030200 0x10de 0x25b8
  run hardware_packages linux-nova
  [ "$output" = "$(printf '%s\n' intel-ucode intel-media-driver vulkan-intel nvidia-open-nova nvidia-open-lts nvidia-utils nvidia-prime libva-nvidia-driver)" ]
  run hardware_packages linux
  [ "$output" = "$(printf '%s\n' intel-ucode intel-media-driver vulkan-intel nvidia-open nvidia-open-lts nvidia-utils nvidia-prime libva-nvidia-driver)" ]
}

@test "hardware_packages: an NVIDIA card on its own decodes video too" {
  printf 'vendor_id\t: AuthenticAMD\n' >"$NOVA_CPUINFO"
  pci 0000:01:00.0 0x030000 0x10de 0x2786
  run hardware_packages linux
  [ "$output" = "$(printf '%s\n' amd-ucode nvidia-open nvidia-open-lts nvidia-utils libva-nvidia-driver)" ]
}

@test "hardware_packages: an Intel MIPI camera gets libcamera, for PipeWire to offer it" {
  printf 'vendor_id\t: GenuineIntel\n' >"$NOVA_CPUINFO"
  pci 0000:00:02.0 0x030000 0x8086 0xa7a0
  pci 0000:00:05.0 0x048000 0x8086 0xa75d
  run hardware_packages linux-nova
  [ "$output" = "$(printf '%s\n' intel-ucode intel-media-driver vulkan-intel libcamera libcamera-ipa pipewire-libcamera)" ]
  # IPU7, on Lunar Lake.
  rm -r "$NOVA_PCI_DEVICES_PATH/0000:00:05.0"
  pci 0000:00:05.0 0x048000 0x8086 0x645d
  run hardware_packages linux-nova
  [[ $output == *pipewire-libcamera* ]]
  # Another Intel device in the same class is not a camera.
  rm -r "$NOVA_PCI_DEVICES_PATH/0000:00:05.0"
  pci 0000:00:05.0 0x048000 0x8086 0x467d
  run hardware_packages linux-nova
  [[ $output != *camera* ]]
  every_package | grep -qx pipewire-libcamera
}

@test "hardware_packages: no open-module NVIDIA driver before Turing, but nouveau's Vulkan" {
  printf 'vendor_id\t: AuthenticAMD\n' >"$NOVA_CPUINFO"
  pci 0000:01:00.0 0x030000 0x10de 0x1c03
  run hardware_packages linux-nova
  # Without a Vulkan driver of its own, the first app that needs one (Steam)
  # would have pacman pick nvidia-utils, which blacklists nouveau.
  [ "$output" = "$(printf '%s\n' amd-ucode vulkan-nouveau)" ]
}

@test "the model's profile: its packages from the stick's nova-hw-packages, with the kernel's NVIDIA modules" {
  mkdir -p "$NOVA_INSTALLER_SHARE/hardware/profiles/some-laptop"
  printf 'product_version=Some Laptop\n' >"$NOVA_INSTALLER_SHARE/hardware/profiles/some-laptop/match"
  printf '# a profile\nnvidia-open-nova  # the modules\nfprintd\n' >"$NOVA_INSTALLER_SHARE/hardware/profiles/some-laptop/packages"
  echo "Some Laptop" >"$NOVA_DMI_PATH/product_version"
  printf 'vendor_id\t: GenuineIntel\n' >"$NOVA_CPUINFO"
  [ "$(hardware_profile)" = some-laptop ]
  run hardware_packages linux
  [ "$output" = "$(printf '%s\n' intel-ucode nvidia-open fprintd)" ]
  run hardware_packages linux-nova
  [ "$output" = "$(printf '%s\n' intel-ucode nvidia-open-nova fprintd)" ]
  # Another computer has none, and so does a portable install. Profiles an
  # owner made on the live system are not the new computer's.
  echo "Other Laptop" >"$NOVA_DMI_PATH/product_version"
  NOVA_HARDWARE_LOCAL=$SCRATCH/mine
  mkdir -p "$NOVA_HARDWARE_LOCAL/other-laptop"
  echo 'product_version=Other Laptop' >"$NOVA_HARDWARE_LOCAL/other-laptop/match"
  echo htop >"$NOVA_HARDWARE_LOCAL/other-laptop/packages"
  [ -z "$(hardware_profile)" ]
  run hardware_packages linux-nova
  [ "$output" = intel-ucode ]
  echo "Some Laptop" >"$NOVA_DMI_PATH/product_version"
  portable_mode
  run hardware_packages linux
  [[ $output != *fprintd* && $output != *nvidia* ]]
}

@test "package_set: the base list, both kernels and the hardware, each once" {
  { echo "$V3_FLAGS"; printf 'vendor_id\t: GenuineIntel\n'; } >"$NOVA_CPUINFO"
  pci 0000:00:02.0 0x030000 0x8086 0x9a60
  pci 0000:01:00.0 0x030000 0x10de 0x25b8
  echo "ThinkPad P1 Gen 4i" >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  run package_set linux-nova
  [ "$status" -eq 0 ]
  for p in base nova linux-nova linux-lts intel-ucode intel-media-driver nvidia-open-nova nvidia-utils fprintd; do
    grep -qx "$p" <<<"$output"
  done
  [ -z "$(sort <<<"$output" | uniq -d)" ]
  fails grep -q -e '#' -e '^$' <<<"$output"
}

@test "package_set: a hardware helper that is missing or fails stops it, rather than leave out the drivers" {
  { echo "$V3_FLAGS"; printf 'vendor_id\t: GenuineIntel\n'; } >"$NOVA_CPUINFO"
  pci 0000:00:02.0 0x030000 0x8086 0x9a60
  printf '#!/bin/bash\nexit 1\n' >"$NOVA_INSTALLER_SHARE/hardware/nova-hw-packages"
  # As nova-install calls it, in a condition: errexit is off there.
  run bash -c 'source "$1"; package_set linux-nova || echo failed' _ "$REPO_ROOT/installer/nova-install"
  [[ $output == *failed* ]]
  rm "$NOVA_INSTALLER_SHARE/hardware/nova-hw-packages"
  run bash -c 'source "$1"; package_set linux-nova || echo failed' _ "$REPO_ROOT/installer/nova-install"
  [[ $output == *failed* ]]
  # Online, the check before the erase says so; and pacstrap is never run.
  run packages_available linux-nova 2026/10/19 https://example.org/repo
  [ "$status" -ne 0 ]
  pacstrap() { echo "pacstrap ran" >>"$SCRATCH/pacstrap"; }
  run install_packages linux-nova 2026/10/19 https://example.org/repo
  [ "$status" -ne 0 ]
  [[ $output == *"could not tell which packages this computer needs"* ]]
  [ ! -e "$SCRATCH/pacstrap" ]
  # nova-install checks it before the disk is erased, on the stick's path too.
  local main
  main=$(sed -n '/^main() {/,/^}/p' "$REPO_ROOT/installer/nova-install")
  [ "$(grep -nF 'package_set "$kernel" "${extra[@]}" >/dev/null' <<<"$main" | cut -d: -f1)" -lt "$(grep -nF 'step "Partitioning and formatting"' <<<"$main" | cut -d: -f1)" ]
}

@test "package_set: extra packages join the set, once" {
  : >"$NOVA_CPUINFO"
  run package_set linux fprintd fprintd
  [ "$(grep -cx fprintd <<<"$output")" = 1 ]
  [ "$(grep -c '^$' <<<"$output")" = 0 ]
}

@test "every_package: what any computer could need, once each" {
  run every_package
  [ "$status" -eq 0 ]
  for name in nova base linux-nova linux linux-lts intel-ucode amd-ucode vulkan-intel vulkan-radeon nvidia-open-nova nvidia-open nvidia-open-lts nvidia-utils nvidia-prime libva-nvidia-driver fprintd; do
    grep -qx "$name" <<<"$output"
  done
  [ "$(sort <<<"$output" | uniq -d)" = "" ]
  [ "$(grep -c '#\|^$' <<<"$output")" = 0 ]
  # No browser: Chrome, the default, is built online, at the end or at the
  # first login.
  fails grep -qx firefox <<<"$output"
}

@test "candidate_disks: a portable install takes USB and removable disks of 32 GB or more" {
  portable_mode
  boot_disk() { echo /dev/sdb; }
  lsblk_disks() {
    disks_json <<EOF
nvme0n1 $((512 * GiB)) false false nvme Internal
sda $((30 * GiB)) false false usb Extreme
sdb $((64 * GiB)) true false usb Installer
sdc $((16 * GiB)) true false usb Small
sdd $((64 * GiB)) true true usb Locked
mmcblk0 $((64 * GiB)) true false null Card
EOF
  }
  run candidate_disks
  [ "$(cut -f1 <<<"$output" | paste -sd' ')" = "/dev/sda /dev/mmcblk0" ]
  # A "32 GB" stick is about 29.8 GiB.
  ((32 * 1000 * 1000 * 1000 >= MIN_PORTABLE_BYTES))
}

@test "candidate_disks: NOVA_ALLOW_ANY=1 lets an image on a loop device through, for a portable install alone" {
  boot_disk() { :; }
  lsblk_disks() {
    printf '{"blockdevices":[{"name":"loop0","path":"/dev/loop0","size":%s,"model":null,"serial":null,"type":"loop","rm":false,"ro":false,"tran":null}]}\n' "$((64 * GiB))"
  }
  portable_mode
  [ -z "$(candidate_disks)" ]
  NOVA_ALLOW_ANY=1
  [ "$(candidate_disks | cut -f1)" = /dev/loop0 ]
  PORTABLE=0
  [ -z "$(candidate_disks)" ]
}

@test "a portable install: Arch's kernel, every computer's microcode and drivers, no model's profile" {
  printf 'vendor_id\t: GenuineIntel\n%s\n' "$V3_FLAGS" >"$NOVA_CPUINFO"
  pci 0000:01:00.0 0x030000 0x10de 0x2520
  echo "ThinkPad P1 Gen 4i" >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  portable_mode
  [ "$(main_kernel)" = linux ]
  run hardware_packages linux
  [ "$output" = "$(printf '%s\n' intel-ucode amd-ucode intel-media-driver vulkan-intel vulkan-radeon vulkan-nouveau)" ]
  [ -z "$(hardware_profile)" ]
  run package_set linux
  [[ $output != *nvidia* ]]
  # The offline packages on an installer stick can make one too.
  every_package | grep -qx vulkan-nouveau
}

# The SecureBoot variable as efivarfs shows it: four bytes of attributes, then
# the value.
secure_boot() { # 0|1
  printf '\x06\x00\x00\x00\x0'"$1" >"$NOVA_EFI_PATH/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
}

@test "secure_boot_on: the variable's last byte, and off when it is not there or cut short" {
  fails secure_boot_on
  secure_boot 0
  fails secure_boot_on
  secure_boot 1
  secure_boot_on
  printf '\x06\x00\x00\x00' >"$NOVA_EFI_PATH/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
  fails secure_boot_on
}

@test "computer_ready: Secure Boot on stops the install before any question, and says how to turn it off" {
  secure_boot 1
  run computer_ready
  [ "$status" -eq 3 ]
  [[ $(said "$output") == *"Secure Boot is on. Nova can't start with it on."* ]]
  [[ $(said "$output") == *"set Secure Boot to Disabled"* ]]
  [[ $(said "$output") == *"BitLocker or Device Encryption, it will ask for its recovery key"* ]]
  [[ $(said "$output") == *"Nothing was changed."* ]]
  # The same with no one at the screen.
  answers disk=/dev/vda
  run computer_ready
  [ "$status" -eq 3 ]
  [[ $output == *"Secure Boot is on"* ]]
  secure_boot 0
  run computer_ready
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "computer_ready: a portable install is made here and started elsewhere, so this computer's Secure Boot is no matter" {
  secure_boot 1
  portable_mode
  run computer_ready
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "computer_ready: a stick started in legacy BIOS mode is told Nova needs UEFI" {
  EFI=$SCRATCH/no-efi
  run computer_ready
  [ "$status" -eq 3 ]
  [[ $(said "$output") == *"legacy BIOS mode. Nova needs UEFI."* ]]
}

@test "release_value: reads quoted values from release.toml" {
  printf 'version = "1.0.0-beta.1"\narch_date = "2026/10/19"\nnova_repo = "https://example.org/repo"\n' >"$NOVA_RELEASE_FILE"
  [ "$(release_value version)" = 1.0.0-beta.1 ]
  [ "$(release_value arch_date)" = 2026/10/19 ]
  [ -z "$(release_value missing)" ]
}

@test "pacstrap_conf: the stick's repository when it has one" {
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  run pacstrap_conf 2026/10/19 https://example.org/repo
  [[ $output == *"[nova-offline]"$'\n'"Server = file://$NOVA_OFFLINE_REPO"* ]]
  [[ $output != *archive.archlinux.org* ]]
  # Its packages read where they are: a cache of pacman's, after the new
  # system's that pacstrap names.
  grep -qx "CacheDir = $NOVA_OFFLINE_REPO/" <<<"$output"
}

@test "pacstrap_conf: otherwise the pinned snapshot and the release repository" {
  run pacstrap_conf 2026/10/19 https://example.org/repo
  [[ $output == *"[nova]"$'\n'"SigLevel = Required"$'\n'"Server = https://example.org/repo"* ]]
  [[ $output == *'[core]'$'\n''Server = https://archive.archlinux.org/repos/2026/10/19/$repo/os/$arch'* ]]
  [[ $output == *"[multilib]"* ]]
  [[ $output != *nova-offline* ]]
  [[ $output != *CacheDir* ]]
}

@test "pacstrap_conf: what the stick lacks from the snapshot after it, not from the release repository" {
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  ONLINE_TOO=1
  run pacstrap_conf 2026/10/19 https://example.org/repo
  [[ $output == *"[nova-offline]"*"[core]"$'\n''Server = https://archive.archlinux.org/repos/2026/10/19/$repo/os/$arch'*"[extra]"*"[multilib]"* ]]
  [[ $output != *"[nova]"* && $output != *example.org* ]]
}

@test "stick_lacks: what pacman cannot find in the stick's repository alone" {
  command -v pacman >/dev/null && command -v bsdtar >/dev/null || needs "pacman and bsdtar"
  LOG=$SCRATCH/log
  mkdir -p "$NOVA_OFFLINE_REPO" "$SCRATCH/db"
  local name
  for name in firefox fprintd; do
    mkdir "$SCRATCH/db/$name-1-1"
    printf '%%NAME%%\n%s\n\n%%VERSION%%\n1-1\n\n%%ARCH%%\nany\n\n%%FILENAME%%\n%s-1-1-any.pkg.tar\n\n' \
      "$name" "$name" >"$SCRATCH/db/$name-1-1/desc"
  done
  (cd "$SCRATCH/db" && bsdtar -czf "$NOVA_OFFLINE_REPO/nova-offline.db.tar.gz" -- *)
  ln -s nova-offline.db.tar.gz "$NOVA_OFFLINE_REPO/nova-offline.db"
  # Its pacman's files in a folder of their own (TMPDIR, /tmp on the stick),
  # which go with it.
  local TMPDIR=$SCRATCH/tmp
  export TMPDIR
  mkdir "$TMPDIR"
  fails stick_lacks firefox fprintd
  stick_lacks google-chrome
  stick_lacks firefox google-chrome
  fails stick_lacks
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "pacstrap_conf: a directory of hooks after pacman's own, in its options" {
  run pacstrap_conf 2026/10/19 https://example.org/repo /tmp/hooks
  [[ $output == *$'ParallelDownloads = 5\nHookDir = /etc/pacman.d/hooks/\nHookDir = /tmp/hooks/\n\n[nova]'* ]]
  run pacstrap_conf 2026/10/19 https://example.org/repo
  [[ $output != *HookDir* ]]
}

@test "install_packages: pacstrap leaves the boot images and Limine to the boot loader step" {
  LOG=$SCRATCH/log
  : >"$LOG"
  package_set() { echo base; }
  pacstrap() { # -C conf -K target package...
    local dir
    dir=$(sed -n 's/^HookDir = \(\/tmp\/nova-pacstrap-hooks\..*\)\/$/\1/p' "$2")
    echo "$dir" >"$SCRATCH/hookdir"
    for hook in 90-mkinitcpio-install.hook 80-limine-efi-deploy.hook; do
      [ "$(readlink "$dir/$hook")" = /dev/null ] || return 1
    done
    echo 'installing base...'
  }
  install_packages linux-nova 2026/10/19 https://example.org/repo 2>/dev/null
  grep -qx 'installing base...' "$LOG"
  # The masks go with pacstrap.
  [ ! -e "$(cat "$SCRATCH/hookdir")" ]
}

@test "install_packages: a pacstrap that fails is tried again, three times in all" {
  LOG=$SCRATCH/log
  : >"$LOG"
  package_set() { echo base; }
  sleep() { :; }
  pacstrap() { echo try >>"$SCRATCH/tries"; [ "$(wc -l <"$SCRATCH/tries")" -ge 2 ]; }
  install_packages linux-nova 2026/10/19 https://example.org/repo 2>/dev/null
  [ "$(wc -l <"$SCRATCH/tries")" -eq 2 ]
  : >"$SCRATCH/tries"
  pacstrap() { echo try >>"$SCRATCH/tries"; return 1; }
  run install_packages linux-nova 2026/10/19 https://example.org/repo
  [ "$status" -eq 1 ]
  [ "$(wc -l <"$SCRATCH/tries")" -eq 3 ]
  # Read as one line: where the message wraps goes with how long the log's
  # path is, and so with TMPDIR.
  [[ $(plain <<<"$output" | tr -s ' \n' '  ') == *"The disk is erased already"* ]]
}

@test "packages_available: both repositories are asked for the whole set before the erase" {
  LOG=$SCRATCH/log
  pacman() { # --config conf --dbpath db --logfile /dev/null operation...
    echo "pacman ${*:7}" >>"$SCRATCH/calls"
    grep -c '^SigLevel = Never$' "$2" >>"$SCRATCH/calls"
    echo "${2%/*}" >"$SCRATCH/dir"
    [[ $* != *" -Sp "* || $* != *missing-package* ]]
  }
  run packages_available linux 2026/10/19 https://example.org/repo fprintd
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$SCRATCH/calls")" = "pacman -Sy" ]
  [ "$(sed -n 2p "$SCRATCH/calls")" = 2 ]
  [[ $(sed -n 3p "$SCRATCH/calls") == "pacman -Sp --print-format %n base "*" fprintd" ]]
  run packages_available linux 2026/10/19 https://example.org/repo missing-package
  [ "$status" -ne 0 ]
  [ ! -e "$(cat "$SCRATCH/dir")" ]
}

@test "packages_available: the stick's repository needs no asking" {
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  pacman() { echo called >>"$SCRATCH/calls"; }
  run packages_available linux 2026/10/19 https://example.org/repo
  [ "$status" -eq 0 ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "packages_available: the stick and the snapshot are asked together for what the stick lacks" {
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  LOG=$SCRATCH/log
  ONLINE_TOO=1
  pacman() { # --config conf --dbpath db --logfile /dev/null operation...
    echo "pacman ${*:7}" >>"$SCRATCH/calls"
    grep -c -e '^\[nova-offline\]$' -e '^\[extra\]$' "$2" >>"$SCRATCH/calls"
  }
  run packages_available linux 2026/10/19 https://example.org/repo firefox
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$SCRATCH/calls")" = "pacman -Sy" ]
  [ "$(sed -n 2p "$SCRATCH/calls")" = 2 ]
  [[ $(sed -n 3p "$SCRATCH/calls") == "pacman -Sp --print-format %n base "*" firefox" ]]
}

@test "install_cmdline: root and resume on the same partition, in limine-snapper-sync's form" {
  run install_cmdline PARTUUID=abcd-1234 1941442
  [ "$output" = "root=PARTUUID=abcd-1234 rootflags=subvol=@ rw rootfstype=btrfs zswap.enabled=0 resume=PARTUUID=abcd-1234 resume_offset=1941442" ]
}

@test "install_cmdline: encrypted, the initramfs opens the container, and root and resume are in it" {
  run install_cmdline /dev/mapper/nova-root 1941442 1111-2222
  [ "$output" = "rd.luks.name=1111-2222=nova-root root=/dev/mapper/nova-root rootflags=subvol=@ rw rootfstype=btrfs zswap.enabled=0 resume=/dev/mapper/nova-root resume_offset=1941442" ]
}

@test "install_cmdline: a portable install has no swap file, so no resume" {
  run install_cmdline PARTUUID=abcd-1234 ""
  [ "$output" = "root=PARTUUID=abcd-1234 rootflags=subvol=@ rw rootfstype=btrfs zswap.enabled=0" ]
}

@test "portable_mkinitcpio_conf: Nova's line without autodetect and kms, encrypted or not" {
  portable_mkinitcpio_conf >"$SCRATCH/30.conf"
  run bash -c '. "$1"; . "$2"; echo "${HOOKS[*]}"' _ "$REPO_ROOT/data/boot/mkinitcpio/10-nova.conf" "$SCRATCH/30.conf"
  [ "$output" = "base systemd microcode modconf keyboard block filesystems sd-btrfs-overlayfs" ]
  encrypt_mkinitcpio_conf >"$SCRATCH/20.conf"
  run bash -c '. "$1"; . "$2"; . "$3"; echo "${HOOKS[*]}"' _ "$REPO_ROOT/data/boot/mkinitcpio/10-nova.conf" "$SCRATCH/20.conf" "$SCRATCH/30.conf"
  [ "$output" = "base systemd microcode modconf keyboard sd-vconsole block sd-encrypt filesystems sd-btrfs-overlayfs" ]
}

@test "prepare_boot_config: a portable install, plain and encrypted" {
  export NOVA_TARGET=$SCRATCH/mnt
  TARGET=$NOVA_TARGET
  mkdir -p "$TARGET"
  printf 'cfg\n' >"$NOVA_INSTALLER_SHARE/limine.conf"
  btrfs() { echo "asked for a swap file" >&2; return 1; }
  blkid() { echo abcd-1234; }
  cryptsetup() { [[ $* == "luksUUID /dev/sdb2" ]] && echo 1111-2222; }
  portable_mode
  ENCRYPT=no
  prepare_boot_config /dev/sdb linux
  conf=$TARGET/etc/limine-entry-tool.d/90-nova-install.conf
  grep -q 'root=PARTUUID=abcd-1234 rootflags=subvol=@ rw rootfstype=btrfs zswap.enabled=0"' "$conf"
  fails grep -q resume "$conf"
  grep -qx 'SKIP_UEFI=yes' "$conf"
  grep -qx 'MKINITCPIO_FALLBACK=linux' "$conf"
  grep -q 'portable' "$TARGET/etc/nova/portable"
  grep -q autodetect "$TARGET/etc/mkinitcpio.conf.d/30-nova-portable.conf"
  grep -qx 'AllowHibernation=no' "$TARGET/etc/systemd/sleep.conf.d/20-nova-portable.conf"
  grep -qx 'AllowSuspendThenHibernate=no' "$TARGET/etc/systemd/sleep.conf.d/20-nova-portable.conf"
  # Opened under a name of its own while it is made, and as nova-root once it starts.
  ENCRYPT=yes KEYMAP=it
  [ "$CRYPT_NAME" = nova-usb-root ]
  prepare_boot_config /dev/sdb linux
  grep -q '" rd.luks.name=1111-2222=nova-root root=/dev/mapper/nova-root rootflags' "$conf"
}

@test "limine_install_conf: a portable stick writes no boot entry into any computer's firmware" {
  portable_mode
  limine_install_conf "root=X rw" linux >"$SCRATCH/90.conf"
  run bash -c 'declare -A KERNEL_CMDLINE=([default]="quiet"); . "$1"; echo "${KERNEL_CMDLINE[default]}|$SKIP_UEFI|$MKINITCPIO_FALLBACK"' _ "$SCRATCH/90.conf"
  [ "$output" = "quiet root=X rw|yes|linux" ]
  PORTABLE=0
  run limine_install_conf "root=X" linux
  [[ $output != *SKIP_UEFI* ]]
}

@test "encrypt_mkinitcpio_conf: sd-vconsole after keyboard and sd-encrypt after block, in Nova's own line" {
  encrypt_mkinitcpio_conf >"$SCRATCH/20.conf"
  run bash -c '. "$1"; . "$2"; echo "${HOOKS[*]}"' _ "$REPO_ROOT/data/boot/mkinitcpio/10-nova.conf" "$SCRATCH/20.conf"
  [ "$output" = "base systemd autodetect nova-blacklist microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems sd-btrfs-overlayfs" ]
}

@test "prepare_boot_config: the command line, initramfs and layout of a plain and an encrypted root" {
  export NOVA_TARGET=$SCRATCH/mnt
  TARGET=$NOVA_TARGET
  mkdir -p "$TARGET/swap"
  printf 'cfg\n' >"$NOVA_INSTALLER_SHARE/limine.conf"
  btrfs() { echo 1941442; }
  blkid() { echo abcd-1234; }
  cryptsetup() { [[ $* == "luksUUID /dev/vda2" ]] && echo 1111-2222; }
  ENCRYPT=no
  prepare_boot_config /dev/vda linux-nova
  grep -q 'root=PARTUUID=abcd-1234 ' "$TARGET/etc/limine-entry-tool.d/90-nova-install.conf"
  [ ! -e "$TARGET/etc/mkinitcpio.conf.d/20-nova-encrypt.conf" ]
  [ ! -e "$TARGET/etc/vconsole.conf" ]
  ENCRYPT=yes KEYMAP=it
  prepare_boot_config /dev/vda linux-nova
  grep -q '" rd.luks.name=1111-2222=nova-root root=/dev/mapper/nova-root ' "$TARGET/etc/limine-entry-tool.d/90-nova-install.conf"
  grep -q 'sd-encrypt' "$TARGET/etc/mkinitcpio.conf.d/20-nova-encrypt.conf"
  grep -qx 'KEYMAP=it' "$TARGET/etc/vconsole.conf"
}

@test "limine_install_conf: adds to the command line, and swaps the kernel only when needed" {
  run limine_install_conf "root=X" linux-nova
  [[ $output == *'KERNEL_CMDLINE[default]+=" root=X"'* ]]
  [[ $output != *MKINITCPIO_FALLBACK* ]]
  run limine_install_conf "root=X" linux
  [[ $output == *"MKINITCPIO_FALLBACK=linux"* ]]
  [[ $output == *'BOOT_ORDER="linux, *fallback, linux-lts, *, Snapshots"'* ]]
}

@test "limine_install_conf: valid shell that appends to the line already set" {
  limine_install_conf "root=X rw" linux >"$SCRATCH/90.conf"
  run bash -c 'declare -A KERNEL_CMDLINE=([default]="quiet"); . "$1"; echo "${KERNEL_CMDLINE[default]}|$MKINITCPIO_FALLBACK"' _ "$SCRATCH/90.conf"
  [ "$output" = "quiet root=X rw|linux" ]
}

@test "strip_subvolid: genfstab's subvolid goes, subvol stays" {
  run strip_subvolid <<<"UUID=x / btrfs rw,noatime,compress=zstd:1,subvolid=256,subvol=/@ 0 0"
  [ "$output" = "UUID=x / btrfs rw,noatime,compress=zstd:1,subvol=/@ 0 0" ]
  run strip_subvolid <<<"UUID=x /home btrfs subvolid=257,subvol=/@home 0 0"
  [ "$output" = "UUID=x /home btrfs subvol=/@home 0 0" ]
}

@test "valid_username: Linux account names only, never root or the greeter" {
  valid_username andre
  valid_username _svc-1
  fails valid_username Andre
  fails valid_username 1andre
  fails valid_username root
  fails valid_username greeter
  fails valid_username "an dre"
  fails valid_username ""
  # System accounts exist in the new system too.
  fails valid_username bin
  fails valid_username nobody
  # And so do system groups, which useradd's own group for the account would clash with.
  if getent group audio >/dev/null && ! getent passwd audio >/dev/null; then fails valid_username audio; fi
  fails valid_username wheel
}

@test "valid_fullname: anything useradd takes as the comment" {
  valid_fullname "Andre Rossi"
  valid_fullname "José Ñandú, jr."
  valid_fullname ""
  fails valid_fullname "Andre: P1"
  fails valid_fullname $'Andre\nRossi'
}

@test "release_target: a failed try's swap file and mounts are let go, so the disk can be picked" {
  export NOVA_TARGET="$SCRATCH/mnt" CALLS="$SCRATCH/calls"
  TARGET=$NOVA_TARGET
  swapon() { echo /dev/zram0; echo "$TARGET/swap/swapfile"; }
  swapoff() { echo "swapoff $*" >>"$CALLS"; }
  mountpoint() { return 0; }
  umount() { echo "umount $*" >>"$CALLS"; }
  release_target >/dev/null
  [ "$(paste -sd';' "$CALLS")" = "swapoff -- $TARGET/swap/swapfile;umount -R -- $TARGET" ]
}

@test "release_target: nothing left behind, nothing done" {
  export CALLS="$SCRATCH/calls"
  swapon() { echo /dev/zram0; }
  swapoff() { echo "swapoff $*" >>"$CALLS"; }
  mountpoint() { return 1; }
  umount() { echo "umount $*" >>"$CALLS"; }
  release_target
  [ ! -e "$CALLS" ]
}

@test "valid_hostname: letters, digits and inner hyphens" {
  valid_hostname nova
  valid_hostname thinkpad-p1
  fails valid_hostname -nova
  fails valid_hostname nova-
  fails valid_hostname "no va"
  fails valid_hostname ""
}

# The installer listed its zones through timedatectl, over the system bus,
# and took any name with a file for one. It offers and takes nova time's
# now, from nova-zones: tzdata.zi's zones and links with their file, and
# UTC, read with no bus.
@test "the time zones are nova time's: tzdata's with their file, and UTC, with no bus" {
  mkdir -p "$NOVA_ZONEINFO/Europe" "$SCRATCH/bin"
  printf 'Z Europe/Rome 0:49:56 - LMT 1866 D 12\nL Europe/Rome Europe/Vatican\nZ Europe/Atlantis 1 - CET\n' >"$NOVA_ZONEINFO/tzdata.zi"
  touch "$NOVA_ZONEINFO/Europe/Rome" "$NOVA_ZONEINFO/Europe/Vatican" "$NOVA_ZONEINFO/Europe/Paris"
  : >"$SCRATCH/passwd"
  printf '#!/bin/bash\necho "timedatectl $*" >>"$CALLS"\nexit 1\n' >"$SCRATCH/bin/timedatectl"
  chmod +x "$SCRATCH/bin/timedatectl"
  export CALLS=$SCRATCH/calls PATH=$SCRATCH/bin:$PATH
  [ "$(zone_names)" = "$(printf '%s\n' Europe/Rome Europe/Vatican UTC)" ]
  valid_zone Europe/Rome
  valid_zone Europe/Vatican
  valid_zone UTC
  # A file tzdata does not name, a name with no file, and none at all.
  fails valid_zone Europe/Paris
  fails valid_zone Europe/Atlantis
  fails valid_zone ../passwd
  fails valid_zone ""
  stub_gum UTC
  choose_timezone Europe/Vatican >/dev/null 2>&1
  [ "$(paste -sd' ' "$GUM_LOG.filter")" = "Europe/Vatican Europe/Rome UTC" ]
  [ ! -e "$CALLS" ]
  # The same list nova time offers.
  [ "$(zone_names)" = "$(PATH="$REPO_ROOT/src/cli/bin:$PATH" "$REPO_ROOT/src/cli/bin/nova-time" zones)" ]
}

@test "xkb_layout: console keymaps map to XKB layouts and variants" {
  KBD_MODEL_MAP="$SCRATCH/kbd-model-map"
  printf '%s\n' '# consolelayout xlayout xmodel xvariant xoptions' \
    'sv-latin1 se pc105 - terminate:ctrl_alt_bksp' \
    'sg ch pc105 de_nodeadkeys terminate:ctrl_alt_bksp' \
    'dvorak us pc105 dvorak terminate:ctrl_alt_bksp' \
    'dvorak us pc105 dvorak-alt-intl terminate:ctrl_alt_bksp' \
    'uk gb pc105 - terminate:ctrl_alt_bksp' >"$KBD_MODEL_MAP"
  [ "$(xkb_layout sv-latin1)" = "se$(printf '\t')" ]
  [ "$(xkb_layout sg)" = "ch$(printf '\t')de_nodeadkeys" ]
  [ "$(xkb_layout dvorak)" = "us$(printf '\t')dvorak" ]
  [ "$(xkb_layout uk)" = "gb$(printf '\t')" ]
  # Not in the table: the keymap's own name, less its suffix.
  [ "$(xkb_layout es)" = "es$(printf '\t')" ]
  [ "$(xkb_layout fr-latin9)" = "fr$(printf '\t')" ]
  rm "$KBD_MODEL_MAP"
  [ "$(xkb_layout de-latin1)" = "de$(printf '\t')" ]
}

@test "the installer prints its help, and refuses an unknown argument" {
  run "$REPO_ROOT/installer/nova-install" --help
  [ "$status" -eq 0 ]
  [[ $output == "nova-install: install Nova"* ]]
  run "$REPO_ROOT/installer/nova-install" --bogus
  [ "$status" -eq 2 ]
  [[ $output == *"unknown argument: --bogus"* ]]
}

answers() { # key=value...
  printf '%s\n' "$@" >"$SCRATCH/answers"
  ANSWERS=$SCRATCH/answers
}

plain() { sed $'s/\e\\[[0-9;]*m//g'; }

# A live system with one disk, a few layouts and zones.
questions_setup() {
  mkdir -p "$NOVA_ZONEINFO/Europe"
  printf 'Z Europe/Rome 0:49:56 - LMT 1866 D 12\n' >"$NOVA_ZONEINFO/tzdata.zi"
  touch "$NOVA_ZONEINFO/UTC" "$NOVA_ZONEINFO/Europe/Rome"
  echo "MemTotal: 16000000 kB" >"$NOVA_MEMINFO"
  valid_keymap() { [[ $1 =~ ^(us|es|de|it)$ ]]; }
  boot_disk() { :; }
  lsblk_disks() { disks_json <<<"vda $((80 * GiB)) false false virtio Disk"; }
  disk_contents() { echo 'vda1  80G  ext4  "old"'; }
  disk_in_use() { return 1; }
  main_kernel() { echo linux-nova; }
  # No internet unless a test says so: nothing here reaches it, and asked
  # again, the internet is there once $SCRATCH/online is.
  INTERNET=no
  curl() { [[ -e $SCRATCH/online ]]; }
}

@test "answers: each question answered from the file, its default where it says nothing" {
  questions_setup
  answers keymap=it disk=/dev/vda fullname="Ada Lovelace" password=s3cret-pass timezone=Europe/Rome
  answers_from_file
  [ "$KEYMAP" = it ]
  [ "${DISK_LINE%%$'\t'*}" = /dev/vda ]
  [ "$FULLNAME" = "Ada Lovelace" ]
  [ "$ACCOUNT" = ada ]
  [ "$PASSWORD" = s3cret-pass ]
  [ "$COMPUTER" = nova ]
  [ "$TIMEZONE" = Europe/Rome ]
  [ "$(answer_or apps yes)" = yes ]
  answers apps=no
  [ "$(answer_or apps yes)" = no ]
}

@test "answers: no encryption unless the file asks, and then a disk passphrase of 8 or more" {
  questions_setup
  answers disk=/dev/vda user=ada password=s3cret-pass
  answers_from_file
  [ "$ENCRYPT" = no ]
  [ -z "$DISK_PASSPHRASE" ]
  answers disk=/dev/vda user=ada password=s3cret-pass encrypt=yes disk_passphrase=disk-secret
  answers_from_file
  [ "$ENCRYPT" = yes ]
  [ "$DISK_PASSPHRASE" = disk-secret ]
  answers disk=/dev/vda user=ada password=s3cret-pass encrypt=yes disk_passphrase=short
  run answers_from_file
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"encrypt=yes needs a disk_passphrase of at least 8 characters"* ]]
  answers disk=/dev/vda user=ada password=s3cret-pass encrypt=maybe
  run answers_from_file
  [[ $output == *"encrypt=yes or encrypt=no"* ]]
}

@test "answers: QEMU's NVMe disk, as the install test's NVMe run has it, is p1 and p2 through to the boot line" {
  questions_setup
  lsblk_disks() { disks_json <<<"nvme0n1 $((80 * GiB)) false false nvme QEMU NVMe Ctrl"; }
  answers disk=/dev/nvme0n1 user=ada password=s3cret-pass
  answers_from_file
  [ "${DISK_LINE%%$'\t'*}" = /dev/nvme0n1 ]
  [ "$(root_device /dev/nvme0n1)" = /dev/nvme0n1p2 ]
  export NOVA_TARGET=$SCRATCH/mnt
  TARGET=$NOVA_TARGET
  mkdir -p "$TARGET/swap"
  printf 'cfg\n' >"$NOVA_INSTALLER_SHARE/limine.conf"
  btrfs() { echo 1941442; }
  blkid() { [[ ${*: -1} == /dev/nvme0n1p2 ]] && echo abcd-1234; }
  cryptsetup() { [[ $* == "luksUUID /dev/nvme0n1p2" ]] && echo 1111-2222; }
  prepare_boot_config /dev/nvme0n1 linux-nova
  grep -q 'root=PARTUUID=abcd-1234 ' "$TARGET/etc/limine-entry-tool.d/90-nova-install.conf"
  ENCRYPT=yes KEYMAP=us
  prepare_boot_config /dev/nvme0n1 linux-nova
  grep -q '" rd.luks.name=1111-2222=nova-root root=/dev/mapper/nova-root ' "$TARGET/etc/limine-entry-tool.d/90-nova-install.conf"
}

@test "answers: a wrong answer ends the install instead of asking again" {
  questions_setup
  answers keymap=xx disk=/dev/vda password=s3cret-pass
  run answers_from_file
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"the answers file: no keyboard layout called 'xx'."* ]]
  answers disk=/dev/vda user=ada
  run answers_from_file
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"the answers file has no password"* ]]
  answers disk=/dev/vda user=ada password=s3cret-pass timezone=Mars/Olympus
  run answers_from_file
  [[ $(said "$output") == *"no time zone called 'Mars/Olympus'"* ]]
  answers disk=/dev/vda user=ada password=secret
  run answers_from_file
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"a password of at least 8 characters"* ]]
}

# The answers file's time zone is one the question offers, from the same list
# (nova-zones), as the installer took any name with a file for one: a file
# tzdata does not name, tzdata's posix/ copy of a zone and a file of its own
# (leapseconds) are in the zoneinfo folder, and are no zone timedated sets.
@test "answers: the time zone is one of nova-zones' list, not any file in the zoneinfo folder" {
  questions_setup
  mkdir -p "$NOVA_ZONEINFO/posix/Europe"
  touch "$NOVA_ZONEINFO/Europe/Paris" "$NOVA_ZONEINFO/posix/Europe/Rome" "$NOVA_ZONEINFO/leapseconds"
  local zone
  for zone in Europe/Paris posix/Europe/Rome leapseconds; do
    answers disk=/dev/vda user=ada password=s3cret-pass "timezone=$zone"
    run answers_from_file
    [ "$status" -ne 0 ] || { echo "taken: $zone"; false; }
    [[ $(said "$output") == *"the answers file: no time zone called '$zone'."* ]]
  done
  answers disk=/dev/vda user=ada password=s3cret-pass timezone=Europe/Rome
  answers_from_file
  [ "$TIMEZONE" = Europe/Rome ]
}

@test "answers: the disk has to be one the installer would offer, and free" {
  questions_setup
  boot_disk() { echo /dev/sda; }
  lsblk_disks() { disks_json <<<"vda $((80 * GiB)) false false virtio"$'\n'"sda $((8 * GiB)) true false usb Stick"; }
  disk_in_use() { [[ $1 == /dev/vdb ]]; }
  answers disk=/dev/vda user=ada password=s3cret-pass
  answers_from_file
  [ "${DISK_LINE%%$'\t'*}" = /dev/vda ]
  answers disk=/dev/sda user=ada password=s3cret-pass
  run answers_from_file
  [ "$status" -ne 0 ]
  [[ $(said "$output") == *"names no disk this can install on (disk=/dev/sda)"* ]]
}

@test "screens: a password shorter than 8 characters is asked again" {
  questions_setup
  NOVA_KEYMAP=es
  stub_gum 0 no "Ada Lovelace" "" short short s3cret-pass s3cret-pass "" Europe/Rome erase
  questions_on_screen no 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$PASSWORD" = s3cret-pass ]
  grep -q 'Use at least 8 characters.' "$SCRATCH/screens"
}

@test "screens: one question a screen, then erase typed back" {
  questions_setup
  NOVA_KEYMAP=es
  stub_gum 0 no "Ada Lovelace" "" s3cret-pass s3cret-pass "" Europe/Rome nope erase
  questions_on_screen no 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$KEYMAP" = es ]
  [ "${DISK_LINE%%$'\t'*}" = /dev/vda ]
  [ "$ACCOUNT" = ada ]
  [ "$PASSWORD" = s3cret-pass ]
  [ "$COMPUTER" = nova ]
  [ "$TIMEZONE" = Europe/Rome ]
  grep -q -- 'vda  85.9 GB  Disk  ·  "old" ext4 80G' "$GUM_LOG"
  grep -q 'Erase        vda  85.9 GB  Disk' "$SCRATCH/screens"
  grep -q 'Account      Ada Lovelace (ada)' "$SCRATCH/screens"
  grep -q 'Computer     nova' "$SCRATCH/screens"
  grep -q 'Encryption   Off: anyone with the disk can read it' "$SCRATCH/screens"
  grep -q 'Time zone    Europe/Rome' "$SCRATCH/screens"
  grep -q 'Keyboard     es' "$SCRATCH/screens"
  grep -q 'Type erase, or press Esc to go back.' "$SCRATCH/screens"
  grep -q 'Type erase to erase vda and install Nova.' "$GUM_LOG"
  # Nothing more than the answers: no layout, no kernel, no browser.
  fails grep -q 'Layout\|Kernel\|Browser' "$SCRATCH/screens"
  # No list of steps above the questions, and no key help under them.
  fails grep -q '[√»·] Disk' "$SCRATCH/screens"
  [ "$(grep -c -- '--no-show-help' "$GUM_LOG")" = "$(grep -cE '^(choose|input|filter|confirm) ' "$GUM_LOG")" ]
  [ "$ENCRYPT" = no ]
}

@test "screens: encryption, asked for, takes a passphrase typed twice; Esc there goes back to the disk" {
  questions_setup
  NOVA_KEYMAP=es
  stub_gum 0 yes short short disk-secret disk-secret "Ada Lovelace" "" s3cret-pass s3cret-pass "" Europe/Rome erase
  questions_on_screen no 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$ENCRYPT" = yes ]
  [ "$DISK_PASSPHRASE" = disk-secret ]
  [ "$PASSWORD" = s3cret-pass ]
  grep -q 'Encryption   On' "$SCRATCH/screens"
  grep -q '^choose .*Encrypt the disk?' "$GUM_LOG"
  # Esc on the question: the disk again.
  stub_gum 0 '!1' 0 no '!130'
  run questions_on_screen no
  [ "$(grep -c '^choose .*Which disk' "$GUM_LOG")" = 2 ]
}

@test "screens: Esc goes back a step, and on the first one changes nothing" {
  questions_setup
  NOVA_KEYMAP=es
  # The disk, Esc on the name: the disk again, then Esc there.
  stub_gum 0 '!1' '!1'
  run questions_on_screen no
  [ "$status" -eq 1 ]
  [[ $output == *"nothing was changed."* ]]
  [ "$(grep -c '^choose .*Which disk' "$GUM_LOG")" = 2 ]
}

@test "screens: Ctrl+C stops the installer, with nothing changed" {
  questions_setup
  NOVA_KEYMAP=es
  stub_gum 0 no "Ada" '!130'
  run questions_on_screen no
  [ "$status" -eq 130 ]
  [[ $(said "$output") == *"Stopped. Nothing was changed."* ]]
}

@test "screens: no layout from nova-install-start asks for one first" {
  questions_setup
  NOVA_KEYMAP='' 
  loadkeys() { :; }
  stub_gum "German (de)" '!1' '!1'
  run questions_on_screen no
  [ "$(sed -n 2p "$GUM_LOG" | cut -d' ' -f1)" = choose ]
}

@test "disk list: the size and model in columns, then what is on it, the largest first, as much as fits" {
  questions_setup
  lsblk_disks() {
    disks_json <<<"nvme0n1 $((953 * GiB)) false false nvme WD_BLACK
sda $((477 * GiB)) false false sata Samsung"
  }
  disk_contents() {
    case $1 in
      /dev/nvme0n1) printf '%s\n' 'nvme0n1p1  260M  vfat  "SYSTEM"' 'nvme0n1p2  16M  no file system' 'nvme0n1p3  952.6G  ntfs  "Windows"' ;;
      /dev/sda) echo 'sda1  476.9G  ext4' ;;
    esac
  }
  [ "$(disk_held /dev/nvme0n1)" = '"Windows" ntfs 952.6G  ·  "SYSTEM" vfat 260M' ]
  [ "$(disk_held /dev/nvme0n1 40)" = '"Windows" ntfs 952.6G  ·  +1 more' ]
  [ "$(disk_held /dev/nvme0n1 25)" = '"Windows" ntfs 952.6G' ]
  # The largest cut short where it alone does not fit, its label first.
  [ "$(disk_held /dev/nvme0n1 15)" = '"Windows" nt...' ]
  [ "$(disk_held /dev/nvme0n1 10)" = '2 partitions' ]
  [ "$(disk_held /dev/sda)" = 'ext4 476.9G' ]
  [ "$(disk_held /dev/sda 8)" = '1 partition' ]
  stub_gum 1
  COLUMNS=100 step_disk 2>/dev/null
  [ "${DISK_LINE%%$'\t'*}" = /dev/sda ]
  # The list runs past the column, to 80 wide.
  grep -q -- 'nvme0n1    1.0 TB  WD_BLACK  ·  "Windows" ntfs 952.6G  ·  "SYSTEM" vfat 260M' "$GUM_LOG"
  grep -q -- 'sda      512.2 GB  Samsung   ·  ext4 476.9G' "$GUM_LOG"
}

# A backup drive is told from the disk to erase by its label: on an 80-column
# console, beside a long model name, the label still shows.
@test "disk list: at 80 columns, a labelled partition's name shows beside a long model" {
  questions_setup
  lsblk_disks() { disks_json <<<"sdb $((2000 * 1000 * 1000 * 1000)) false false sata WDC_WD20EZRZ-00Z5HB0"; }
  disk_contents() { echo 'sdb1  1.8T  ext4  "Backup"'; }
  stub_gum 0
  COLUMNS=80 step_disk 2>/dev/null
  grep -q -- 'sdb  2.0 TB  WDC_WD20EZRZ-00Z5HB0  ·  "Backup" ext4 1.8T' "$GUM_LOG"
  fails grep -q 'partitions\?\b' "$GUM_LOG"
}

@test "summary: the disk that is erased in the warning colour, the labels in grey" {
  questions_setup
  DISK_LINE=$(candidate_disks) ENCRYPT=no ACCOUNT=ada FULLNAME=Ada COMPUTER=nova TIMEZONE=UTC KEYMAP=us
  summary_box 2>"$SCRATCH/box"
  grep -q $'\e\\[33mErase        \e\\[97mvda  85.9 GB  Disk' "$SCRATCH/box"
  grep -q $'\e\\[90mAccount      \e\\[37mAda (ada)' "$SCRATCH/box"
  grep -q $'             \e\\[90mvda1  80G  ext4' "$SCRATCH/box"
}

@test "the keyboard layout: by name, the default on top, or typed in" {
  questions_setup
  stub_gum "German (de)"
  [ "$(choose_keymap es 2>/dev/null)" = de ]
  stub_gum "Other..." it
  [ "$(choose_keymap es 2>/dev/null)" = it ]
  # A layout not in the list is offered on top all the same.
  stub_gum '!1'
  run choose_keymap us-intl
  [ "$status" -eq 1 ]
  stub_gum "Other..." xx "Spanish (es)"
  run choose_keymap es
  [ "${lines[-1]}" = es ]
  [[ $(said "$output") == *"There's no layout called 'xx'."* ]]
}

@test "the keyboard layout: Ctrl+C stops, also when typing one in, and --keymap says so" {
  questions_setup
  stub_gum '!130'
  run choose_keymap es
  [ "$status" -eq 130 ]
  stub_gum "Other..." '!130'
  run choose_keymap es
  [ "$status" -eq 130 ]
  stub_gum '!130'
  run main --keymap es
  [ "$status" -eq 130 ]
  [[ $(said "$output") == *"Stopped. Nothing was changed."* ]]
  # Esc keeps the default.
  stub_gum '!1'
  run main --keymap es
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = es ]
}

@test "the time zone: the one chosen before on top, else UTC, and the rest after" {
  questions_setup
  zone_names() { printf '%s\n' Africa/Abidjan Europe/Rome UTC; }
  stub_gum UTC
  [ "$(choose_timezone "" 2>/dev/null)" = UTC ]
  [ "$(paste -sd' ' "$GUM_LOG.filter")" = "UTC Africa/Abidjan Europe/Rome" ]
  stub_gum Europe/Rome
  choose_timezone Europe/Rome >/dev/null 2>&1
  [ "$(paste -sd' ' "$GUM_LOG.filter")" = "Europe/Rome Africa/Abidjan UTC" ]
}

# A zoneinfo folder without tzdata's lists is UTC alone, as nova time has it.
# The list's rest, then, is none, and its grep's failure under pipefail made
# the question fail: Enter on UTC went back a step instead of on.
@test "the time zone: UTC alone is a list too, and choosing it goes on" {
  questions_setup
  rm "$NOVA_ZONEINFO/tzdata.zi"
  [ "$(zone_names)" = UTC ]
  stub_gum nova UTC
  step_computer 2>/dev/null
  [ "$COMPUTER" = nova ]
  [ "$TIMEZONE" = UTC ]
  [ "$(cat "$GUM_LOG.filter")" = UTC ]
  [ "$(gum_replies_left)" -eq 0 ]
}

@test "screens: a portable install onto the disk nova usb picked, with encryption already chosen" {
  questions_setup
  portable_mode
  PORTABLE_DISK=/dev/sdb
  lsblk_disks() { disks_json <<<"sdb $((64 * GiB)) true false usb Extreme"; }
  DISK_LINE=$(candidate_disks)
  NOVA_KEYMAP=es
  # Encryption (Yes, already picked), its passphrase twice, you, the computer
  # (its name as offered), the zone, erase.
  stub_gum yes disk-pass1 disk-pass1 "Ada Lovelace" "" s3cret-pass s3cret-pass nova-usb Europe/Rome erase
  questions_on_screen no 2>"$SCRATCH/screens"
  uncolour "$SCRATCH/screens"
  [ "$(gum_replies_left)" = 0 ]
  [ "$ENCRYPT" = yes ]
  [ "$DISK_PASSPHRASE" = disk-pass1 ]
  [ "$COMPUTER" = nova-usb ]
  fails grep -q 'Which disk' "$GUM_LOG"
  grep -q -- '--selected Yes, with a passphrase at every startup' "$GUM_LOG"
  grep -q -- '--value nova-usb' "$GUM_LOG"
  grep -q 'Portable Nova' "$SCRATCH/screens"
  grep -q 'Erase        sdb  68.7 GB  Extreme' "$SCRATCH/screens"
  grep -q 'Portable     Starts any PC from its boot menu' "$SCRATCH/screens"
}

@test "answers: portable=yes makes a portable install, onto a USB disk" {
  questions_setup
  lsblk_disks() { disks_json <<<"sdb $((64 * GiB)) true false usb Extreme"; }
  answers portable=yes disk=/dev/sdb fullname="Ada Lovelace" password=s3cret-pass
  [[ $(answer portable) == yes ]]
  portable_mode
  answers_from_file
  [ "${DISK_LINE%%$'\t'*}" = /dev/sdb ]
  # The answers file says what it wants: no encryption unless it asks.
  [ "$ENCRYPT" = no ]
  [ "$PORTABLE" = 1 ]
}

@test "the installer lists the USB disks a portable install would take" {
  run bash -c 'source "$1"
    boot_disk() { :; }
    lsblk_disks() {
      echo "{\"blockdevices\":[{\"name\":\"sdb\",\"path\":\"/dev/sdb\",\"size\":68719476736,\"type\":\"disk\",\"rm\":true,\"ro\":false,\"tran\":\"usb\"},{\"name\":\"nvme0n1\",\"path\":\"/dev/nvme0n1\",\"size\":512110190592,\"type\":\"disk\",\"rm\":false,\"ro\":false,\"tran\":\"nvme\"}]}"
    }
    main --portable-disks' _ "$REPO_ROOT/installer/nova-install"
  [ "$status" -eq 0 ]
  [ "$output" = /dev/sdb ]
}

# The live system's fprintd and shadow tools, stubbed: busctl answers with the
# readers in $READERS, fprintd-enroll prints $ENROLL and files a print when the
# last line completes. The new system is in the scratch.
fingerprint_stubs() {
  export NOVA_FPRINT_DIR="$SCRATCH/fprint" READERS=1
  FPRINT_DIR=$NOVA_FPRINT_DIR TARGET=$SCRATCH/target
  mkdir -p "$SCRATCH/bin" "$TARGET"
  printf '#!/bin/bash\n[[ $READERS == 0 ]] && echo "ao 0" || echo "ao 1 \\"/net/reactivated/Fprint/Device/0\\""\n' >"$SCRATCH/bin/busctl"
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/id"
  printf '#!/bin/bash\necho "useradd $*" >>"$SCRATCH/calls"\n' >"$SCRATCH/bin/useradd"
  cat >"$SCRATCH/bin/fprintd-enroll" <<'STUB'
#!/bin/bash
echo "fprintd-enroll $*" >>"$SCRATCH/calls"
printf '%s\n' "Using device /net/reactivated/Fprint/Device/0" "Enrolling right-index-finger finger." $ENROLL
if [[ $ENROLL == *enroll-completed ]]; then
  mkdir -p "$NOVA_FPRINT_DIR/${@: -1}/synaptics/0"
  echo print >"$NOVA_FPRINT_DIR/${@: -1}/synaptics/0/7"
fi
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH" SCRATCH
}

@test "fingerprint_reader: only a reader fprintd can drive counts" {
  fingerprint_stubs
  fingerprint_reader
  READERS=0 fails fingerprint_reader
}

@test "enroll_fingerprint: a stand-in account, the stages as words, and the print for the new system" {
  fingerprint_stubs
  export ENROLL="Enroll-result:enroll-stage-passed Enroll-result:enroll-retry-scan Enroll-result:enroll-completed"
  run enroll_fingerprint nova
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Again."*"Not read."*"Done."* ]]
  grep -qx 'useradd -M -s /usr/bin/nologin nova' "$SCRATCH/calls"
  grep -qx 'fprintd-enroll -f right-index-finger nova' "$SCRATCH/calls"
  copy_fingerprints nova
  [ "$(cat "$TARGET/var/lib/fprint/nova/synaptics/0/7")" = print ]
  [ "$(stat -c %a "$TARGET/var/lib/fprint")" = 700 ]
}

@test "enroll_fingerprint: no print, no success, and nothing to copy" {
  fingerprint_stubs
  export ENROLL="Enroll-result:enroll-failed"
  run enroll_fingerprint nova
  [ "$status" -ne 0 ]
  copy_fingerprints nova
  [ ! -e "$TARGET/var/lib/fprint" ]
}

@test "answers: the after= script runs in the new system, next to the answers file" {
  export NOVA_TARGET="$SCRATCH/target" NOVA_INSTALL_LOG="$SCRATCH/log"
  TARGET=$NOVA_TARGET LOG=$NOVA_INSTALL_LOG
  mkdir -p "$TARGET/root"
  in_target() { echo "in_target $*" >>"$SCRATCH/calls"; }
  run_after
  [ ! -e "$SCRATCH/calls" ]
  answers after=probe
  printf '#!/bin/bash\n' >"$SCRATCH/probe"
  run_after
  [ "$(cat "$SCRATCH/calls")" = "in_target /root/nova-after" ]
  [ ! -e "$TARGET/root/nova-after" ]
  answers after=missing
  run run_after
  [ "$status" -ne 0 ]
}

@test "as_user: the new account's commands get an environment of their own, not the live root's" {
  in_target() { printf '%s\n' "$@" >"$SCRATCH/args"; }
  XDG_RUNTIME_DIR=/run/user/0 as_user nova nova-theme set white
  run cat "$SCRATCH/args"
  [ "${lines[0]}" = runuser ]
  [ "${lines[2]}" = nova ]
  [ "${lines[4]}" = env ]
  [ "${lines[5]}" = -i ]
  [[ $output == *"HOME=/home/nova"* && $output == *"PATH=/usr/lib/nova/bin:/usr/bin"* ]]
  [[ $output != *XDG_RUNTIME_DIR* ]]
  # Its output goes to the log: no terminal for tput to ask about.
  [[ $output == *"TERM=dumb"* ]]
  [ "${lines[-3]}" = nova-theme ] && [ "${lines[-1]}" = white ]
}

@test "steps: each one's seconds go into the log, and a step that fails says so to its caller" {
  LOG=$SCRATCH/log
  : >"$LOG"
  step "Partitioning and formatting" true
  fails step "Checking the packages" false
  grep -qx ':: nova-install step: Partitioning and formatting: [0-9]*\.[0-9] s' "$LOG"
  grep -qx ':: nova-install step: Checking the packages: [0-9]*\.[0-9] s' "$LOG"
  grep -qx '==> Partitioning and formatting' "$LOG"
}

@test "pacstrap's output: onto the terminal and into the log, and each of its parts timed" {
  LOG=$SCRATCH/log
  : >"$LOG"
  printf '%s\n' '==> Creating install root at /mnt' ':: Synchronizing package databases...' \
    ':: Retrieving packages...' ' acl-2.4.0-1-x86_64 downloading...' 'checking keyring...' \
    'checking package integrity...' ':: Processing package changes...' 'installing acl...' \
    ':: Running post-transaction hooks...' '(1/1) Arming ConditionNeedsUpdate...' | pacstrap_feed 2>"$SCRATCH/terminal"
  grep -qx 'installing acl...' "$SCRATCH/terminal"
  grep -qx 'installing acl...' "$LOG"
  run sed -n 's/^:: nova-install step: \(.*\): [0-9.]* s$/\1/p' "$LOG"
  [ "$output" = "$(printf '%s\n' 'Packages: keyring and lists' 'Packages: fetching' 'Packages: checking signatures' 'Packages: unpacking' 'Packages: hooks')" ]
}

@test "progress: each step is in one of the view's parts, which are only those this install has" {
  [ "$(progress_row "Subvolumes and swap file")" = "Preparing the disk" ]
  [ "$(progress_row "Packages, in all")" = "Installing the packages" ]
  [ "$(progress_row Account)" = "Setting up the system" ]
  [ "$(progress_row "After script")" = Finishing ]
  INTERNET=yes
  offline_repo_ready() { return 1; }
  progress_rows
  [ "${PROGRESS_ROWS[0]}" = "Checking the packages" ]
  [ "${PROGRESS_ROWS[5]}" = "Installing the apps" ]
  # From the stick, with a package it lacks from the internet: the
  # packages are checked online too.
  offline_repo_ready() { return 0; }
  ONLINE_TOO=1 progress_rows
  [ "${PROGRESS_ROWS[0]}" = "Checking the packages" ]
  # Offline, and with an answers file that says apps=no: neither.
  answer_or() { echo no; }
  progress_rows
  [ "${PROGRESS_ROWS[*]}" = "Preparing the disk Installing the packages Setting up the system Installing the boot loader Finishing" ]
  # A weight for each, the packages' the sum of their parts'.
  [ "${#PROGRESS_WEIGHTS[@]}" -eq "${#PROGRESS_ROWS[@]}" ]
  [ "${PROGRESS_WEIGHTS[1]}" -eq $((25 + 5 + 90 + 135 + 55)) ]
  # An encrypted disk weighs more, and so do the packages from the internet.
  offline_repo_ready() { return 1; }
  ENCRYPT=yes progress_rows
  [ "${PROGRESS_WEIGHTS[1]}" -gt 15 ]
  [ "${PROGRESS_PACKAGE_PARTS[1]}" -gt 5 ]
  [ "${PROGRESS_WEIGHTS[2]}" -eq $((25 + PROGRESS_PACKAGE_PARTS[1] + 90 + 135 + 55)) ]
  # Offline, from the stick: no part for the apps, which only leave Chrome
  # for later.
  answer_or() { echo "$2"; }
  offline_repo_ready() { return 0; }
  INTERNET=no
  progress_rows
  [ "${PROGRESS_ROWS[*]}" = "Preparing the disk Installing the packages Setting up the system Installing the boot loader Finishing" ]
}

@test "progress: a part's clock moves the bar up to four fifths of its time, then ever slower, never to the end" {
  local share last=-1 t
  progress_by_clock share 0 100
  [ "$share" -eq 0 ]
  progress_by_clock share 40 100
  [ "$share" -eq 400 ]
  progress_by_clock share 80 100
  [ "$share" -eq 800 ]
  for t in 0 10 50 79 80 81 100 150 300 1000 100000; do
    progress_by_clock share "$t" 100
    [ "$share" -ge "$last" ]
    [ "$share" -lt 980 ]
    last=$share
  done
  [ "$last" -gt 970 ]
  # A part of no weight at all is no division by zero.
  progress_by_clock share 5 0
}

@test "progress: its rows are set once the stick is known to need the internet or not" {
  local rows online
  rows=$(grep -n '^ *progress_rows$' "$REPO_ROOT/installer/nova-install" | cut -d: -f1)
  online=$(grep -n 'ONLINE_TOO=1' "$REPO_ROOT/installer/nova-install" | cut -d: -f1)
  [ -n "$rows" ]
  [ -n "$online" ]
  [ "$online" -lt "$rows" ]
}

@test "progress: a view that is gone gets no more news, and the screen and keyboard are given back" {
  LOG=$SCRATCH/log
  : >"$LOG"
  sleep 60 &
  PROGRESS_PID=$!
  kill "$PROGRESS_PID"
  wait "$PROGRESS_PID" 2>/dev/null || true
  seen() {
    exec 7>"$SCRATCH/events" 8>"$SCRATCH/screen" 9>"$SCRATCH/out" 6</dev/null 2>>"$LOG" >>"$LOG"
    PROGRESS=1
    # The step that finds the view gone is in the log; what is said after it
    # is on the screen again, as plain words.
    step "Copying" true
    info "Still installing"
    echo "Its output"
  }
  run seen
  [ ! -s "$SCRATCH/events" ]
  grep -qx '==> Copying' "$LOG"
  grep -q 'Still installing' "$SCRATCH/screen"
  grep -qx 'Its output' "$SCRATCH/out"
}

@test "progress: pacstrap's package count is read from its own line, as a number" {
  LOG=$SCRATCH/log
  : >"$LOG"
  exec 7>"$SCRATCH/events"
  PROGRESS=1 PROGRESS_PID=$$
  offline_repo_ready() { return 1; }
  printf '%s\n' ':: Synchronizing package databases...' 'Packages (08) a-1-1' 'warning: Packages (2) is not this line' \
    'Packages ($(touch '"$SCRATCH"'/ran)) b-1-1' ':: Processing package changes...' 'installing a...' | pacstrap_feed 2>/dev/null
  exec 7>&-
  [ ! -e "$SCRATCH/ran" ]
  run cat "$SCRATCH/events"
  [ "${lines[0]}" = $'part\tInstalling\t8' ]
  [ "${lines[1]}" = $'count\t1\t8\ta' ]
}

@test "progress: steps and pacstrap's counts go to the view; what is said, and pacstrap's lines, only into the log" {
  LOG=$SCRATCH/log
  : >"$LOG"
  exec 7>"$SCRATCH/events"
  PROGRESS=1 PROGRESS_PID=$$
  offline_repo_ready() { return 1; }
  step "Boot configuration" info "A 31 GiB swap file" 2>>"$LOG"
  printf '%s\n' ':: Synchronizing package databases...' ' core downloading...' 'Packages (2) acl-2.4.0-1  mesa-1:25.2.3-1' \
    ':: Retrieving packages...' ' acl-2.4.0-1-x86_64 downloading...' 'checking keyring...' \
    ':: Processing package changes...' 'installing acl...' 'installing mesa...' \
    ':: Running post-transaction hooks...' '( 5/36) Updating linux initcpios...' | pacstrap_feed 2>"$SCRATCH/terminal"
  exec 7>&-
  [ ! -s "$SCRATCH/terminal" ]
  grep -qx 'installing mesa...' "$LOG"
  grep -qx 'A 31 GiB swap file' "$LOG"
  run cat "$SCRATCH/events"
  [ "${lines[0]}" = $'step\tBoot configuration' ]
  [ "${lines[1]}" = $'part\tDownloading\t2' ]
  [ "${lines[2]}" = $'count\t1\t2\tacl-2.4.0-1-x86_64' ]
  [ "${lines[3]}" = $'part\tChecking signatures' ]
  [ "${lines[4]}" = $'part\tInstalling\t2' ]
  [ "${lines[5]}" = $'count\t1\t2\tacl' ]
  [ "${lines[6]}" = $'count\t2\t2\tmesa' ]
  [ "${lines[7]}" = $'part\tRunning hooks' ]
  [ "${lines[8]}" = $'count\t5\t36\tUpdating linux initcpios' ]
  [ "${#lines[@]}" -eq 9 ]
}

# What a test's feeder of the view's news sources: shown <view> <words>
# waits until the view has drawn <words> (its frames go to <view>), for 20 s
# at most, after which the test fails on what is missing. A feeder that
# slept instead took for granted a view drawn by then: one slow to start
# (a loaded computer) read the news of both sides of the sleep at once, and
# drew neither the first part's bar nor its count.
view_feeder() {
  /usr/bin/cat >"$SCRATCH/shown" <<'EOF'
shown() { local t; for ((t = 0; t < 400; t++)); do grep -q -- "$2" "$1" && return 0; sleep 0.05; done; }
frames() { grep -o $'\e\\[J' "$1" | wc -l; }
drawn() { local had=$(frames "$1") t; for ((t = 0; t < 400; t++)); do (($(frames "$1") < had + 2)) || return 0; sleep 0.05; done; }
EOF
}

@test "progress: the view is the wordmark, one bar for the whole install, how far it is and its clock, and nothing else" {
  printf '%s\n' 'installing acl...' ':: nova-install step: Boot configuration: 0.0 s' 'installing mesa...' >"$SCRATCH/log"
  printf '%s\n' $'step\tPartitioning and formatting' $'step\tPackages, in all' $'part\tInstalling\t712' $'count\t312\t712\tmesa' >"$SCRATCH/events"
  # The end once a frame has had the count, the last of the news.
  view_feeder
  COLUMNS=100 LINES=40 timeout 30 bash -c 'source "$1"; set +e; LOG=$3
    PROGRESS_ROWS=("Preparing the disk" "Installing the packages" Finishing) PROGRESS_WEIGHTS=(0 1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    { source "$4"; cat "$2"; shown "$5" "43%"; printf "end\tok\n"; } | progress_view' _ "$REPO_ROOT/installer/nova-install" "$SCRATCH/events" "$SCRATCH/log" "$SCRATCH/shown" "$SCRATCH/view" 2>"$SCRATCH/view" || true
  plain() { sed $'s/\e\\[[0-9;?]*[A-Za-z]//g'; }
  plain <"$SCRATCH/view" >"$SCRATCH/plain"
  # The wordmark, as the questions had it.
  grep -q '███████▄    ▄█████▄' "$SCRATCH/plain"
  # 312 of 712 packages unpacked, and that is all the install weighs: 43%,
  # on the bar's left edge, its clock on the right; the column is 64 wide,
  # from the 19th.
  grep -Eq '^ {18}43% +0:0[0-9]$' "$SCRATCH/plain"
  [ "$(grep -Ec '^ {18}▄{64}$' "$SCRATCH/plain")" -ge 1 ]
  # Nothing of the part, the package, the log or a list of steps.
  fails grep -q 'Installing\|mesa\|acl\|nova-install step\|Disk' "$SCRATCH/plain"
  # The last frame, at the end: the bar full, in the accent.
  grep -Eq '^ {18}100% +0:0[0-9]$' "$SCRATCH/plain"
  grep -q $'\e\\[35m▄\\{64\\}\e\\[90m\e\\[0m' "$SCRATCH/view"
}

@test "progress: every frame paints each row it covers, to the end, and the wordmark is where the questions had it" {
  : >"$SCRATCH/log"
  printf '%s\n' $'step\tPackages, in all' $'part\tInstalling\t10' $'count\t5\t10\tmesa' >"$SCRATCH/events"
  view_feeder
  COLUMNS=160 LINES=50 timeout 30 bash -c 'source "$1"; set +e; LOG=$3
    PROGRESS_ROWS=("Installing the packages" Finishing) PROGRESS_WEIGHTS=(1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    { source "$4"; cat "$2"; shown "$5" "50%"; printf "end\tok\n"; } | progress_view' _ "$REPO_ROOT/installer/nova-install" "$SCRATCH/events" "$SCRATCH/log" "$SCRATCH/shown" "$SCRATCH/view" 2>"$SCRATCH/view" || true
  plain() { sed $'s/\e\\[[0-9;?]*[A-Za-z]//g'; }
  # Each frame starts at the screen's top: every row it writes ends by
  # clearing what is left of it, the blank ones too, and the frame by
  # clearing what is below it.
  awk 'BEGIN { RS = "\033\\[H" } /\033\[J/ && !seen++ { print > first } { last = $0 } END { print last > final }' \
    first="$SCRATCH/first" final="$SCRATCH/final" "$SCRATCH/view"
  [ "$(grep -c '' "$SCRATCH/first")" -gt 15 ]
  [ "$(grep -vc $'\e\\[K$' "$SCRATCH/first")" -eq 1 ]
  [[ $(tail -n 1 "$SCRATCH/first") == *$'\e[J' ]]
  # The screen cleared once, at the start.
  [ "$(grep -o $'\e\\[2J' "$SCRATCH/view" | wc -l)" -eq 1 ]
  # The wordmark's first row as on every question's screen of the size.
  COLUMNS=160 LINES=50 ui_header 2>"$SCRATCH/header"
  local at
  at=$(plain <"$SCRATCH/header" | grep -n '[^ ]' | head -n 1 | cut -d: -f1)
  [ "$(plain <"$SCRATCH/first" | grep -n '[^ ]' | head -n 1 | cut -d: -f1)" = "$at" ]
  [ "$(plain <"$SCRATCH/final" | grep -n '[^ ]' | head -n 1 | cut -d: -f1)" = "$at" ]
}

# A graphics driver taking the console over, or a font set, changes the
# screen's size: the view lays itself out again, on a cleared screen.
@test "progress: a screen that changes size has the view laid out again for it, from a cleared screen" {
  : >"$SCRATCH/log"
  echo 100 >"$SCRATCH/cols"
  mkfifo "$SCRATCH/events"
  # Not on bats' own descriptor, and gone within 30 s whatever happens.
  LINES=40 timeout 30 bash -c 'source "$1"; set +e; LOG=$2
    cols_file=$3
    ui_columns() { local c; read -r c <"$cols_file"; echo "$c"; }
    PROGRESS_ROWS=("Installing the packages" Finishing) PROGRESS_WEIGHTS=(1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    progress_view' _ "$REPO_ROOT/installer/nova-install" "$SCRATCH/log" "$SCRATCH/cols" <"$SCRATCH/events" 2>"$SCRATCH/view" 3>&- &
  local view=$! t
  exec 5>"$SCRATCH/events"
  printf '%s\n' $'step\tPackages, in all' $'part\tInstalling\t10' $'count\t5\t10\tmesa' >&5
  for ((t = 0; t < 400; t++)); do grep -q '50%' "$SCRATCH/view" && break; sleep 0.05; done
  # 100 columns: the bar from the 19th; 160: from the 49th.
  grep -Eq $'^ {18}\e\\[35m▄{32}' "$SCRATCH/view"
  echo 160 >"$SCRATCH/cols"
  pkill -WINCH -P "$view"
  for ((t = 0; t < 400; t++)); do grep -Eq $'^ {48}\e\\[35m▄{32}' "$SCRATCH/view" && break; sleep 0.05; done
  printf 'end\tok\n' >&5
  exec 5>&-
  wait "$view"
  grep -Eq $'^ {48}\e\\[35m▄{32}' "$SCRATCH/view"
  [ "$(grep -o $'\e\\[2J' "$SCRATCH/view" | wc -l)" -eq 2 ]
}

@test "progress: the bar never goes back, and a failed install's stops where it was, in the error colour" {
  : >"$SCRATCH/log"
  # The packages counted to 600 of 700, then a smaller count of another part
  # (the fetching: 1 of 700) weighing nothing: the bar stays.
  printf '%s\n' $'step\tPackages, in all' $'part\tInstalling\t700' $'count\t600\t700\tmesa' >"$SCRATCH/events"
  # Each part's news once a frame has had the one before.
  view_feeder
  COLUMNS=100 LINES=40 timeout 30 bash -c 'source "$1"; set +e; LOG=$3
    PROGRESS_ROWS=("Installing the packages" Finishing) PROGRESS_WEIGHTS=(1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    { source "$4"; cat "$2"; shown "$5" "85%"; printf "%s\n" "part	Downloading	700" "count	1	700	acl"
      drawn "$5"; printf "end\tfail\n"; } | progress_view' _ "$REPO_ROOT/installer/nova-install" "$SCRATCH/events" "$SCRATCH/log" "$SCRATCH/shown" "$SCRATCH/view" 2>"$SCRATCH/view" || true
  plain() { sed $'s/\e\\[[0-9;?]*[A-Za-z]//g'; }
  plain <"$SCRATCH/view" >"$SCRATCH/plain"
  # Frame after frame, the bar reads the same or more, up to 85%.
  run sed -nE 's/^ *(Stopped at )?([0-9]+)%.*/\2/p' "$SCRATCH/plain"
  [ "$(sort -n <<<"$output")" = "$output" ]
  [ "${lines[-1]}" = 85 ]
  grep -Eq '^ +Stopped at 85% +0:0[0-9]$' "$SCRATCH/plain"
  # In the error colour.
  grep -q $'\e\\[31m▄' "$SCRATCH/view"
}

# The view's frames as the install's long minutes have them: drawn, and told
# of steps, until <frames> frames are on screen (each ends with \e[J), then
# the end; the log written as <writer> writes it meanwhile.
view_until_frames() { # view-file frames [writer]
  /usr/bin/cat >"$SCRATCH/feed" <<'EOF'
frames() { grep -o $'\e\\[J' "$1" | wc -l; }
printf '%s\n' "step	Packages, in all" "part	Installing	10" "count	5	10	mesa"
[[ -z $3 ]] || source "$3"
for ((t = 0; t < 400; t++)); do
  (($(frames "$1") < $2)) || break
  printf 'step\tPackages, in all\n'
  sleep 0.05
done
printf 'end\tfail\n'
EOF
  COLUMNS=100 LINES=40 /usr/bin/timeout 60 /usr/bin/bash -c 'source "$1"; set +e; LOG=$2
    command_not_found_handle() { echo "missing $1" >>"$RAN"; return 127; }
    PROGRESS_ROWS=("Installing the packages" Finishing) PROGRESS_WEIGHTS=(1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    PATH=$ORIGINAL_PATH /usr/bin/bash "$3" "$4" "$5" "$6" | progress_view' _ \
    "$REPO_ROOT/installer/nova-install" "$SCRATCH/log" "$SCRATCH/feed" "$1" "$2" "${3:-}" 2>"$1" || true
}

@test "progress: a frame runs no program, nor does a step's news: a view that drew many ran what one that drew one ran" {
  : >"$SCRATCH/log"
  # Each program the view and its header run, noted as it runs; one not
  # among them is noted as missing, so that none goes uncounted.
  mkdir "$SCRATCH/bin"
  local program
  for program in awk cat grep stty; do
    printf '#!/bin/sh\necho %s >>"$RAN"\nexec /usr/bin/%s "$@"\n' "$program" "$program" >"$SCRATCH/bin/$program"
    chmod +x "$SCRATCH/bin/$program"
  done
  ORIGINAL_PATH=$PATH RAN="$SCRATCH/ran-1" PATH="$SCRATCH/bin" view_until_frames "$SCRATCH/view-1" 1
  ORIGINAL_PATH=$PATH RAN="$SCRATCH/ran-8" PATH="$SCRATCH/bin" view_until_frames "$SCRATCH/view-8" 8
  (($(grep -o $'\e\\[J' "$SCRATCH/view-8" | wc -l) >= 8))
  [ -s "$SCRATCH/ran-1" ]
  fails grep -q missing "$SCRATCH/ran-1" "$SCRATCH/ran-8"
  # The wordmark's, as the view starts, and nothing for the frames after.
  [ "$(sort "$SCRATCH/ran-8")" = "$(sort "$SCRATCH/ran-1")" ]
}

@test "progress: an event its clock cut in two is read whole: the end is not lost" {
  : >"$SCRATCH/log"
  # The end's first half, then, once the view has drawn two frames (its
  # clock has run out on a read that had it), the rest.
  cat >"$SCRATCH/feed" <<'EOF'
frames() { grep -o $'\e\\[J' "$1" | wc -l; }
drawn() { local had=$(frames "$1") t; for ((t = 0; t < 400; t++)); do (($(frames "$1") < had + 2)) || return 0; sleep 0.05; done; }
printf '%s\n' "step	Packages, in all" "part	Installing	10" "count	5	10	mesa"
drawn "$1"
printf 'end\t'
drawn "$1"
printf 'fail\n'
EOF
  COLUMNS=100 LINES=40 timeout 30 bash -c 'source "$1"; set +e; LOG=$2
    PROGRESS_ROWS=("Installing the packages" Finishing) PROGRESS_WEIGHTS=(1000 0)
    PROGRESS_PACKAGE_PARTS=(0 0 0 1000 0)
    bash "$3" "$4" | progress_view' _ "$REPO_ROOT/installer/nova-install" "$SCRATCH/log" "$SCRATCH/feed" "$SCRATCH/view" 2>"$SCRATCH/view"
  sed $'s/\e\\[[0-9;?]*[A-Za-z]//g' "$SCRATCH/view" | grep -Eq 'Stopped at 50%'
}

@test "progress: a failed install's view, then the log's last lines and where the whole log is" {
  LOG=$SCRATCH/log
  printf '%s\n' 'first' ':: nova-install step: Boot loader: 1.0 s' 'nova-boot-check: 1 problem' >"$LOG"
  progress_tail 2>"$SCRATCH/tail"
  grep -q "The log's last lines:" "$SCRATCH/tail"
  grep -q '  nova-boot-check: 1 problem' "$SCRATCH/tail"
  fails grep -q 'nova-install step' "$SCRATCH/tail"
  # Read with no spaces or line breaks: the line wraps at 64 columns, and
  # the log's path, below a long TMPDIR, is broken where it gets there.
  want="The whole log: $LOG"
  [[ $(plain <"$SCRATCH/tail" | tr -d ' \n') == *"${want// /}"* ]]
  # Off a screen: no view, and the install's lines as they come.
  progress_start 2>"$SCRATCH/plain-start"
  [ "$PROGRESS" = 0 ]
  [ ! -s "$SCRATCH/plain-start" ]
}

# On a terminal (script gives one): under the view, what the install's
# commands print and their errors go to the log, they read nothing from the
# keyboard, and what is typed is not echoed; all three come back at its end.
@test "progress: under the view, nothing a command prints reaches the screen, and the keyboard is the view's" {
  LOG=$SCRATCH/log
  : >"$LOG"
  cat >"$SCRATCH/install" <<EOF
source "$REPO_ROOT/installer/nova-install"
set +e
LOG=$LOG
PROGRESS_ROWS=(Finishing) PROGRESS_WEIGHTS=(10)
progress_start
echo "a command's output"
echo "a command's error" >&2
read -r -t 1 typed && echo "read: \$typed"
stty -a </dev/tty | grep -o -- ' -echo ' >>"$SCRATCH/echo"
progress_end ok
stty -a </dev/tty | grep -o -- ' echo ' >>"$SCRATCH/echo"
echo "after the view"
EOF
  run script -qec "bash $SCRATCH/install" /dev/null
  [[ $output == *"after the view"* ]]
  [[ $output != *"a command's"* ]]
  grep -qx "a command's output" "$LOG"
  grep -qx "a command's error" "$LOG"
  fails grep -q 'read:' "$LOG"
  [ "$(paste -sd'|' "$SCRATCH/echo")" = ' -echo | echo ' ]
}

# Killed, the install runs no progress_end: the view, which would draw on
# for good, ends of itself, and gives the keyboard its echo back.
@test "progress: an install that dies without its end leaves no view, and the keyboard's echo back" {
  LOG=$SCRATCH/log
  : >"$LOG"
  cat >"$SCRATCH/install" <<EOF
source "$REPO_ROOT/installer/nova-install"
set +e
LOG=$LOG
PROGRESS_ROWS=(Finishing) PROGRESS_WEIGHTS=(10)
progress_start
echo "\$PROGRESS_PID" >"$SCRATCH/view-pid"
stty -a </dev/tty | grep -o -- ' -echo ' >>"$SCRATCH/echo"
kill -9 \$\$
EOF
  cat >"$SCRATCH/outer" <<EOF
bash "$SCRATCH/install"
view=\$(cat "$SCRATCH/view-pid")
# Running: a zombie has ended (where the PID 1 the orphaned view goes to
# reaps nothing, as a container's without --init).
running() { local state; read -r _ _ state _ <"/proc/\$1/stat" 2>/dev/null && [[ \$state != Z ]]; }
for ((t = 0; t < 200; t++)); do running "\$view" || break; sleep 0.05; done
if running "\$view"; then echo "the view goes on"; kill "\$view"; fi
stty -a </dev/tty | grep -o -- ' echo ' >>"$SCRATCH/echo"
EOF
  run timeout 30 script -qec "bash $SCRATCH/outer" /dev/null 3>&-
  [[ $output != *"the view goes on"* ]]
  [ "$(paste -sd'|' "$SCRATCH/echo")" = ' -echo | echo ' ]
}

# Under the view, every command's output goes to the log, which the new
# system keeps: the account's password, the disk's passphrase and the Wi-Fi's
# go on stdin or into files of root's alone, never there. The programs that
# take them are stubs that read their stdin as those do, and print their
# arguments, as a program that fails does.
@test "progress: under the view, no password, passphrase or Wi-Fi password reaches the install's log" {
  local program
  LOG=$SCRATCH/log
  : >"$LOG"
  mkdir -p "$SCRATCH/bin" "$SCRATCH/target/etc/sudoers.d" "$SCRATCH/target/etc/greetd" "$SCRATCH/target/usr/share/nova/session"
  echo 'user = "@NOVA_USER@"' >"$SCRATCH/target/usr/share/nova/session/greetd.toml"
  for program in cryptsetup arch-chroot; do
    printf '#!/bin/bash
cat >/dev/null
echo "%s $*"
echo "%s: done" >&2
' "$program" "$program" >"$SCRATCH/bin/$program"
    chmod +x "$SCRATCH/bin/$program"
  done
  cat >"$SCRATCH/install" <<EOF
source "$REPO_ROOT/installer/nova-install"
set +e
LOG=$LOG TARGET=$SCRATCH/target PATH=$SCRATCH/bin:\$PATH NOVA_IWD_DIR=$SCRATCH/iwd IWD_DIR=$SCRATCH/iwd
ENCRYPT=yes DISK_PASSPHRASE='luks-Secret-4821' PASSWORD='account-Secret-7316'
iwd_write_psk "Home Net" 'wifi-Secret-5940'
PROGRESS_ROWS=(Finishing) PROGRESS_WEIGHTS=(10)
progress_start
step "Partitioning and formatting" encrypt_root /dev/nvme0n1p2
step "Account" create_user ada "Ada Lovelace" "\$PASSWORD"
step "Services" enable_services
progress_end ok
echo "after the view"
EOF
  run script -qec "bash $SCRATCH/install" /dev/null
  [[ $output == *"after the view"* ]]
  # The steps ran, under the view, into the log.
  grep -q '^+ cryptsetup luksFormat' "$LOG"
  grep -q 'arch-chroot .* chpasswd' "$LOG"
  grep -q '^psk=wifi-Secret-5940$' "$SCRATCH/target/etc/NetworkManager/system-connections/Home Net.nmconnection"
  fails grep -q 'luks-Secret-4821' "$LOG"
  fails grep -q 'account-Secret-7316' "$LOG"
  fails grep -q 'wifi-Secret-5940' "$LOG"
  [[ $output != *Secret* ]]
}

@test "progress: m:ss, and h:mm:ss past an hour" {
  local clock
  progress_clock clock 624
  [ "$clock" = 1:02 ]
  progress_clock clock 37249
  [ "$clock" = 1:02:04 ]
  progress_clock clock 0
  [ "$clock" = 0:00 ]
}

@test "the table of times: every step in the log's order, the packages' parts under them, and the whole install" {
  LOG=$SCRATCH/log
  printf '%s\n' 'pacman says' ':: nova-install step: Partitioning and formatting: 2.3 s' \
    ':: nova-install step: Packages: fetching: 41.2 s' ':: nova-install step: Packages, in all: 140.0 s' >"$LOG"
  INSTALL_STARTED=$(now_us)
  run step_table
  [ "${lines[0]}" = "The install's steps and their times:" ]
  [[ ${lines[1]} =~ ^\ \ Partitioning\ and\ formatting\ +2\.3\ s$ ]]
  [[ ${lines[2]} =~ ^\ \ \ \ fetching\ +41\.2\ s$ ]]
  [[ ${lines[3]} =~ ^\ \ Packages,\ in\ all\ +140\.0\ s$ ]]
  [[ ${lines[4]} =~ ^\ \ In\ all\ +0\.[0-9]\ s$ ]]
}

@test "computer_model: the maker's name for it, or the fallback where the firmware gives none" {
  export NOVA_DMI_PATH=$SCRATCH/dmi
  DMI=$NOVA_DMI_PATH
  mkdir -p "$DMI"
  [ "$(computer_model "this computer")" = "this computer" ]
  echo Framework >"$DMI/sys_vendor"
  echo A6 >"$DMI/product_version"
  echo "Laptop 13 (AMD Ryzen 7040Series)" >"$DMI/product_name"
  [ "$(computer_model unknown)" = "Laptop 13 (AMD Ryzen 7040Series)" ]
}

# --- the apps ------------------------------------------------------------------

@test "apps: Chrome online, through the step's own sudo rule, and nothing else; offline or failed, the new system installs it once online" {
  export NOVA_TARGET=$SCRATCH/mnt
  TARGET=$NOVA_TARGET
  mkdir -p "$TARGET/etc/sudoers.d"
  curl() { return 0; }
  mount() { return 0; }
  # The step's sudo rule, and the file that leaves Chrome for later, as they
  # are written.
  install() {
    case $* in
      *nova-install-apps.sudoers*) cat >"$SCRATCH/rule" ;;
      *" $TARGET/var/lib/nova/browser-pending") cat >"$SCRATCH/pending" ;;
    esac
  }
  rm() { :; }
  umount() { return 0; }
  as_user() { shift; echo "$*" >>"$SCRATCH/ran"; [[ -z ${CHROME_FAILS:-} ]]; }
  install_apps ada 2>/dev/null
  # Only the install the apps' builds go in through: no pacman of sudo's.
  [ "$(cat "$SCRATCH/rule")" = 'ada ALL=(root) NOPASSWD: /usr/lib/nova/bin/nova-update-apply --packages-only *' ]
  # Chrome alone: VS Code, Claude Code and Codex are the App Center's.
  [ "$(cat "$SCRATCH/ran")" = 'nova-apps-install --noconfirm --only google-chrome' ]
  # Built: nothing left for later.
  [ ! -e "$SCRATCH/pending" ]
  [ "$CHROME_LATER" = 0 ]
  # A build that fails is said, the install goes on, and the new system
  # builds Chrome for the account once online (nova-browser-install).
  CHROME_FAILS=1 run install_apps ada
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Chrome did not install here; it installs by itself once the computer is online."* ]]
  [ "$(cat "$SCRATCH/pending")" = ada ]
  # Offline: nothing built, the same file, and one line that says so.
  command rm "$SCRATCH/pending"
  curl() { return 7; }
  : >"$SCRATCH/ran"
  run install_apps ada
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"No internet: Chrome installs by itself once the computer is online."* ]]
  [ ! -s "$SCRATCH/ran" ]
  [ "$(cat "$SCRATCH/pending")" = ada ]
  # The last screen says so again, under "Nova is installed".
  install_apps ada 2>/dev/null
  [ "$CHROME_LATER" = 1 ]
  sed -n '/^main() {/,/^}/p' "$REPO_ROOT/installer/nova-install" |
    grep -qF '((!CHROME_LATER)) || info "Chrome installs by itself once the computer is online."'
}

@test "the skel: Chrome for the web, web pages and PDFs, as the account starts" {
  local list=$REPO_ROOT/data/skel/.config/mimeapps.list type
  for type in x-scheme-handler/http x-scheme-handler/https text/html application/pdf; do
    grep -qx "$type=google-chrome.desktop" "$list"
  done
  fails grep -q firefox "$list"
}

# snap-pac takes a snapshot before and after each package goes in once
# snapper has a configuration: the apps' would start the new system's history
# with snapshots of a system nobody has used.
@test "the install: snapper's configuration after the apps, and the stick read ahead from before the questions to the packages' end" {
  local install=$REPO_ROOT/installer/nova-install apps snapshots prefetch questions packages
  apps=$(grep -n '^ *.*step "Apps"' "$install" | cut -d: -f1)
  snapshots=$(grep -n '^ *step "Snapshots"' "$install" | cut -d: -f1)
  prefetch=$(grep -n '^ *prefetch_packages ' "$install" | cut -d: -f1)
  questions=$(grep -n '^ *questions_on_screen ' "$install" | cut -d: -f1)
  packages=$(grep -n '^ *step "Packages, in all"' "$install" | cut -d: -f1)
  [ -n "$apps" ]
  [ -n "$snapshots" ]
  [ -n "$prefetch" ]
  [ -n "$questions" ]
  [ -n "$packages" ]
  [ "$apps" -lt "$snapshots" ]
  [ "$prefetch" -lt "$questions" ]
  [ "$(sed -n "$((packages + 1))s/^ *//p" "$install")" = prefetch_stop ]
  # And whatever ends the installer stops it.
  sed -n '/^leave() {/,/^}/p' "$install" | grep -q '^ *prefetch_stop$'
}

@test "reading ahead: the stick's files for what pacman would install, each signature first" {
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  touch "$NOVA_OFFLINE_REPO/a-1-1-x86_64.pkg.tar.zst" "$NOVA_OFFLINE_REPO/b-1-1-any.pkg.tar.zst"
  pacman() { echo "$*" >"$SCRATCH/pacman"; printf '%s\n' a-1-1-x86_64.pkg.tar.zst gone-1-1-any.pkg.tar.zst ../b-1-1-any.pkg.tar.zst b-1-1-any.pkg.tar.zst; }
  run stick_files a b
  [ "$output" = "$(printf "$NOVA_OFFLINE_REPO/%s\n" a-1-1-x86_64.pkg.tar.zst.sig a-1-1-x86_64.pkg.tar.zst b-1-1-any.pkg.tar.zst.sig b-1-1-any.pkg.tar.zst)" ]
  [[ $(cat "$SCRATCH/pacman") == *"-Sp --print-format %f -- a b" ]]
}

@test "reading ahead: as much as leaves the live system a gigabyte, read through, and stopped with all it started" {
  echo "MemAvailable:    3145728 kB" >"$NOVA_MEMINFO"
  [ "$(prefetch_budget)" -eq $((2 * GiB)) ]
  echo "MemAvailable:    512000 kB" >"$NOVA_MEMINFO"
  [ "$(prefetch_budget)" -eq 0 ]
  # Up to the budget, and no further.
  head -c 100 /dev/zero >"$SCRATCH/one"
  head -c 100 /dev/zero >"$SCRATCH/two"
  cat() { [[ $# -eq 0 ]] || echo "$*" >>"$SCRATCH/read"; command cat "$@"; }
  printf '%s\n' "$SCRATCH/one" "$SCRATCH/gone" "$SCRATCH/two" | prefetch_read 150
  unset -f cat
  [ "$(cat "$SCRATCH/read")" = "-- $SCRATCH/one" ]
  # Started only with the stick's packages and the memory for them, and
  # stopped with what it started.
  offline_repo_ready() { return 1; }
  prefetch_packages linux-nova
  [ -z "$PREFETCH_PID" ]
  offline_repo_ready() { return 0; }
  package_set() { echo base; }
  echo "MemAvailable:    8388608 kB" >"$NOVA_MEMINFO"
  stick_files() { sleep 30 & echo $! >"$SCRATCH/sleep"; wait; }
  prefetch_packages linux-nova
  [ -n "$PREFETCH_PID" ]
  local t
  for ((t = 0; t < 100; t++)); do [[ -s $SCRATCH/sleep ]] && break; sleep 0.05; done
  running "$(cat "$SCRATCH/sleep")"
  prefetch_stop
  [ -z "$PREFETCH_PID" ]
  for ((t = 0; t < 50; t++)); do running "$(cat "$SCRATCH/sleep")" || break; sleep 0.05; done
  fails running "$(cat "$SCRATCH/sleep")"
}
