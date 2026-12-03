#!/usr/bin/env bats
# nova-hw-packages: the packages a computer's hardware needs, from a sysfs, a
# cpuinfo and a model's profile of the test's own.

bats_require_minimum_version 1.5.0
load ../test_helper

packages="$REPO_ROOT/data/hardware/bin/nova-hw-packages"

setup() {
  setup_scratch
  export NOVA_CPUINFO="$SCRATCH/cpuinfo" NOVA_PCI_DEVICES_PATH="$SCRATCH/pci"
  # The profiles, and this computer's DMI fields, of the test's own: none,
  # unless a test makes them.
  export NOVA_HARDWARE="$SCRATCH/hardware" NOVA_DMI_PATH="$SCRATCH/dmi"
  mkdir -p "$NOVA_PCI_DEVICES_PATH" "$NOVA_HARDWARE" "$NOVA_DMI_PATH"
  # pacman as a system with linux-nova installed, unless $NO_LINUX_NOVA, and
  # an NVIDIA kernel module, unless $NO_NVIDIA_MODULE, and with the packages
  # in $DEPS installed as dependencies ($PROVIDER the one that provides
  # nvidia-utils); anything else is the real pacman's (the test below that
  # resolves Steam on package lists of its own).
  REAL_PACMAN=$(command -v pacman || true)
  export REAL_PACMAN
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/pacman" <<'STUB'
#!/bin/bash
case $1 in
  -T) [[ $2 == NVIDIA-MODULE && -z ${NO_NVIDIA_MODULE:-} ]] && exit 0
    [[ $2 == linux-nova && -z ${NO_LINUX_NOVA:-} ]] && exit 0
    shift; printf '%s\n' "$@"; exit 127 ;;
  -Qqd) [[ $3 == nvidia-utils && -n ${PROVIDER:-} ]] && echo "$PROVIDER" && exit 0
    [[ " ${DEPS:-} " == *" $3 "* ]] && echo "$3" && exit 0; exit 1 ;;
esac
[[ -n $REAL_PACMAN ]] && exec "$REAL_PACMAN" "$@"
exit 127
STUB
  chmod +x "$SCRATCH/bin/pacman"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

pci() { # name class vendor device
  mkdir -p "$NOVA_PCI_DEVICES_PATH/$1"
  echo "$2" >"$NOVA_PCI_DEVICES_PATH/$1/class"
  echo "$3" >"$NOVA_PCI_DEVICES_PATH/$1/vendor"
  echo "$4" >"$NOVA_PCI_DEVICES_PATH/$1/device"
}

cpu() { printf 'vendor_id\t: %s\n' "$1" >"$NOVA_CPUINFO"; }

# This computer as a model one of the test's own profiles fits, with the
# profile's packages list.
model() { # product_version profile [packages]
  echo "$1" >"$NOVA_DMI_PATH/product_version"
  mkdir -p "$NOVA_HARDWARE/profiles/$2"
  printf 'product_version=%s\n' "$1" >"$NOVA_HARDWARE/profiles/$2/match"
  [[ -z ${3:-} ]] || printf '%s' "$3" >"$NOVA_HARDWARE/profiles/$2/packages"
}

lines() { printf '%s\n' "$@"; }

# The machines Nova installs on: an Intel laptop, an AMD desktop, an NVIDIA
# card alone, and the ThinkPad P1 Gen 4i (Tiger Lake's Iris Xe and an RTX
# A2000 beside it).
intel_only() { cpu GenuineIntel; pci 0000:00:02.0 0x030000 0x8086 0x9a49; }
amd_only() { cpu AuthenticAMD; pci 0000:03:00.0 0x030000 0x1002 0x73df; }
nvidia_only() { cpu AuthenticAMD; pci 0000:01:00.0 0x030000 0x10de 0x2786; }
p1() {
  cpu GenuineIntel
  pci 0000:00:02.0 0x030000 0x8086 0x9a60
  pci 0000:00:1f.3 0x040380 0x8086 0xa0c8
  pci 0000:01:00.0 0x030200 0x10de 0x25b8
}

@test "Intel alone: Mesa's drivers, and nothing of NVIDIA's" {
  intel_only
  run "$packages"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines intel-ucode intel-media-driver vulkan-intel)" ]
  run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-intel)" ]
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel)" ]
}

@test "AMD alone: RADV, 64- and 32-bit" {
  amd_only
  run "$packages"
  [ "$output" = "$(lines amd-ucode vulkan-radeon)" ]
  run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-radeon)" ]
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-radeon)" ]
}

@test "an NVIDIA card alone: NVIDIA's driver for OpenGL and Vulkan, no Mesa driver to pick" {
  nvidia_only
  run "$packages" --kernel linux
  [ "$output" = "$(lines amd-ucode nvidia-open nvidia-open-lts nvidia-utils libva-nvidia-driver)" ]
  run "$packages" --graphics
  [ "$output" = nvidia-utils ]
  run "$packages" --lib32
  [ "$output" = lib32-nvidia-utils ]
}

@test "the P1: the Intel GPU's drivers and NVIDIA's, both, 64- and 32-bit" {
  p1
  run "$packages"
  [ "$output" = "$(lines intel-ucode intel-media-driver vulkan-intel nvidia-open-nova nvidia-open-lts nvidia-utils nvidia-prime libva-nvidia-driver)" ]
  run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-intel nvidia-utils)" ]
  # The desktop and the Steam client run on the Intel GPU, a game on the
  # NVIDIA card when plugged in: 32-bit Vulkan on both.
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel lib32-nvidia-utils)" ]
}

@test "an NVIDIA card older than Turing is nouveau's: NVK, never nvidia-utils" {
  cpu AuthenticAMD
  pci 0000:01:00.0 0x030000 0x10de 0x1c03
  run "$packages"
  [ "$output" = "$(lines amd-ucode vulkan-nouveau)" ]
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-nouveau)" ]
}

@test "a virtual machine's display: Mesa's software Vulkan for an app that needs one, nothing for the installer" {
  cpu GenuineIntel
  pci 0000:00:01.0 0x030000 0x1af4 0x1050
  run "$packages"
  [ "$output" = intel-ucode ]
  run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-swrast)" ]
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-swrast)" ]
  # No display controller at all reads the same.
  rm -r "$NOVA_PCI_DEVICES_PATH/0000:00:01.0"
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-swrast)" ]
}

@test "two cards of a kind are one driver" {
  amd_only
  pci 0000:04:00.0 0x038000 0x1002 0x744c
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-radeon)" ]
}

@test "--portable: every Mesa driver, whatever this computer has, and never NVIDIA's" {
  p1
  run "$packages" --portable --kernel linux
  [ "$output" = "$(lines intel-ucode amd-ucode intel-media-driver vulkan-intel vulkan-radeon vulkan-nouveau)" ]
  run "$packages" --portable --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel lib32-vulkan-radeon lib32-vulkan-nouveau)" ]
  [[ $output != *nvidia* ]]
}

@test "--every: what any computer's first mode can print" {
  run "$packages" --every
  [ "$status" -eq 0 ]
  [ -z "$(sort <<<"$output" | uniq -d)" ]
  local every=$output machine
  for machine in intel_only amd_only nvidia_only p1; do
    rm -rf "$NOVA_PCI_DEVICES_PATH"
    mkdir -p "$NOVA_PCI_DEVICES_PATH"
    "$machine"
    for kernel in linux-nova linux; do
      while IFS= read -r p; do
        grep -qx -- "$p" <<<"$every"
      done < <("$packages" --kernel "$kernel")
    done
    while IFS= read -r p; do
      grep -qx -- "$p" <<<"$every"
    done < <("$packages" --portable)
  done
  # A camera's too.
  pci 0000:00:05.0 0x048000 0x8086 0xa75d
  "$packages" | grep -qx pipewire-libcamera
  grep -qx pipewire-libcamera <<<"$every"
  # And every model's profile, on either kernel.
  model "Laptop 1" laptop-one $'nvidia-open-nova\nfprintd # the reader\n'
  model "Laptop 2" laptop-two $'calf\n'
  every=$("$packages" --every)
  for laptop in "Laptop 1" "Laptop 2"; do
    echo "$laptop" >"$NOVA_DMI_PATH/product_version"
    for kernel in linux-nova linux; do
      while IFS= read -r p; do
        grep -qx -- "$p" <<<"$every"
      done < <("$packages" --profile --kernel "$kernel")
    done
  done
  grep -qx fprintd <<<"$every"
  grep -qx calf <<<"$every"
  [ -z "$(sort <<<"$every" | uniq -d)" ]
}

@test "--profile: what the model's profile adds, NVIDIA's modules the kernel's" {
  intel_only
  model "ThinkPad Example" thinkpad-example $'# the profile\nnvidia-open-nova  # the modules\n\nfprintd\nfprintd\ncalf'
  run "$packages" --profile --kernel linux-nova
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines nvidia-open-nova fprintd calf)" ]
  run "$packages" --profile --kernel linux
  [ "$output" = "$(lines nvidia-open fprintd calf)" ]
  # The kernel unnamed is the installed one, as for nova update and nova
  # doctor: linux-nova where it is installed, Arch's linux otherwise.
  run "$packages" --profile
  [ "$output" = "$(lines nvidia-open-nova fprintd calf)" ]
  NO_LINUX_NOVA=1 run "$packages" --profile
  [ "$output" = "$(lines nvidia-open fprintd calf)" ]
  # The first mode, the installer's, has them with the rest.
  run "$packages" --kernel linux
  [ "$output" = "$(lines intel-ucode intel-media-driver vulkan-intel nvidia-open fprintd calf)" ]
}

@test "--profile: none on a model with no profile, nor where the model cannot be read, nor for a portable Nova" {
  intel_only
  model "ThinkPad Example" thinkpad-example $'fprintd\n'
  # A portable Nova starts a different computer each time: what nova update
  # gave it alone, before the installer and nova doctor asked here.
  run "$packages" --profile --portable
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$packages" --portable --kernel linux
  [[ $output != *fprintd* ]]
  echo "Another Laptop" >"$NOVA_DMI_PATH/product_version"
  run "$packages" --profile
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  rm "$NOVA_DMI_PATH/product_version"
  run "$packages" --profile
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # A profile with no packages list (only /etc files) adds none.
  model "Laptop Plain" laptop-plain
  run "$packages" --profile
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--profile: a line that is no package's name is passed over, and said, as the names go to pacman as root" {
  model "ThinkPad Example" thinkpad-example $'fprintd\n--noconfirm\n.hidden\ncalf\n  sof-firmware  # spaces around\nlinux nvidia\n'
  run --separate-stderr "$packages" --profile
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines fprintd calf sof-firmware)" ]
  [[ $stderr == *"ignoring '--noconfirm'"* && $stderr == *"ignoring '.hidden'"* && $stderr == *"ignoring 'linux nvidia'"* ]]
}

# The installer, nova update and nova doctor each read a model's list once,
# and only nova update gave a portable Nova none of it: nova-hw-packages
# reads it for all three now, and nothing else names a profile's list.
@test "a model's packages list is read in nova-hw-packages alone" {
  # A list by a profile's name or folder ($folder/packages), or found in the tree.
  run grep -rlE --exclude-dir=target '/(\$\{?[A-Za-z_]+\}?|\*)/packages\b|\$\{?[a-z_]+\}?/packages\b([^.]|$)|-name packages' \
    "$REPO_ROOT/src" "$REPO_ROOT/data" "$REPO_ROOT/installer"
  [ "$output" = "$REPO_ROOT/data/hardware/bin/nova-hw-packages" ]
}

@test "arguments: one mode, a kernel's name, nothing else" {
  intel_only
  run "$packages" --graphics --lib32
  [ "$status" -eq 2 ]
  run "$packages" --needed-by --every
  [ "$status" -eq 2 ]
  run "$packages" --kernel '--lib32'
  [ "$status" -eq 2 ]
  run "$packages" --kernel '../x'
  [ "$status" -eq 2 ]
  run "$packages" lib32
  [ "$status" -eq 2 ]
  # Its help is read by the nova-cmd-help beside it, installed or on the stick.
  cp "$packages" "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$SCRATCH/"
  run "$SCRATCH/nova-hw-packages" --help
  [ "$status" -eq 0 ]
  [[ $output == *--lib32* ]]
}

# The bug this is for: Steam needs vulkan-driver and lib32-vulkan-driver, and
# pacman, left to pick, takes NVIDIA's on any computer. Given the drivers in
# the same transaction, it takes those. Real pacman, on package lists of the
# test's own.
@test "with the drivers beside it, pacman resolves Steam to them and pulls no NVIDIA package" {
  [[ -n $REAL_PACMAN ]] || skip "no pacman"
  local db=$SCRATCH/db sync=$SCRATCH/sync
  mkdir -p "$db/local" "$db/sync" "$sync"
  fake() { # name provides depends
    mkdir -p "$sync/$1-1-1"
    {
      printf '%%NAME%%\n%s\n\n%%VERSION%%\n1-1\n\n%%ARCH%%\nany\n\n%%FILENAME%%\n%s-1-1-any.pkg.tar\n\n' "$1" "$1"
      [[ -z $2 ]] || printf '%%PROVIDES%%\n%s\n\n' "$2"
      [[ -z $3 ]] || printf '%%DEPENDS%%\n%s\n\n' "$3"
    } >"$sync/$1-1-1/desc"
  }
  # As Arch's repositories list them, the NVIDIA providers first by name.
  fake lib32-nvidia-utils lib32-vulkan-driver nvidia-utils
  fake nvidia-utils vulkan-driver ''
  fake lib32-vulkan-intel lib32-vulkan-driver ''
  fake lib32-vulkan-radeon lib32-vulkan-driver ''
  fake lib32-mesa '' ''
  fake mesa '' ''
  fake vulkan-intel vulkan-driver ''
  fake vulkan-radeon vulkan-driver ''
  fake steam '' "$(printf '%s\n' vulkan-driver lib32-vulkan-driver)"
  (cd "$sync" && bsdtar -czf "$db/sync/test.db" -- *)
  printf '[options]\nArchitecture = auto\nSigLevel = Never\n\n[test]\nServer = file:///nonexistent\n' >"$SCRATCH/pacman.conf"
  resolve() { pacman --config "$SCRATCH/pacman.conf" --dbpath "$db" --logfile /dev/null --noconfirm -Sp --print-format %n "$@"; }

  # Left alone, pacman takes NVIDIA's: the bug.
  run resolve steam
  [ "$status" -eq 0 ]
  [[ $output == *nvidia-utils* ]]

  local machine
  for machine in intel_only amd_only; do
    rm -rf "$NOVA_PCI_DEVICES_PATH"
    mkdir -p "$NOVA_PCI_DEVICES_PATH"
    "$machine"
    mapfile -t drivers < <("$packages" --graphics; "$packages" --lib32)
    run resolve steam "${drivers[@]}"
    [ "$status" -eq 0 ]
    [[ $output != *nvidia* ]]
    grep -qx 'lib32-vulkan-\(intel\|radeon\)' <<<"$output"
  done
}

@test "the P1 on battery: the NVIDIA card nova power took off the bus is still counted" {
  cpu GenuineIntel
  pci 0000:00:02.0 0x030000 0x8086 0x9a60
  printf '0000:01:00.0\n' >"$SCRATCH/nvidia-pci"
  run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel)" ]
  NOVA_POWER_NVIDIA_CACHE=$SCRATCH/nvidia-pci run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel lib32-nvidia-utils)" ]
  # Back on the bus, it is read from there; a line that is no address is no card.
  pci 0000:01:00.0 0x030200 0x10de 0x25b8
  NOVA_POWER_NVIDIA_CACHE=$SCRATCH/nvidia-pci run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-intel nvidia-utils)" ]
  rm -r "$NOVA_PCI_DEVICES_PATH/0000:01:00.0"
  printf '../../etc\n' >"$SCRATCH/nvidia-pci"
  NOVA_POWER_NVIDIA_CACHE=$SCRATCH/nvidia-pci run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-intel)" ]
}

@test "--needed-by: an install's drivers from what it brings, none for an app that needs none" {
  intel_only
  run "$packages" --needed-by <<<"$(lines steam lib32-glibc lib32-nvidia-utils nvidia-utils)"
  [ "$output" = "$(lines mesa vulkan-intel lib32-mesa lib32-vulkan-intel)" ]
  run "$packages" --needed-by <<<"$(lines blender vulkan-icd-loader nvidia-utils)"
  [ "$output" = "$(lines mesa vulkan-intel)" ]
  run "$packages" --needed-by <<<"$(lines gimp babl gegl vulkan-icd-loader)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$packages" --needed-by </dev/null
  [ -z "$output" ]
  p1
  run "$packages" --needed-by <<<"$(lines steam lib32-glibc)"
  [ "$output" = "$(lines mesa vulkan-intel nvidia-utils lib32-mesa lib32-vulkan-intel lib32-nvidia-utils)" ]
}

@test "an NVIDIA card with no NVIDIA kernel module installed is nouveau's: NVK, never nvidia-utils" {
  # Someone who runs nouveau on purpose: the App Center's Steam and nova
  # update must not bring the driver that blacklists it.
  p1
  NO_NVIDIA_MODULE=1 run "$packages" --graphics
  [ "$output" = "$(lines mesa vulkan-intel vulkan-nouveau)" ]
  NO_NVIDIA_MODULE=1 run "$packages" --lib32
  [ "$output" = "$(lines lib32-mesa lib32-vulkan-intel lib32-vulkan-nouveau)" ]
  NO_NVIDIA_MODULE=1 run "$packages" --needed-by <<<"$(lines steam lib32-glibc)"
  [[ $output != *nvidia* ]]
  # The installer's mode installs the modules with the driver.
  NO_NVIDIA_MODULE=1 run "$packages"
  [[ $output == *nvidia-open-nova*nvidia-utils* ]]
}

@test "--stray: NVIDIA's userspace that came as a dependency, only with no NVIDIA kernel module" {
  intel_only
  NO_NVIDIA_MODULE=1 DEPS="nvidia-utils lib32-nvidia-utils" run "$packages" --stray
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines nvidia-utils lib32-nvidia-utils)" ]
  # One asked for by name (not a dependency), or an older driver of NVIDIA's
  # that only provides the name (pacman -Qqd prints its own), stays.
  NO_NVIDIA_MODULE=1 DEPS="lib32-nvidia-utils" run "$packages" --stray
  [ "$output" = lib32-nvidia-utils ]
  NO_NVIDIA_MODULE=1 DEPS="" run "$packages" --stray
  [ -z "$output" ]
  NO_NVIDIA_MODULE=1 PROVIDER=nvidia-470xx-utils run "$packages" --stray
  [ -z "$output" ]
  # With a module installed, the card's or not, nothing is stray.
  DEPS="nvidia-utils lib32-nvidia-utils" run "$packages" --stray
  [ -z "$output" ]
}
