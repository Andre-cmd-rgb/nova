#!/usr/bin/env bats

# nova doctor against a stubbed system: each check's verdict, and that only a
# FAIL fails the run.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" XDG_DATA_HOME="$SCRATCH/data" XDG_STATE_HOME="$SCRATCH/state"
  export NOVA_SYSFS_BTRFS="$SCRATCH/sys" NOVA_PAM_DIR="$SCRATCH/pam.d" NOVA_MODULES_DIR="$SCRATCH/modules"
  export NOVA_SNAPPER_CONFIG="$SCRATCH/snapper/root" NOVA_BOOT_ESP="$SCRATCH/esp"
  export NOVA_PATCH_STATUS="$SCRATCH/patches" NOVA_RAM_TEST="$SCRATCH/ram-test.conf"
  # The memory patch's boot command line file, as applied, and the list's reader.
  export NOVA_RAM_CONF="$SCRATCH/ram.conf" NOVA_PATCH_RAM="$REPO_ROOT/src/patch/bin/nova-patch-ram"
  # This computer's parts: a fake /sys and /proc, empty unless a test fills them.
  export NOVA_SYS="$SCRATCH/sysfs" NOVA_PROC="$SCRATCH/proc" NOVA_PORTABLE_MARKER="$SCRATCH/portable"
  export NOVA_HARDWARE="$SCRATCH/hardware"
  unset WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE
  mkdir -p "$HOME" "$SCRATCH/bin" "$NOVA_MODULES_DIR/6.17.0-arch-nova" "$NOVA_BOOT_ESP" "$NOVA_SYS/bus/pci/devices" "$NOVA_PROC"
  write_file "$NOVA_MODULES_DIR/6.17.0-arch-nova/modules.order" 'kernel/fs/btrfs/btrfs.ko'
  write_file "$NOVA_SYSFS_BTRFS/f00d/devinfo/1/error_stats" $'write_errs 0\nread_errs 0\nflush_errs 0\ncorruption_errs 0\ngeneration_errs 0\n'
  write_file "$NOVA_PAM_DIR/nova-lock-password"
  write_file "$NOVA_SNAPPER_CONFIG"

  export ROOT_OPTIONS=rw,noatime USED=41 MISSING=0 SYSTEM_FAILED='' USER_FAILED=''
  stub findmnt 'echo "btrfs $ROOT_OPTIONS f00d"'
  stub df 'printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/x 100 1 1 %s%% /\n" "$USED"'
  # -T names what of its arguments is in NOT_INSTALLED.
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, $MISSING missing files" ;;
    -T) shift; for p in "$@"; do [[ " ${NOT_INSTALLED:-} " != *" $p "* ]] || echo "$p"; done ;; esac'
  # The running kernel: its release, and with -v the date of its build.
  stub uname 'case ${1:-} in -v) echo "#1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000" ;; *) echo 6.17.0-arch-nova ;; esac'
  stub systemctl 'case " $* " in
    *" is-active "*"ModemManager"*) [[ -z ${MM_STOPPED:-} ]] ;;
    *" --user "*"--failed"*) [[ -z $USER_FAILED ]] || echo "$USER_FAILED loaded failed failed A unit" ;;
    *"--failed"*) [[ -z $SYSTEM_FAILED ]] || echo "$SYSTEM_FAILED loaded failed failed A unit" ;;
  esac'
  stub timedatectl 'echo yes'
  stub nova-hw-detect 'exit 1'
  stub nova-boot-check 'exit 0'
  # No undervolt tool, rather than this computer's own undervolt.
  stub nova-power-undervolt 'exit 1'
  # A desktop that can hibernate, with no kernel log to read.
  stub nova-hw-laptop 'exit 1'
  # As logind answers it: --supported, while this test's agent holds sleep off.
  stub nova-hibernation-available '[[ ${1:-} == --supported ]]'
  # The restart's one answer, nova update's too, with no NVIDIA module loaded
  # unless a test loads one.
  cp "$REPO_ROOT/src/cli/bin/nova-system-restart-needed" "$SCRATCH/bin/"
  # What the system says it is, against the version nova-version reads from
  # the package (pacman's stub, above).
  cp "$REPO_ROOT/src/cli/bin/nova-version" "$SCRATCH/bin/"
  export NOVA_OS_RELEASE="$SCRATCH/os-release"
  printf 'NAME="Nova"\nPRETTY_NAME="Nova 1.0.0-beta.1"\nID=nova\nID_LIKE=arch\nVERSION="1.0.0-beta.1"\nVERSION_ID=1.0.0-beta.1\n' >"$NOVA_OS_RELEASE"
  export NOVA_NVIDIA_VERSION_FILE="$SCRATCH/nvidia-version"
  # As journalctl is: -g finding nothing exits 1, which under pipefail ended
  # the report once.
  stub journalctl 'for a; do [[ $a == -g || $a == --grep* ]] && exit 1; done; exit 0'
  # Games: multilib on, nothing 32-bit, no NVIDIA, ntsync open, controllers' rules.
  stub pacman-conf 'echo core; echo extra; echo multilib'
  # The resolver says what $STRAY says is stray, and logs how it was asked.
  stub nova-hw-packages 'echo "$*" >>"$SCRATCH/hw-asked"; for a; do case $a in --graphics) printf "%s\n" mesa vulkan-intel ;; --lib32) printf "%s\n" lib32-mesa lib32-vulkan-intel ;; --stray) printf "%s\n" ${STRAY:-} ;; esac; done'
  stub nova-flatpak-gl 'exit 0'
  # No modprobe settings, rather than this computer's own.
  stub modprobe 'exit 0'
  # The session's shader folder taken, rather than this computer's own.
  stub nova-session-shader-cache 'exit 0'
  export NOVA_NTSYNC=$SCRATCH/ntsync
  touch "$NOVA_NTSYNC"
  export PATH="$SCRATCH/bin:$PATH"
}

# A PCI device in the fake sysfs.
pci() { # slot class vendor device [driver|-] [boot_vga]
  local dir=$NOVA_SYS/bus/pci/devices/$1
  mkdir -p "$dir"
  echo "$2" >"$dir/class"
  echo "$3" >"$dir/vendor"
  echo "$4" >"$dir/device"
  [[ ${5:--} == - ]] || ln -s "../../../bus/pci/drivers/$5" "$dir/driver"
  [[ -z ${6:-} ]] || echo "$6" >"$dir/boot_vga"
}

# The firmware's SecureBoot variable: four bytes of attributes, then the value.
secure_boot() { # 0|1
  mkdir -p "$NOVA_SYS/firmware/efi/efivars"
  printf '\x06\x00\x00\x00\x0'"$1" >"$NOVA_SYS/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
}

teardown() { teardown_scratch; }

stub() { # name [body]
  printf '#!/bin/bash\n%s\n' "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

doctor() { "$REPO_ROOT/src/cli/bin/nova-doctor" "$@"; }

@test "a healthy system: everything ok, and the run passes" {
  run doctor
  [ "$status" -eq 0 ]
  [[ $output != *warn* && $output != *FAIL* ]]
  [[ $output == *"ok    / is writable btrfs, with no device errors"* ]]
  [[ $output == *"ok    nova 1.0.0beta.1-1, every file in place"* ]]
  [[ $output == *"sudo nova doctor checks it"* ]]
}

@test "a system that says it is Arch, or another Nova than the one installed, warns" {
  run doctor
  [[ $output == *"ok    this system says it is Nova 1.0.0-beta.1"* ]]
  printf 'NAME="Arch Linux"\nPRETTY_NAME="Arch Linux"\nID=arch\n' >"$NOVA_OS_RELEASE"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  this system says it is Arch Linux, not Nova ($NOVA_OS_RELEASE)"* ]]
  [[ $output == *"sudo /usr/lib/nova/bin/nova-os-release writes Nova's."* ]]
  printf 'NAME=Nova\nID=nova\nVERSION=1.0.0-rc.17\n' >"$NOVA_OS_RELEASE"
  run doctor
  [[ $output == *"warn  this system says it is Nova 1.0.0-rc.17, and Nova 1.0.0-beta.1 is installed"* ]]
  rm "$NOVA_OS_RELEASE"
  run doctor
  [[ $output == *"warn  this system says it is another system, not Nova"* ]]
}

@test "a read-only root fails, and says where to look" {
  ROOT_OPTIONS=ro,noatime run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  / is read-only"* ]]
}

@test "btrfs device errors fail, naming each counter" {
  write_file "$NOVA_SYSFS_BTRFS/f00d/devinfo/1/error_stats" $'write_errs 0\nread_errs 3\ncorruption_errs 1\n'
  run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  btrfs on / has recorded errors: read_errs 3, corruption_errs 1"* ]]
}

@test "a nearly full disk warns, a full one fails" {
  USED=91 run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  / is 91% full"* ]]
  USED=96 run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  / is 96% full"* ]]
}

@test "the boot partition: room for an update's images is ok, too little warns, none fails" {
  stub df 'if [[ ${!#} == "$NOVA_BOOT_ESP" ]]; then
      printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/y 100 1 1 %s%% /boot\n" "$ESP_USED"
    else
      printf "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/x 100 1 1 41%% /\n"
    fi'
  ESP_USED=40 run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"ok    the boot partition is 40% full"* ]]
  ESP_USED=85 run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the boot partition is 85% full: an update's boot images may not fit"* ]]
  ESP_USED=92 run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  the boot partition is 92% full, too full for an update's boot images"* ]]
  [[ $output == *"sudo snapper delete <number>"* ]]
}

@test "a boot partition that is / itself is not counted twice" {
  run doctor
  [[ $output != *"boot partition is"* ]]
}

@test "missing package files fail" {
  MISSING=3 run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  3 of nova's files are missing"* ]]
}

@test "a file a user cannot look at is not missing" {
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;;
    -Qk) echo "warning: nova: /etc/sudoers.d/20-nova-pam (Permission denied)" >&2; echo "nova: 1200 total files, 1 missing file" ;; esac'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"ok    nova 1.0.0beta.1-1, every file in place"* ]]
}

@test "a missing file is still counted next to one a user cannot look at" {
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;;
    -Qk) printf "warning: nova: /etc/sudoers.d/20-nova-pam (Permission denied)\nwarning: nova: /usr/bin/nova (No such file or directory)\n" >&2
         echo "nova: 1200 total files, 2 missing files" ;; esac'
  run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  1 of nova's files are missing"* ]]
}

@test "a kernel updated since boot is a warning" {
  run doctor
  [[ $output == *"ok    the running kernel and its drivers are the installed ones (6.17.0-arch-nova)"* ]]
  rm -r "$NOVA_MODULES_DIR/6.17.0-arch-nova"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the kernel was updated since this boot"* ]]
  # Its folder kept by files no package owns: depmod's indexes, left by a
  # transaction stopped before its hooks, or a DKMS module.
  write_file "$NOVA_MODULES_DIR/6.17.0-arch-nova/modules.alias"
  write_file "$NOVA_MODULES_DIR/6.17.0-arch-nova/updates/dkms/v4l2loopback.ko.zst"
  run doctor
  [[ $output == *"warn  the kernel was updated since this boot"* ]]
}

# kernel-modules-hook keeps the replaced kernel's modules until the restart:
# there, and no package's.
@test "a kernel updated since boot is a warning when its modules are kept too" {
  echo linux-nova >"$NOVA_MODULES_DIR/6.17.0-arch-nova/pkgbase"
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, 0 missing files" ;;
    -Qqo) [[ -n ${OWNER:-} ]] && echo "$OWNER" ;; esac'
  OWNER=linux-nova run doctor
  [[ $output == *"ok    the running kernel and its drivers are the installed ones (6.17.0-arch-nova)"* ]]
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the kernel was updated since this boot"*"Restart to use it."* ]]
}

# The same release can hold another build: the same package version put in
# again from another build of it (one made by hand, with pacman -U) replaces
# the files in the running kernel's folder, its package's still. The kernel
# image there says which build it is, and with what date.
@test "another build in the running kernel's folder is a kernel updated since boot" {
  echo linux-nova >"$NOVA_MODULES_DIR/6.17.0-arch-nova/pkgbase"
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, 0 missing files" ;;
    -Qqo) echo linux-nova ;; esac'
  bzimage "$NOVA_MODULES_DIR/6.17.0-arch-nova/vmlinuz" \
    "6.17.0-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Thu, 03 Dec 2026 10:00:00 +0000"
  run doctor
  [[ $output == *"ok    the running kernel and its drivers are the installed ones (6.17.0-arch-nova)"* ]]
  bzimage "$NOVA_MODULES_DIR/6.17.0-arch-nova/vmlinuz" \
    "6.17.0-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Fri, 04 Dec 2026 08:30:00 +0000"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the kernel was updated since this boot"*"Restart to use it."* ]]
  # nova update asks the same helper.
  run "$SCRATCH/bin/nova-system-restart-needed"
  [ "$status" -eq 0 ]
  [ "$output" = "The running kernel was replaced" ]
  # An image that is no bzImage, or a uname that gives no version, tells
  # nothing: no restart is asked for.
  write_file "$NOVA_MODULES_DIR/6.17.0-arch-nova/vmlinuz" 'not a kernel'
  run "$SCRATCH/bin/nova-system-restart-needed"
  [ "$status" -eq 1 ]
  bzimage "$NOVA_MODULES_DIR/6.17.0-arch-nova/vmlinuz" \
    "6.17.0-arch-nova (linux-nova@archlinux) #1 SMP PREEMPT_DYNAMIC Fri, 04 Dec 2026 08:30:00 +0000"
  stub uname 'case ${1:-} in -v) exit 1 ;; *) echo 6.17.0-arch-nova ;; esac'
  run "$SCRATCH/bin/nova-system-restart-needed"
  [ "$status" -eq 1 ]
}

# The question nova update answers after an update, the same way: NVIDIA's
# module and libraries apart is a restart owed too, which nova doctor once
# called the running kernel the installed one.
@test "an NVIDIA driver updated since boot is a warning, as nova update says it" {
  echo 620.73.04 >"$NOVA_NVIDIA_VERSION_FILE"
  stub pacman 'case $* in "-Q nvidia-utils") echo "nvidia-utils 620.82.07-1" ;; -Q) echo "nova 1.0.0beta.1-1" ;;
    -Qk) echo "nova: 1200 total files, 0 missing files" ;; esac'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  NVIDIA's driver was updated since this boot"* ]]
  [[ $output == *"apps on the NVIDIA card may not start"* ]]
  stub pacman 'case $* in "-Q nvidia-utils") echo "nvidia-utils 1:620.73.04-2" ;; -Q) echo "nova 1.0.0beta.1-1" ;;
    -Qk) echo "nova: 1200 total files, 0 missing files" ;; esac'
  run doctor
  [[ $output != *"NVIDIA's driver was updated"* && $output == *"ok    the running kernel and its drivers"* ]]
  # A module file with no version in it (one on its way in or out) says
  # nothing of an update.
  : >"$NOVA_NVIDIA_VERSION_FILE"
  run doctor
  [[ $output != *"NVIDIA's driver was updated"* && $output == *"ok    the running kernel and its drivers"* ]]
  # nova update says it from the same helper.
  grep -qx '  "${0%/\*}/nova-system-restart-needed" 2>/dev/null' "$REPO_ROOT/src/cli/bin/nova-update-apply"
}

@test "a restart helper that fails is said as itself, not as uname" {
  printf '#!/bin/bash\nexit 5\n' >"$SCRATCH/bin/nova-system-restart-needed"
  run doctor
  [[ $output == *"warn  could not tell whether this boot runs what is installed"*"(exit 5)"* ]]
  [[ $output != *"uname -r says why"* ]]
}

@test "a lock without its PAM service fails" {
  rm "$NOVA_PAM_DIR/nova-lock-password"
  run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  the lock screen has no PAM service"* ]]
}

@test "failed services are named, system and user apart" {
  SYSTEM_FAILED=foo.service USER_FAILED=bar.service run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  failed system services: foo.service"* ]]
  [[ $output == *"warn  failed services of yours: bar.service"* ]]
}

@test "an unencrypted keyring warns, unless it is about to be moved" {
  write_file "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" $'[keyring]\ndisplay-name=Default keyring\n'
  write_file "$XDG_DATA_HOME/keyrings/login.keyring" 'GnomeKeyring binary'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  secrets stored unencrypted, in the keyring Default_keyring"* ]]
  [[ $output == *"echo Default_keyring >$XDG_STATE_HOME/nova/keyring-migrate-pending"* ]]
  write_file "$XDG_STATE_HOME/nova/keyring-migrate-pending"
  run doctor
  [[ $output == *"moves into your login keyring at the next unlock"* ]]
  [[ $output != *warn* ]]
}

@test "the boot fallback is checked where the EFI partition is readable" {
  write_file "$NOVA_BOOT_ESP/limine.conf" 'timeout: 1'
  stub nova-boot-check 'printf "nova-boot-check: the Limine fallback is incomplete, missing:\n  - a linux-lts fallback entry in /boot/limine.conf\nRun limine-update to rebuild it.\n" >&2; exit 1'
  run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  the boot menu's fallback is incomplete"* ]]
  [[ $output == *"- a linux-lts fallback entry in /boot/limine.conf"* ]]
}

@test "a boot check that cannot run shows its own error" {
  write_file "$NOVA_BOOT_ESP/limine.conf" 'timeout: 1'
  stub nova-boot-check 'echo "nova-boot-check: /boot/limine.conf: Permission denied" >&2; exit 1'
  run doctor
  [ "$status" -eq 1 ]
  [[ $output == *"FAIL  the boot menu's fallback is incomplete"$'\n'"      nova-boot-check: /boot/limine.conf: Permission denied"* ]]
}

@test "the shell is checked inside a session" {
  stub nova-shell 'exit 1'
  WAYLAND_DISPLAY=wayland-1 run doctor
  [[ $output == *"warn  the shell is not running"* ]]
  stub nova-shell 'echo ok'
  WAYLAND_DISPLAY=wayland-1 run doctor
  [[ $output == *"ok    the shell is running"* ]]
}

@test "a session whose shader folder is refused warns that no program keeps the shaders it compiles, and nothing is made" {
  # The session's helper itself, with the state folder in the home, as the
  # session has it.
  cp "$REPO_ROOT/data/session/bin/nova-session-shader-cache" "$SCRATCH/bin/"
  export XDG_STATE_HOME="$HOME/.local/state"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output != *"shaders"* ]]
  [ ! -e "$XDG_STATE_HOME" ]
  # ~/.local/state/nova a link, which the helper refuses at the next login.
  mkdir -p "$XDG_STATE_HOME" "$SCRATCH/elsewhere"
  ln -s "$SCRATCH/elsewhere" "$XDG_STATE_HOME/nova"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  no program of your session keeps the shaders it compiles, so games and apps compile them again at every start: $XDG_STATE_HOME/nova is a link"$'\n'"      Once that is put right, they are kept from the next login."* ]]
  [ -z "$(ls -A "$SCRATCH/elsewhere")" ]
  run doctor --json
  [ "$(jq -r '.[] | select(.what | startswith("no program of your session")) | .level' <<<"$output")" = warn ]
}

@test "Hyprland's config errors are named inside a session" {
  stub hyprctl 'echo "[\"\"]"'
  HYPRLAND_INSTANCE_SIGNATURE=x run doctor
  [[ $output == *"ok    Hyprland's config has no errors"* ]]
  stub hyprctl 'echo "[\"bindings.lua:4: unknown dispatcher\"]"'
  HYPRLAND_INSTANCE_SIGNATURE=x run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  Hyprland's config has errors"* ]]
  [[ $output == *"bindings.lua:4: unknown dispatcher"* ]]
  run doctor
  [[ $output != *"Hyprland"* ]]
}

@test "runs without HOME, as a service would run it" {
  run env -u HOME -u XDG_DATA_HOME -u XDG_STATE_HOME "$REPO_ROOT/src/cli/bin/nova-doctor"
  [ "$status" -eq 0 ]
  [[ $output != *unbound* ]]
}

@test "hardware: a package the profile adds and nothing has installed is a warning" {
  export NOVA_HARDWARE="$SCRATCH/hardware"
  write_file "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/packages" $'# the profile\nfprintd\ncalf  # the tuning\nlsp-plugins-lv2\n'
  stub nova-hw-detect 'if [[ ${1:-} == --folders ]]; then echo "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-p1-gen4i"; else echo thinkpad-p1-gen4i; fi'
  # The real nova-hw-packages reads the list, as for nova update, beside the
  # stubbed nova-hw-detect.
  cp "$REPO_ROOT/data/hardware/bin/nova-hw-packages" "$SCRATCH/bin/"
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, 0 missing files" ;;
    -T) shift; for p in "$@"; do [[ $p == calf ]] && echo "$p"; done; exit 127 ;; esac'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  packages this computer needs are not installed: calf"* ]]
  [[ $output == *"nova update installs them."* ]]
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, 0 missing files" ;; esac'
  run doctor
  [[ $output == *"ok    this computer's packages are installed"* ]]
  # A portable Nova takes no model's profile, as nova update installs none of
  # it: nothing is missing there.
  touch "$NOVA_PORTABLE_MARKER"
  stub pacman 'case $1 in -Q) echo "nova 1.0.0beta.1-1" ;; -Qk) echo "nova: 1200 total files, 0 missing files" ;;
    -T) shift; printf "%s\n" "$@"; exit 127 ;; esac'
  run doctor
  [[ $output == *"--    a portable Nova: no model's hardware profile"* ]]
  [[ $output != *"packages this computer needs"* && $output != *"hardware profile: thinkpad-p1-gen4i"* ]]
}

@test "an undervolt: on, with the core's and the cache's, or held with why" {
  stub nova-power-undervolt 'echo "{\"core\":-80,\"cache\":-70,\"state\":\"applied\",\"reason\":null,\"intel\":true}"'
  run doctor
  [[ $output == *"ok    the CPU is undervolted by -80 mV on the core and -70 mV on the cache"* ]]
  stub nova-power-undervolt 'echo "{\"core\":-70,\"cache\":-70,\"state\":\"held\",\"reason\":\"a freeze\",\"intel\":true}"'
  run doctor
  [[ $output == *"warn  the CPU's undervolt is held: a freeze"* ]]
  # Held with no offset left set, the reason is still the reason.
  stub nova-power-undervolt 'echo "{\"core\":null,\"cache\":null,\"state\":\"held\",\"reason\":\"a freeze\",\"intel\":true}"'
  run doctor
  [[ $output == *"warn  the CPU's undervolt is held: a freeze"* ]]
}

@test "an undervolt that came with the disk to a processor that takes none is said once, with how to forget it" {
  stub nova-power-undervolt 'echo "{\"core\":-65,\"cache\":-60,\"state\":\"held\",\"reason\":\"this is not an Intel CPU\",\"intel\":false}"'
  run doctor
  [[ $output == *"--    an undervolt of -65 mV on the core and -60 mV on the cache is set, which this processor does not take"$'\n'"      nova power undervolt off forgets it"* ]]
  [[ $output != *"undervolt is held"* ]]
  # With none set, nothing.
  stub nova-power-undervolt 'echo "{\"core\":null,\"cache\":null,\"state\":\"off\",\"reason\":null,\"intel\":false}"'
  run doctor
  [[ $output != *"undervolt"* ]]
}

@test "patches: those on named, one that cannot apply a warning, a memory test due said" {
  printf 'ram\ton\t\nbluetooth\tother\tit was made for another computer\nwake\tbad\t/etc/udev/rules.d/90-nova-patch-wake.rules is there already, and not from a patch\n' >"$NOVA_PATCH_STATUS"
  write_file "$NOVA_RAM_TEST"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    this computer's patches: ram"* ]]
  [[ $output == *"--    patches made for another computer, so off here: bluetooth"* ]]
  [[ $output == *"warn  patch wake is off: /etc/udev/rules.d/90-nova-patch-wake.rules is there already, and not from a patch"* ]]
  [[ $output == *"--    the memory test runs at the next start"* ]]
}

# The memory patch's list, applied (its boot command line file), and the
# firmware's (efivarfs: four bytes of attributes, then the value).
ram_patch() { # line...
  printf 'KERNEL_CMDLINE[default]+=" %s"\n' "$@" >"$NOVA_RAM_CONF"
}
ram_firmware() { # line...
  mkdir -p "$NOVA_SYS/firmware/efi/efivars"
  { printf '\x07\x00\x00\x00'; printf '%s\n' "nova-bad-memory 1" "$@"; } >"$NOVA_SYS/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3"
}

@test "bad memory: kept out of use from the start is ok; set aside later is said; in use warns" {
  ram_patch 'memmap=4K$0x65c5f4000'
  ram_firmware 'memmap=4K$0x65c5f4000'
  echo 'root=PARTUUID=x rw memmap=4K$0x65c5f4000 quiet' >"$NOVA_PROC/cmdline"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"ok    1 bad spot in memory kept out of use from the start (nova patch ram)"* ]]
  [[ $output != *warn* ]]
  # A snapshot's boot entry, from before: nova-patch-ram-offline.service set it aside.
  echo 'root=PARTUUID=x rw quiet' >"$NOVA_PROC/cmdline"
  printf 'MemTotal:       32555792 kB\nHardwareCorrupted:     4 kB\n' >"$NOVA_PROC/meminfo"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    1 bad spot in memory set aside after this start began, not from its beginning: its boot entry does not have it"* ]]
  [[ $output != *warn* ]]
  # Nothing set aside: in use.
  printf 'MemTotal:       32555792 kB\nHardwareCorrupted:     0 kB\n' >"$NOVA_PROC/meminfo"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  1 bad spot in memory in use: this start's boot entry does not keep it out of use, so what lands there is corrupted"$'\n'"      Restart from the boot menu's first entry."* ]]
}

@test "bad memory: the firmware's list and the patch's each have what the other has" {
  echo 'root=PARTUUID=x rw memmap=4K$0x65c5f4000 memmap=4K$0x1d4e1a000' >"$NOVA_PROC/cmdline"
  # A system installed without the list: the firmware has it, no patch does.
  ram_firmware 'memmap=4K$0x65c5f4000'
  run doctor
  [[ $output == *"warn  this computer's firmware lists 1 bad spot in memory that the memory patch does not keep out of use"$'\n'"      nova patch ram 0x65c5f4000-0x65c5f4fff keeps it out of use, now and at every start."* ]]
  # A patch whose spots the firmware lacks: a reinstall would lose them.
  ram_patch 'memmap=4K$0x65c5f4000' 'memmap=4K$0x1d4e1a000'
  ram_firmware 'memmap=4K$0x65c5f4000'
  run doctor
  [[ $output == *"warn  this computer's firmware does not list 1 bad spot in memory that the memory patch keeps out of use, so a reinstall would lose it"$'\n'"      nova patch ram 0x1d4e1a000-0x1d4e1afff saves it there."* ]]
  [[ $output == *"ok    2 bad spots in memory kept out of use from the start"* ]]
  # A list Nova did not write.
  ram_firmware 'memmap=4K$0x65c5f4000' 'quiet'
  run doctor
  [[ $output == *"warn  the list of bad memory in this computer's firmware is damaged, so a reinstall would not keep it"* ]]
  # One in a newer form, a newer Nova's: not read, not called damaged.
  { printf '\x07\x00\x00\x00'; printf '%s\n' 'nova-bad-memory 2' 'bad 0x65c5f4000 4K'; } >"$NOVA_SYS/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3"
  run doctor
  [[ $output == *"warn  this computer's firmware lists bad memory in a newer form than this Nova reads, so whether that memory is out of use is not checked"$'\n'"      nova update brings the Nova that reads it."* ]]
  [[ $output != *damaged* && $output != *"does not list"* ]]
  # One that cannot be read: not called damaged, nor asked for again.
  rm "$NOVA_SYS/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3"
  mkdir "$NOVA_SYS/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3"
  run doctor
  [[ $output == *"warn  the list of bad memory in this computer's firmware could not be read, so whether that memory is out of use is not checked"* ]]
  [[ $output != *damaged* && $output != *"does not list"* ]]
}

@test "bad memory: what the firmware cannot list is said with why, not asked for again" {
  local i
  echo 'root=PARTUUID=x rw memmap=4K$0x65c5f4000 memmap=4K$0x1d4e1a000' >"$NOVA_PROC/cmdline"
  ram_patch 'memmap=4K$0x65c5f4000' 'memmap=4K$0x1d4e1a000'
  ram_firmware 'memmap=4K$0x65c5f4000'
  # The firmware refused it the last time nova patch ram wrote it.
  echo "its store is full" >"$SCRATCH/patch-ram-firmware"
  run doctor
  [[ $output == *"warn  this computer's firmware does not list 1 bad spot in memory that the memory patch keeps out of use, so a reinstall would lose it"$'\n'"      The firmware did not take it the last time (its store is full): nova patch export saves the patch, to add after a reinstall."* ]]
  # Its variables read-only on this system.
  rm "$SCRATCH/patch-ram-firmware"
  echo 'efivarfs /sys/firmware/efi/efivars efivarfs ro,nosuid,nodev,noexec,relatime 0 0' >"$NOVA_PROC/mounts"
  run doctor
  [[ $output == *"      This system has the firmware's variables read-only: nova patch export saves the patch, to add after a reinstall."* ]]
  # More than its list holds.
  rm "$NOVA_PROC/mounts"
  for ((i = 0; i < 17; i++)); do printf 'KERNEL_CMDLINE[default]+=" memmap=4K$0x%x"\n' $((0x200000000 + i * 0x400000)); done >>"$NOVA_RAM_CONF"
  run doctor
  [[ $output == *"      That is more than the firmware's list holds (16 places, 64 MiB in all): nova patch export saves the patch, to add after a reinstall."* ]]
}

@test "bad memory: a spot the firmware's list cannot have is said with why, and never asked for" {
  local n=0 start
  echo 'root=PARTUUID=x rw memmap=4K$0x65c5f4000 memmap=4K$0x1d4e1a000 memmap=4K$0x2345000 memmap=4K$0x900000000' >"$NOVA_PROC/cmdline"
  # As anyone but root reads them: the kernel's map in 0s, the firmware's
  # (/sys/firmware/memmap) as it is.
  printf '%s\n' '00000000-00000000 : System RAM' '00000000-00000000 : System RAM' >"$NOVA_PROC/iomem"
  for start in 0x0:0x9efff 0x100000:0x6fffffff 0x100000000:0x87fffffff; do
    mkdir -p "$NOVA_SYS/firmware/memmap/$n"
    echo "${start%:*}" >"$NOVA_SYS/firmware/memmap/$n/start"
    echo "${start#*:}" >"$NOVA_SYS/firmware/memmap/$n/end"
    echo 'System RAM' >"$NOVA_SYS/firmware/memmap/$n/type"
    n=$((n + 1))
  done
  # Where the kernel unpacks itself (main's memory test kept it), and past
  # the end of the memory: nova patch ram refuses both.
  ram_patch 'memmap=4K$0x65c5f4000' 'memmap=4K$0x1d4e1a000' 'memmap=4K$0x2345000' 'memmap=4K$0x900000000'
  ram_firmware 'memmap=4K$0x65c5f4000'
  run doctor
  [[ $output == *"warn  this computer's firmware does not list 3 bad spots in memory that the memory patch keeps out of use, so a reinstall would lose them"$'\n'"      The firmware's list leaves out 0x2345000-0x2345fff, between 16 and 128 MiB, where the kernel unpacks itself at each start, which memmap= cannot keep it from. nova patch export saves the patch, to add after a reinstall."$'\n'"      The firmware's list leaves out 0x900000000-0x900000fff, past the end of this computer's memory, 0x880000000. nova patch export saves the patch, to add after a reinstall."$'\n'"      nova patch ram 0x1d4e1a000-0x1d4e1afff saves it there."* ]]
  # Those alone: nothing to run.
  ram_firmware 'memmap=4K$0x65c5f4000' 'memmap=4K$0x1d4e1a000'
  run doctor
  [[ $output == *"warn  this computer's firmware does not list 2 bad spots"* ]]
  [[ $output != *"nova patch ram 0x"* ]]
}

@test "bad memory: a portable Nova checks the firmware's list is out of use, and asks for no patch" {
  write_file "$NOVA_PORTABLE_MARKER"
  ram_firmware 'memmap=4K$0x65c5f4000'
  printf 'MemTotal:       32555792 kB\nHardwareCorrupted:     4 kB\n' >"$NOVA_PROC/meminfo"
  run doctor
  [[ $output != *"memory patch"* ]]
  [[ $output == *"--    1 bad spot in memory set aside after this start began"* ]]
}

@test "kernel faults: memory that reports errors, and crashes at different places, point to the memory test" {
  # One corrected error: a sign to watch.
  kernel_says "100 EDAC MC0: 1 CE memory read error on CPU_SrcID#0_MC#0_Chan#1_DIMM#0 (channel:1 slot:0 page:0x65c5f4 offset:0xe18 grain:32)"
  run doctor
  [[ $output == *"warn  the memory corrected an error in what it held this boot: that can mean a module is failing, so watch for more"$'\n'"      nova patch ram test tests the memory at the next start"* ]]
  kernel_says "100 EDAC MC0: 1 CE memory read error on CPU_SrcID#0_MC#0_Chan#1_DIMM#0 (channel:1 slot:0 page:0x65c5f4 offset:0xe18 grain:32)" \
    "200 EDAC MC0: 1 CE memory read error on CPU_SrcID#0_MC#0_Chan#1_DIMM#0 (channel:1 slot:0 page:0x65c5f4 offset:0xe18 grain:32)"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the memory corrected errors in what it held twice this boot: a module that does that is failing"$'\n'"      nova patch ram test tests the memory at the next start"* ]]
  kernel_says "100 Memory failure: 0x65c5f4: recovery action for dirty LRU page: Recovered"
  run doctor
  [[ $output == *"warn  the memory lost what it held once this boot"* ]]

  # One program crashing again and again is its own bug.
  kernel_says "100 cc1plus[4242]: segfault at 0 ip 000055d1c0a0b1c2 sp 00007ffd2a3b4c50 error 4 in cc1plus[55d1c0800000+2000000] likely on CPU 3 (core 3, socket 0)" \
    "110 cc1plus[4243]: segfault at 7f00 ip 000055d1c0a0b1c2 sp 00007ffd2a3b4c50 error 6 in cc1plus[55d1c0800000+2000000]" \
    "120 cc1plus[4244]: segfault at 18 ip 000055d1c0a0b1c2 sp 00007ffd2a3b4c50 error 4 in cc1plus[55d1c0800000+2000000]"
  run doctor
  [[ $output != *"different places"* ]]
  # Different ones, at random places: memory, or a processor run past its limits.
  kernel_says "100 cc1plus[4242]: segfault at 0 ip 000055d1c0a0b1c2 sp 00007ffd2a3b4c50 error 4 in cc1plus[55d1c0800000+2000000]" \
    "130 traps: shellcheck[5151] general protection fault ip:7f3a1b2c3d4e sp:7ffd2a3b4c50 error:0 in libc.so.6[7f3a1b200000+170000]" \
    "140 rustc[6161]: segfault at 7f2b00000010 ip 00007f2b1c2d3e4f sp 00007ffd11223344 error 6 in librustc_driver.so[7f2b1a000000+4000000]" \
    "150 Web Content[7171]: segfault at 8 ip 00007f0011223344 sp 00007ffd55667788 error 4 in libxul.so[7f0010000000+6000000]"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  crashes at 4 different places in the last day (cc1plus once; libc.so.6 once, from shellcheck; librustc_driver.so once, from rustc; libxul.so once, from Web Content): crashes spread over different places can come from bad memory, or a processor run past its limits"$'\n'"      nova patch ram test tests the memory at the next start"* ]]
  # Undervolted: that first.
  stub nova-power-undervolt 'echo "{\"core\":-80,\"cache\":-70,\"state\":\"applied\",\"reason\":null,\"intel\":true}"'
  run doctor
  [[ $output == *"crashes spread over different places can come from bad memory, or a processor run past its limits"$'\n'"      The CPU is undervolted by -80 mV on the core and -70 mV on the cache, which does this too: nova power undervolt off takes it off."$'\n'"      nova patch ram test tests the memory at the next start"* ]]
  rm "$SCRATCH/bin/nova-power-undervolt"
  # Only those of the last day: the kernel's last line from before then.
  echo '[  135.000000] kernel: usb 3-2: new high-speed USB device number 5 using xhci_hcd' >"$SCRATCH/kernel-day"
  run doctor
  [[ $output != *"different places"* ]]
}

# As this P1's boot of 12-03 logged it, under an undervolt and with a bad
# page in use: Hyprland at one place three times (its own bug, once), then
# rustc and its thread opt cgu.0 at three places in libLLVM.
@test "kernel faults: crashes at one place count once; scattered in one library they count each" {
  kernel_says "21178 Hyprland[1807466]: segfault at 2b0 ip 000055a2af3619b0 sp 00007ffe1cf313c8 error 4 in Hyprland[5b79b0,55a2aefb1000+b19000] likely on CPU 8 (core 0, socket 0)" \
    "21178 Code: 89 fb 48 8b 06 ff 90 c0 00 00 00 48 8b 44 24 08 64 48 2b 04 25 28 00 00 00 75 09 48 83 c4 10 48 89 d8 5b c3 e8 01 fd c4 ff 90 <f3> 0f 6f 86 b0 02 00 00 66 48 0f 7e c0 0f 11 07 48 85 c0 74 03 83" \
    "21238 Hyprland[1831211]: segfault at 2b0 ip 00005612289a19b0 sp 00007ffdc5ace518 error 4 in Hyprland[5b79b0,5612285f1000+b19000] likely on CPU 3 (core 3, socket 0)" \
    "21286 Hyprland[1925105]: segfault at 2b0 ip 00005599261ff9b0 sp 00007fffd6b85278 error 4 in Hyprland[5b79b0,559925e4f000+b19000] likely on CPU 15 (core 7, socket 0)" \
    "28278 traps: rustc[2030906] general protection fault ip:7f9dcbdd5c95 sp:7f9dc3feaba0 error:0 in libLLVM.so.23.1[bd5c95,7f9dcb76c000+5bad000]" \
    "28436 opt cgu.0[2473663]: segfault at 30000067d ip 00007facd6a9bcaa sp 00007facc97df850 error 4 in libLLVM.so.23.1[a26caa,7facd65e1000+5bad000] likely on CPU 8 (core 0, socket 0)" \
    "28436 Code: 09 66 2e 0f 1f 84 00 00 00 00 00 0f 1f 44 00 00 f3 0f 1e fa 55 48 89 e5 41 55 49 89 fd 41 54 53 48 83 ec 08 48 8b 07 48 8b 18 <8b> b3 7c 06 00 00 85 f6 0f 84 20 01 00 00 48 b8 b9 e5 e4 1c 6d 47" \
    "29191 rustc[673600]: segfault at 0 ip 00007f97e443555a sp 00007f97e14fa290 error 4 in libLLVM.so.23.1[5c055a,7f97e43e1000+5bad000] likely on CPU 11 (core 3, socket 0)"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  crashes at 4 different places in the last day (libLLVM.so.23.1 3 times, from rustc and opt cgu.0; Hyprland 3 times, at one place): crashes spread over different places can come from bad memory, or a processor run past its limits"* ]]
  # Three places warn; two do not.
  sed -i '/rustc\[673600\]/d' "$SCRATCH/kernel-log"
  run doctor
  [[ $output == *"warn  crashes at 3 different places in the last day (libLLVM.so.23.1 twice, from rustc and opt cgu.0; Hyprland 3 times, at one place)"* ]]
  sed -i '/opt cgu.0/d' "$SCRATCH/kernel-log"
  run doctor
  [[ $output != *"different places"* ]]
  # Hyprland's alone, three times at one place: a bug.
  sed -i '/Hyprland/!d' "$SCRATCH/kernel-log"
  run doctor
  [[ $output != *"different places"* ]]

  # Four programs, each at a place of its own in libc.
  kernel_says "100 bash[1001]: segfault at 7f00 ip 00007f1111000100 sp 00007ffd00000000 error 4 in libc.so.6[9a100,7f1110f66000+175000] likely on CPU 1 (core 1, socket 0)" \
    "200 python3[1002]: segfault at 10 ip 00007f2222000200 sp 00007ffd00000000 error 4 in libc.so.6[a2200,7f2221f5e000+175000] likely on CPU 2 (core 2, socket 0)" \
    "300 make[1003]: segfault at 0 ip 00007f3333000300 sp 00007ffd00000000 error 6 in libc.so.6[b3300,7f3332f4d000+175000] likely on CPU 3 (core 3, socket 0)" \
    "400 traps: git[1004] general protection fault ip:7f4444000400 sp:7ffd00000000 error:0 in libc.so.6[c4400,7f4443f3c000+175000]"
  run doctor
  [[ $output == *"warn  crashes at 4 different places in the last day (libc.so.6 4 times, from bash, python3, make and git)"* ]]
  # More than four named: the rest counted.
  printf '[  500.000000] kernel: %s\n' "cc1plus[1005]: segfault at 0 ip 00007f5555000500 sp 00007ffd00000000 error 4 in libc.so.6[d5500,7f5554f2b000+175000]" >>"$SCRATCH/kernel-log"
  run doctor
  [[ $output == *"warn  crashes at 5 different places in the last day (libc.so.6 5 times, from bash, python3, make, git and 1 more)"* ]]

  # A program that crashed in its own file, as one of its threads did, is
  # named first; one the kernel cut to its first 15 bytes is the program.
  kernel_says "100 Hyprland[1001]: segfault at 2b0 ip 000055a2af3619b0 sp 00007ffe1cf313c8 error 4 in Hyprland[5b79b0,55a2aefb1000+b19000]" \
    "200 aq-render[1002]: segfault at 0 ip 000055a2af3720c0 sp 00007ffe1cf313c8 error 4 in Hyprland[5c10c0,55a2aefb1000+b19000]" \
    "300 xdg-desktop-por[1003]: segfault at 0 ip 0000563a10001234 sp 00007ffe1cf313c8 error 4 in xdg-desktop-portal-hyprland[1234,563a10000000+40000]" \
    "400 xdg-desktop-por[1004]: segfault at 8 ip 0000563a10005678 sp 00007ffe1cf313c8 error 4 in xdg-desktop-portal-hyprland[5678,563a10000000+40000]"
  run doctor
  [[ $output == *"warn  crashes at 4 different places in the last day (Hyprland twice, from Hyprland and aq-render; xdg-desktop-portal-hyprland twice)"* ]]
}

@test "kernel faults: a control character in a crashed program's name, or its file's, is said as ?, in any locale" {
  local locale
  # Names any program can give itself: an ESC, a C1 control in UTF-8 (a CSI
  # to some terminals), a DEL; a tab in the name of a file.
  kernel_says "100 "$'\e'"[2Jwipe[1001]: segfault at 0 ip 00007f1111001100 sp 00007ffd00000000 error 4 in lib"$'\t'"x.so[1100,7f1111000000+40000]" \
    "200 csi"$'\xc2\x9b'"2J[1002]: segfault at 0 ip 00007f1111002200 sp 00007ffd00000000 error 4 in lib"$'\t'"x.so[2200,7f1111000000+40000]" \
    "300 del"$'\x7f'"[1003]: segfault at 0 ip 00007f1111003300 sp 00007ffd00000000 error 4 in lib"$'\t'"x.so[3300,7f1111000000+40000]"
  for locale in C C.UTF-8; do
    LC_ALL=$locale run doctor
    [[ $output == *"warn  crashes at 3 different places in the last day (lib?x.so 3 times, from ?[2Jwipe, csi?2J and del?): crashes spread over"* ]] ||
      { echo "$locale: $output"; false; }
    [[ $output != *[$'\e\x7f']* && $output != *$'\xc2\x9b'* ]]
  done
}

@test "as root, the doctor drops the test seams before it reads one, NOVA_PATCH_RAM (a file it sources) among them" {
  local first
  first=$(grep -nE -m 1 '^[^#]*NOVA_' "$REPO_ROOT/src/cli/bin/nova-doctor")
  [[ $first == *"if ((EUID == 0)); then for seam in \$(compgen -e -X '!NOVA_*'); do unset \"\$seam\"; done; fi" ]]
}

@test "as root, the doctor sources Nova's own nova-patch-ram, not the file NOVA_PATCH_RAM names" {
  unshare -r true 2>/dev/null || skip "no user namespaces here to run it as root"
  # The doctor up to where it names the file, then what it has: run as
  # root, the whole would look the real computer over.
  local top=$SCRATCH/doctor-top
  sed -n '1,/^RAM_LIB=/p' "$REPO_ROOT/src/cli/bin/nova-doctor" >"$top"
  echo 'echo "lib=$RAM_LIB"; compgen -e -X "!NOVA_*" || true' >>"$top"
  run env NOVA_PATCH_RAM="$SCRATCH/lib" unshare -r bash "$top"
  [ "$status" -eq 0 ]
  [ "$output" = "lib=/usr/lib/nova/nova-patch-ram" ]
  run env NOVA_PATCH_RAM="$SCRATCH/lib" bash "$top"
  [[ $output == "lib=$SCRATCH/lib"$'\n'* ]]
}

@test "JSON reports keep levels and repair lines, with the same failure status" {
  ROOT_OPTIONS=ro run doctor --json
  [ "$status" -eq 1 ]
  jq -e 'type == "array" and all(.[]; has("level") and has("what") and (.how | type == "array"))' <<<"$output"
  jq -e '.[0].level == "FAIL" and (.[0].how[0] | contains("journalctl"))' <<<"$output"
  USED=91 run doctor --json
  [ "$status" -eq 0 ]
  jq -e 'any(.[]; .level == "warn")' <<<"$output"
}

@test "JSON with an undervolt on: one array, the undervolt in it" {
  stub nova-power-undervolt 'echo "{\"core\":-86,\"cache\":-65,\"state\":\"applied\",\"reason\":null,\"intel\":true}"'
  doctor --json >"$SCRATCH/out" 2>"$SCRATCH/err" || true
  [ ! -s "$SCRATCH/err" ]
  jq -e 'any(.[]; .level == "ok" and (.what | startswith("the CPU is undervolted by -86 mV")))' "$SCRATCH/out"
}

@test "JSON preserves quotes and option-like repair text as data" {
  write_file "$NOVA_BOOT_ESP/limine.conf"
  stub nova-boot-check 'printf "problem\n--repair \"boot\"\n"; exit 1'
  run doctor --json
  [ "$status" -eq 1 ]
  jq -e 'any(.[]; .how | index("--repair \"boot\""))' <<<"$output"
  run doctor --unknown
  [ "$status" -eq 2 ]
}

# A laptop Nova has no profile for, working: its graphics and how it sleeps,
# and nothing else about its parts.
working_laptop() {
  stub nova-hw-laptop 'exit 0'
  pci 0000:00:02.0 0x030000 0x8086 0xa7a0 i915 1
  pci 0000:00:14.3 0x028000 0x8086 0x51f1 iwlwifi
  pci 0000:00:1f.3 0x040380 0x8086 0x51ca sof-audio-pci-intel-tgl
  mkdir -p "$NOVA_SYS/class/ieee80211/phy0" "$NOVA_SYS/class/sound/card0"
  write_file "$NOVA_SYS/power/mem_sleep" 's2idle [deep]'
}

@test "parts: a working laptop with no profile says what its graphics are and how it sleeps, and no more" {
  working_laptop
  run doctor
  [ "$status" -eq 0 ]
  [[ $output != *warn* ]]
  [[ $output == *"--    no hardware profile for this model: the generic setup"* ]]
  [[ $output == *"--    graphics: Intel (i915)"$'\n'* ]]
  [[ $output == *"--    sleep: deep (of s2idle, deep), and hibernation"* ]]
  run doctor --json
  jq -e 'all(.[]; (.level | type == "string") and (.what | type == "string") and (.how | type == "array"))' <<<"$output"
  jq -e 'any(.[]; .what == "graphics: Intel (i915)")' <<<"$output"
}

@test "parts: Secure Boot on is a warning, off says nothing" {
  secure_boot 1
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  Secure Boot is on, and Nova's boot loader is not signed for it"* ]]
  [[ $output == *"Turn Secure Boot off in the firmware settings"* ]]
  secure_boot 0
  run doctor
  [[ $output != *"Secure Boot"* ]]
}

@test "parts: firmware the kernel did not find is named once each, iwlwifi's tries not at all" {
  stub journalctl 'printf "%s\n" "Linux version 6.17.0-arch-nova" \
    "i915 0000:00:02.0: Direct firmware load for i915/adlp_dmc.bin failed with error -2" \
    "iwlwifi 0000:00:14.3: Direct firmware load for iwlwifi-so-a0-gf-a0-89.ucode failed with error -2" \
    "i915 0000:00:02.0: Direct firmware load for i915/adlp_dmc.bin failed with error -2" \
    "Bluetooth: hci0: firmware: failed to load intel/ibt-0040-0041.sfi (-2)"'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the kernel asked for firmware that is not here: i915/adlp_dmc.bin, intel/ibt-0040-0041.sfi"$'\n'* ]]
  [[ $output == *"A device may not work fully without it."* ]]
  stub journalctl 'printf "%s\n" "Linux version 6.17.0-arch-nova" "iwlwifi: Direct firmware load for iwlwifi-so-a0-gf-a0-89.ucode failed with error -2"'
  run doctor
  [[ $output != *firmware* ]]
}

# This boot's kernel messages, as journalctl -k -o short-monotonic prints
# them: each line given is "<second> <message>".
kernel_says() { # "second message"...
  local line
  : >"$SCRATCH/kernel-log"
  for line; do printf '[%5d.000000] kernel: %s\n' "${line%% *}" "${line#* }" >>"$SCRATCH/kernel-log"; done
  # --until -24h: the kernel's last line from a day ago, kernel-day if a test
  # wrote one (none: the boot is younger than a day).
  stub journalctl 'for a; do [[ $a == -g ]] && exit 1; done; case " $* " in *" --until=-24h "*) cat "$SCRATCH/kernel-day" 2>/dev/null || true ;; *" -k "*) cat "$SCRATCH/kernel-log" ;; esac'
}

@test "kernel faults: a clean boot, a sleep and what drivers say as they start say nothing" {
  kernel_says "0 Linux version 7.2.11-arch-nova (linux-nova@archlinux)" \
    "0 mce: CPU0: Thermal monitoring enabled (TM1)" \
    "1 mce: [Hardware Error]: CPU 0: Machine Check: 0 Bank 5: bea0000000000108" \
    "1 mce: [Hardware Error]: TSC 0 ADDR 1ffffa0da4a49 MISC d012000101000000" \
    "1 usb 3-9: device descriptor read/64, error -71" \
    "2 usb 3-9: New USB device found, idVendor=8087, idProduct=0033, bcdDevice= 0.00" \
    "2 iwlwifi 0000:00:14.3: loaded firmware version 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode op_mode iwlmld" \
    "2 i915 0000:00:02.0: [drm] GuC firmware i915/tgl_guc_70.bin version 70.36.0" \
    "2 amdgpu 0000:c4:00.0: amdgpu: ring gfx_0.0.0 uses VM inv eng 0 on hub 0" \
    "2 NVRM: loading NVIDIA UNIX Open Kernel Module for x86_64  580.95.05" \
    "3 nvme nvme0: 16/0/0 default/read/poll queues" \
    "3 Bluetooth: hci0: Firmware loaded in 1313336 usecs" \
    "900 PM: suspend entry (s2idle)" \
    "901 iwlwifi 0000:00:14.3: FW Error occurred during suspend. Restarting." \
    "901 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "901 Bluetooth: hci0: command 0x0c03 tx timeout" \
    "902 usb usb3-port9: unable to enumerate USB device" \
    "903 PM: suspend exit" \
    "905 Bluetooth: hci0: command 0xfc05 tx timeout" \
    "906 usb usb3-port9: unable to enumerate USB device" \
    "1500 CPU3: Package temperature/speed normal (total events = 5)"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output != *warn* ]]
}

@test "kernel faults: one USB device that does not start says nothing; two failures on a port warn, with whether it started at last" {
  kernel_says "10 usb 3-2: device descriptor read/64, error -71" \
    "11 usb 3-2: device descriptor read/64, error -71" \
    "12 usb usb3-port2: unable to enumerate USB device"
  run doctor
  [[ $output != *warn* ]]
  kernel_says "10 usb usb3-port2: unable to enumerate USB device" \
    "40 usb usb3-port2: unable to enumerate USB device" \
    "50 usb 3-2-port1: unable to enumerate USB device"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  a USB device on port 3-2 failed to start twice this boot, and has not started since"$'\n'"      Another cable or port tells which is at fault"* ]]
  [[ $output != *"port 3-2.1"* ]]
  kernel_says "10 usb 3-2-port1: unable to enumerate USB device" \
    "40 usb 3-2-port1: unable to enumerate USB device" \
    "41 usb 3-2-port1: unable to enumerate USB device" \
    "60 usb 3-2.1: New USB device found: idVendor=046d, idProduct=c548, bcdDevice= 5.03"
  run doctor
  [[ $output == *"warn  a USB device on port 3-2.1 failed to start 3 times this boot, then started"* ]]
}

@test "kernel faults: an AMD, Intel (i915 and xe) graphics card that hung, each hang once, and one that could not be reset" {
  kernel_says "100 amdgpu 0000:c4:00.0: ring gfx_0.0.0 timeout, signaled seq=1421, emitted seq=1423" \
    "100 amdgpu 0000:c4:00.0: ring sdma0 timeout, signaled seq=88, emitted seq=90" \
    "102 amdgpu 0000:c4:00.0: GPU reset(1) succeeded!" \
    "500 amdgpu 0000:c4:00.0: ring gfx_0.0.0 timeout, but soft recovered" \
    "600 i915 0000:00:02.0: [drm] GPU HANG: ecode 12:1:85dffffb, in chrome [2011]" \
    "601 i915 0000:00:02.0: [drm] Resetting rcs0 for stopped heartbeat on rcs0" \
    "700 xe 0000:00:02.0: [drm] Tile0: GT0: Timedout job: seqno=4294967169, lrc_seqno=4294967169, guc_id=2, flags=0x0 in glxgears [3012]"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the AMD graphics card (amdgpu, 0000:c4:00.0) hung twice this boot and was reset, so the screen or an app froze for a moment each time"$'\n'"      If one game or app does it each time"*$'\n'"      nova doctor --bundle writes these lines of the kernel's into a file for a bug report."* ]]
  [[ $output == *"warn  the Intel graphics card (i915, 0000:00:02.0) hung once this boot and was reset, so the screen or an app froze for a moment"$'\n'* ]]
  [[ $output == *"warn  the Intel graphics card (xe, 0000:00:02.0) hung once this boot and was reset"* ]]
  kernel_says "100 amdgpu 0000:03:00.0: ring gfx_0.0.0 timeout, signaled seq=1421, emitted seq=1423" \
    "104 amdgpu 0000:03:00.0: GPU reset(2) failed with error -110"
  run doctor
  [[ $output == *"warn  the AMD graphics card (amdgpu, 0000:03:00.0) hung this boot and could not be reset: what it shows stays frozen until a restart"* ]]
}

@test "kernel faults: an NVIDIA card's own Xids warn, with their numbers; those of a program's work say nothing" {
  kernel_says "300 NVRM: Xid (PCI:0000:01:00): 79, pid=1520, name=Hyprland, GPU has fallen off the bus." \
    "300 NVRM: Xid (PCI:0000:01:00): 154, GPU recovery action changed from 0x0 (None) to 0x2 (Node Reboot Required)" \
    "301 NVRM: GPU 0000:01:00.0: GPU has fallen off the bus."
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the NVIDIA graphics card (nvidia, 0000:01:00.0) failed once this boot (Xid 79, 154), so the screen or a game froze or quit"$'\n'"      NVIDIA's list says what each Xid means: https://docs.nvidia.com/deploy/xid-errors/"* ]]
  kernel_says "300 NVRM: Xid (PCI:0000:01:00): 13, pid=4242, name=game.exe, Graphics Exception: ESR 0x404600=0x80000002" \
    "400 NVRM: Xid (PCI:0000:01:00): 31, pid=4242, name=game.exe, Ch 00000018, intr 00000000. MMU Fault" \
    "500 NVRM: Xid (PCI:0000:01:00): 43, pid=4242, name=game.exe, Ch 00000018" \
    "600 NVRM: Xid (PCI:0000:01:00 GPU-I:00): 45, pid=4242, name=game.exe, Ch 00000018"
  run doctor
  [[ $output != *warn* ]]
}

@test "kernel faults: Wi-Fi firmware that crashed twice or more warns, once says nothing, a stopped card's dump is no crash" {
  # One crash: two dumps of it (its two processors), counted once.
  kernel_says "100 iwlwifi 0000:00:14.3: Microcode SW error detected. Restarting 0x0." \
    "100 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "100 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "800 iwlwifi 0000:00:14.3: Microcode SW error detected. Restarting 0x0." \
    "800 iwlwifi 0000:00:14.3: timeout waiting for FW reset ACK (inta_hw=0x0, reset_done 0)" \
    "800 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode"
  run doctor
  [[ $output != *warn* ]]
  kernel_says "7765 iwlwifi 0000:09:00.0: Microcode SW error detected. Restarting 0x0." \
    "7765 iwlwifi 0000:09:00.0: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "7804 iwlwifi 0000:09:00.0: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "7816 iwlwifi 0000:09:00.0: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the Wi-Fi card's firmware (iwlwifi, 0000:09:00.0) crashed 3 times this boot, so Wi-Fi dropped each time"$'\n'"      nova update brings newer firmware and drivers for it."$'\n'"      nova doctor --bundle"* ]]
}

@test "kernel faults: Qualcomm's and MediaTek's Wi-Fi firmware, crashes counted once each, one that could not start again" {
  kernel_says "100 ath11k_pci 0000:01:00.0: firmware crashed: MHI_CB_SYS_ERROR" \
    "100 ath11k_pci 0000:01:00.0: firmware crashed: MHI_CB_EE_RDDM" \
    "300 ath11k_pci 0000:01:00.0: firmware crashed: MHI_CB_EE_RDDM" \
    "200 ath10k_pci 0000:3a:00.0: firmware crashed! (guid 1c2b3d4e-5f60-4a71-8b92-a3b4c5d6e7f8)" \
    "250 ath10k_pci 0000:3a:00.0: firmware crashed! (guid 2c2b3d4e-5f60-4a71-8b92-a3b4c5d6e7f8)" \
    "400 mt7921e 0000:02:00.0: Message 00020007 (seq 3) timeout" \
    "401 mt7921e 0000:02:00.0: Message 00020007 (seq 4) timeout" \
    "900 mt7921e 0000:02:00.0: Message 000000a5 (seq 9) timeout" \
    "500 ath12k_pci 0000:05:00.0: firmware crashed: MHI_CB_SYS_ERROR" \
    "505 ath12k_pci 0000:05:00.0: failed to reconfigure driver on crash recovery"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the Wi-Fi card's firmware (ath11k_pci, 0000:01:00.0) crashed twice this boot, so Wi-Fi dropped each time"* ]]
  [[ $output == *"warn  the Wi-Fi card's firmware (ath10k_pci, 0000:3a:00.0) crashed twice this boot"* ]]
  [[ $output == *"warn  the Wi-Fi card's firmware (mt7921e, 0000:02:00.0) stopped answering twice this boot, so Wi-Fi dropped each time"* ]]
  [[ $output == *"warn  the Wi-Fi card's firmware (ath12k_pci, 0000:05:00.0) crashed this boot and could not be started again, so there is no Wi-Fi until a restart"* ]]
}

@test "kernel faults: a Bluetooth controller that crashed again and again warns, named by its last hciN, its driver and USB port; once says nothing" {
  kernel_says "7976 Bluetooth: hci0: Hardware error 0x0c"
  run doctor
  [[ $output != *warn* ]]
  # A timeout and the reset it brings are one; a reset off the USB brings the controller back as hci1.
  kernel_says "7976 Bluetooth: hci0: Hardware error 0x0c" \
    "8171 Bluetooth: hci0: command 0x2005 tx timeout" \
    "8171 Bluetooth: hci0: Initiating HW reset via gpio" \
    "8174 Bluetooth: hci1: Firmware loaded in 1547016 usecs" \
    "9929 Bluetooth: hci1: Hardware error 0x0c"
  mkdir -p "$NOVA_SYS/class/bluetooth/hci1" "$NOVA_SYS/bus/usb/devices/3-14:1.0"
  ln -s ../../../bus/usb/devices/3-14:1.0 "$NOVA_SYS/class/bluetooth/hci1/device"
  ln -s ../../../../bus/usb/drivers/btusb "$NOVA_SYS/bus/usb/devices/3-14:1.0/driver"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the Bluetooth controller (hci1, btusb on USB 3-14) crashed or stopped answering 3 times this boot, so Bluetooth devices disconnected each time"$'\n'"      nova update brings newer firmware and drivers for it."* ]]
  # Realtek's, and a controller sysfs cannot name.
  rm -r "$NOVA_SYS/class/bluetooth"
  kernel_says "100 Bluetooth: hci0: RTL: hw err, trigger devcoredump (2)" "200 Bluetooth: hci0: hardware error 0x00"
  run doctor
  [[ $output == *"warn  the Bluetooth controller (hci0) crashed or stopped answering twice this boot"* ]]
}

@test "kernel faults: an SSD that stopped answering warns once a stall, by its model and address; one that could not be reset is gone" {
  mkdir -p "$NOVA_SYS/class/nvme/nvme0"
  printf 'WD PC SN810 SDCQNRY-1T00-1001          \n' >"$NOVA_SYS/class/nvme/nvme0/model"
  ln -s ../../../bus/pci/devices/0000:04:00.0 "$NOVA_SYS/class/nvme/nvme0/device"
  kernel_says "4000 nvme nvme0: I/O tag 12 (100c) opcode 0x2 (Read) QID 4 timeout, aborting req_op:READ(0) size:4096" \
    "4000 nvme nvme0: I/O tag 13 (100d) opcode 0x1 (Write) QID 4 timeout, aborting req_op:WRITE(1) size:8192" \
    "4030 nvme nvme0: I/O tag 12 (100c) opcode 0x2 (Read) QID 4 timeout, reset controller"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the SSD (nvme0, WD PC SN810 SDCQNRY-1T00-1001, 0000:04:00.0) stopped answering once this boot and was reset, so the computer stalled"$'\n'"      Back up what is on it. nova update firmware installs its maker's newer firmware, where there is one."* ]]
  kernel_says "900 nvme nvme0: controller is down; will reset: CSTS=0xffffffff, PCI_STATUS=0xffff" \
    "901 nvme nvme0: Disabling device after reset failure: -19"
  run doctor
  [[ $output == *"warn  the SSD (nvme0, WD PC SN810 SDCQNRY-1T00-1001, 0000:04:00.0) stopped answering this boot and could not be reset: it is gone until a restart"* ]]
  # A model with a terminal escape in it (OSC 52, which writes the
  # clipboard) reaches the terminal without its control characters.
  printf 'Evil\e]52;c;cm0gLXJmIH4=\aSSD\n' >"$NOVA_SYS/class/nvme/nvme0/model"
  run doctor
  [[ $output == *"the SSD (nvme0, Evil]52;c;cm0gLXJmIH4=SSD, 0000:04:00.0)"* ]]
  [[ $output != *$'\e'* && $output != *$'\a'* ]]
}

@test "kernel faults: an Intel processor slowed for heat three times warns, every CPU at once counting once; twice says nothing" {
  # Not "lines", which run sets.
  local spell said=()
  for spell in 1000 2000; do
    said+=("$spell CPU0: Package temperature is above threshold, cpu clock is throttled (total events = 41)"
      "$((spell + 1)) CPU4: Core temperature is above threshold, cpu clock is throttled (total events = 12)")
  done
  kernel_says "${said[@]}"
  run doctor
  [[ $output != *warn* ]]
  kernel_says "${said[@]}" "3000 CPU2: Package temperature is above threshold, cpu clock is throttled (total events = 77)"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the processor slowed itself down for heat 3 times this boot, at its temperature limit"$'\n'"      Its vents want to be clear"* ]]
}

@test "kernel faults: machine checks warn, said with the undervolt when there is one, and not twice when the undervolt is held for one" {
  kernel_says "2000 mce: [Hardware Error]: Machine check events logged" \
    "2000 mce: [Hardware Error]: Machine check events logged" \
    "2000 mce: [Hardware Error]: CPU 3: Machine Check: 0 Bank 1: 9000004000010005"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the processor reported machine checks once this boot: errors it caught in its own work, which can crash a program or the computer"$'\n'"      An undervolt or overclock"* ]]
  stub nova-power-undervolt 'echo "{\"core\":-80,\"cache\":-70,\"state\":\"applied\",\"reason\":null,\"intel\":true}"'
  run doctor
  [[ $output == *"warn  the processor reported machine checks once this boot, while undervolted by -80 mV on the core and -70 mV on the cache"*$'\n'"      The undervolt is the likely cause: nova power undervolt set <mV> sets a smaller one, nova power undervolt off takes it off."* ]]
  stub nova-power-undervolt 'echo "{\"core\":-80,\"cache\":-80,\"state\":\"held\",\"reason\":\"the kernel logged a machine check while undervolted by -80 mV: mce: [Hardware Error]: Machine check events logged\",\"intel\":true}"'
  run doctor
  [[ $output == *"warn  the CPU's undervolt is held: the kernel logged a machine check while undervolted by -80 mV"*$'\n'"      nova power undervolt on applies it again; nova power undervolt set <mV> sets a smaller one"$'\n'"      The kernel logged machine checks once in this start."* ]]
  [[ $output != *"processor reported machine checks"* ]]
  # Held for something else, the machine checks are their own.
  stub nova-power-undervolt 'echo "{\"core\":-80,\"cache\":-80,\"state\":\"held\",\"reason\":\"the firmware'\''s Overclocking Lock is on\",\"intel\":true}"'
  run doctor
  [[ $output == *"warn  the processor reported machine checks once this boot: errors it caught"* ]]
  [[ $output != *"The kernel logged machine checks"* ]]
}

@test "kernel faults: JSON has each as a warning with its two repair lines, and the bug report has it" {
  kernel_says "100 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode" \
    "200 iwlwifi 0000:00:14.3: Loaded firmware version: 89.b20dcd1f.0 ty-a0-gf-a0-89.ucode"
  run doctor --json
  [ "$status" -eq 0 ]
  jq -e 'type == "array" and all(.[]; has("level") and has("what") and (.how | type == "array"))' <<<"$output"
  jq -e 'map(select(.what | startswith("the Wi-Fi card'"'"'s firmware (iwlwifi, 0000:00:14.3) crashed twice")))
    | length == 1 and .[0].level == "warn" and (.[0].how | length == 2) and (.[0].how[1] | startswith("nova doctor --bundle"))' <<<"$output"
  bundle_world
  stub journalctl 'case " $* " in *" -k "*) cat "$SCRATCH/kernel-log" ;; esac'
  run doctor --bundle
  [ "$status" -eq 0 ]
  grep -F "warn  the Wi-Fi card's firmware (iwlwifi, 0000:00:14.3) crashed twice this boot" "$(unpacked "${lines[0]}")/doctor.txt"
}

@test "parts: a graphics card with no driver warns, and NVIDIA's says what to install" {
  pci 0000:01:00.0 0x030000 0x10de 0x2684 - 1
  pci 0000:03:00.0 0x030000 0x1002 0x744c
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    graphics: NVIDIA (no driver), AMD (no driver)"* ]]
  [[ $output == *"warn  the NVIDIA graphics card has no driver"$'\n'"      NVIDIA's driver for it: sudo pacman -S --needed nvidia-open-nova nvidia-utils, then restart"* ]]
  [[ $output == *"warn  the AMD graphics card has no driver"$'\n'"      journalctl -k -b says why"* ]]
}

@test "parts: an NVIDIA card older than NVIDIA's own driver, on nouveau, is told as it is" {
  pci 0000:01:00.0 0x030000 0x10de 0x1c03 nouveau 1
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    the NVIDIA card predates NVIDIA's own driver (GTX 16 and RTX 20 on), so it runs on nouveau"* ]]
  [[ $output != *warn* ]]
}

@test "parts: NVIDIA driving the display without its VA-API driver decodes video on the CPU" {
  pci 0000:00:02.0 0x030000 0x8086 0x4680 i915 0
  pci 0000:01:00.0 0x030000 0x10de 0x2684 nvidia 1
  NOT_INSTALLED=libva-nvidia-driver run doctor
  [[ $output == *"warn  video is decoded by the CPU: NVIDIA drives the display"*"sudo pacman -S libva-nvidia-driver"* ]]
  run doctor
  [[ $output != *"VA-API"* ]]
  # A hybrid laptop decodes on its iGPU.
  echo 1 >"$NOVA_SYS/bus/pci/devices/0000:00:02.0/boot_vga"
  echo 0 >"$NOVA_SYS/bus/pci/devices/0000:01:00.0/boot_vga"
  NOT_INSTALLED=libva-nvidia-driver run doctor
  [[ $output != *"VA-API"* ]]
}

# The driver's own word on whether the card may sleep, as
# /proc/driver/nvidia/gpus/<slot>/power has it (driver 620).
runtime_d3() { # slot status
  write_file "$NOVA_PROC/driver/nvidia/gpus/$1/power" "Runtime D3 status:          $2
Tegra iGPU Rail-Gating:     Disabled
Video Memory:               Active

GPU Hardware Support:
 Video Memory Self Refresh: Supported
 Video Memory Off:          Supported
"
}

@test "parts: a hybrid laptop's NVIDIA card asleep is ok, awake with no display costs battery; desktops are left out" {
  stub nova-hw-laptop 'exit 0'
  pci 0000:00:02.0 0x030000 0x8086 0x9a60 i915 1
  pci 0000:01:00.0 0x030000 0x10de 0x25b8 nvidia 0
  local card=$NOVA_SYS/bus/pci/devices/0000:01:00.0
  write_file "$card/power/runtime_status" suspended
  write_file "$card/drm/card0/card0-HDMI-A-1/status" disconnected
  runtime_d3 0000:01:00.0 'Enabled (fine-grained)'
  run doctor
  [[ $output == *"ok    the NVIDIA card sleeps while nothing uses it"* ]]
  echo active >"$card/power/runtime_status"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    the NVIDIA card is awake with no display on it, which costs battery unplugged: a program is using it"*"sudo fuser -v /dev/nvidia* names the programs"* ]]
  # A display on it is what keeps it awake.
  echo connected >"$card/drm/card0/card0-HDMI-A-1/status"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  echo disconnected >"$card/drm/card0/card0-HDMI-A-1/status"
  # On the P1 Gen 4i too, plugged in, where its card is on the bus.
  stub nova-hw-detect 'echo thinkpad-p1-gen4i'
  run doctor
  [[ $output == *"NVIDIA card is awake with no display on it"* ]]
  stub nova-hw-detect 'exit 1'
  stub nova-hw-laptop 'exit 1'
  run doctor
  [[ $output != *"NVIDIA card"* ]]
}

@test "parts: an NVIDIA card its driver does not let sleep warns, whatever its model, and says how to let it" {
  stub nova-hw-laptop 'exit 0'
  stub nova-hw-detect 'echo thinkpad-p1-gen4i'
  pci 0000:00:02.0 0x030000 0x8086 0x9a60 i915 1
  pci 0000:01:00.0 0x030000 0x10de 0x25b8 nvidia 0
  local card=$NOVA_SYS/bus/pci/devices/0000:01:00.0
  write_file "$card/power/runtime_status" active
  # The P1 Gen 4i's RTX A2000, an Ampere card, with driver 620's default.
  runtime_d3 0000:01:00.0 'Disabled by default'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the NVIDIA card never sleeps, which costs battery and, plugged in, heat and fan noise: its driver leaves that off for it"$'\n'"      To let it: echo 'options nvidia NVreg_DynamicPowerManagement=0x02' | sudo tee /etc/modprobe.d/zz-nova-nvidia-sleep.conf, then restart."$'\n'"      If the card then misbehaves, delete that file and restart."* ]]
  [[ $output != *"a program is using it"* ]]
  # A GTX 16 or RTX 20 the same, from what the driver says, not its model.
  echo 0x1f91 >"$card/device"
  run doctor
  [[ $output == *"warn  the NVIDIA card never sleeps"* ]]
  # Asked to (the P1's profile does), by a module loaded before it was.
  stub modprobe '[[ $1 == -c ]] && printf "%s\n" "options nvidia NVreg_PreserveVideoMemoryAllocations=1" "options nvidia NVreg_DynamicPowerManagement=0x02"'
  run doctor
  [[ $output == *"warn  the NVIDIA card never sleeps until the next restart"*"Its driver is set to let it sleep from its next start: restart."* ]]
  [[ $output != *"To let it"* ]]
  # Written any way the kernel reads a 1 or a 2; 0x12 is 18, 012 is 10, and
  # 3 is the driver's own default.
  local value
  for value in 2 02 0x2 0X02 0x0002 1 0x01; do
    stub modprobe "[[ \$1 == -c ]] && echo 'options nvidia NVreg_DynamicPowerManagement=$value'"
    run doctor
    [[ $output == *"warn  the NVIDIA card never sleeps until the next restart"* ]]
  done
  for value in 0 0x0 0x12 012 3; do
    stub modprobe "[[ \$1 == -c ]] && echo 'options nvidia NVreg_DynamicPowerManagement=$value'"
    run doctor
    [[ $output == *"To let it"* ]]
  done
  # A later line that sets it back to 0 is the one the driver takes.
  stub modprobe '[[ $1 == -c ]] && printf "%s\n" "options nvidia NVreg_DynamicPowerManagement=0x02" "options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_DynamicPowerManagement=0"'
  run doctor
  [[ $output == *"warn  the NVIDIA card never sleeps, which costs battery"*"To let it"* ]]
  # Told not to, by hand: said, not warned of.
  runtime_d3 0000:01:00.0 Disabled
  run doctor
  [[ $output == *"--    the NVIDIA card never sleeps: its driver is set not to (NVreg_DynamicPowerManagement=0)"* ]]
  [[ $output != *"warn  the NVIDIA"* ]]
  # Driver 620 writes this both ways.
  local said
  for said in 'Not supported' 'Not Supported'; do
    runtime_d3 0000:01:00.0 "$said"
    run doctor
    [[ $output == *"--    the NVIDIA card cannot sleep on this computer"* ]]
    fails grep -q 'warn  the NVIDIA' <<<"$output"
  done
  # Asleep is asleep, whatever the file says.
  echo suspended >"$card/power/runtime_status"
  run doctor
  [[ $output == *"ok    the NVIDIA card sleeps while nothing uses it"* ]]
}

@test "parts: Wi-Fi or sound hardware with no device for it warns" {
  pci 0000:00:14.3 0x028000 0x8086 0x2725 -
  pci 0000:00:1f.3 0x040300 0x8086 0xa0c8 -
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  no Wi-Fi: the Wi-Fi card (Intel 0x2725) has no driver, or no firmware for it"* ]]
  [[ $output == *"warn  no sound card: the sound hardware has no driver, or no firmware for it"* ]]
  mkdir -p "$NOVA_SYS/class/ieee80211/phy0" "$NOVA_SYS/class/sound/card0"
  run doctor
  [[ $output != *"no Wi-Fi"* && $output != *"no sound card"* ]]
}

@test "parts: a cellular modem with nothing in ModemManager's journal still gets the whole report, as JSON" {
  pci 0000:08:00.0 0x0d4000 0x105b 0xe0ab mhi-pci-generic
  run doctor --json
  [ "$status" -eq 0 ]
  # Every check after the modem's ran too: the patches' is the last.
  jq -e 'type == "array" and length > 5' <<<"$output"
}

@test "a check whose command fails on its own does not cost the report the others" {
  # The undervolt's status, not JSON: jq fails, and read finds nothing.
  stub nova-power-undervolt 'echo not-json'
  run doctor --json
  [ "$status" -eq 0 ]
  jq -e 'type == "array" and length > 5' <<<"$output"
}

@test "a read that fails is said, never judged as an empty value" {
  stub findmnt 'exit 1'
  stub df 'exit 1'
  stub uname 'exit 1'
  run doctor --json
  [ "$status" -eq 0 ]
  jq -e 'length > 5' <<<"$output"
  jq -e 'map(select(.level == "warn") | .what) | index("could not read how / is mounted") and
    index("could not read how full / is") and index("could not read which kernel is running")' <<<"$output"
  [[ $output != *"is writable"* && $output != *"% full"* && $output != *"running kernel and"* ]]
}

@test "parts: a cellular modem with ModemManager not running warns" {
  pci 0000:08:00.0 0x0d4000 0x105b 0xe0ab mhi-pci-generic
  run doctor
  [[ $output != *"ModemManager"* ]]
  MM_STOPPED=1 run doctor
  [[ $output == *"warn  ModemManager is not running, so mobile data cannot work"* ]]
  [[ $output == *"sudo systemctl enable --now ModemManager.service"* ]]
}

# ModemManager's journal this boot, as $SCRATCH/mm-journal holds it; the
# stub greps it the way journalctl -g would.
mm_journal() { # line...
  printf '%s\n' "$@" >"$SCRATCH/mm-journal"
  stub journalctl 'status=0; for a; do if [[ $prev == -g ]]; then grep -E -- "$a" "$SCRATCH/mm-journal" || status=1; fi; prev=$a; done; exit $status'
}

@test "parts: a modem locked by its maker, with no unlock or one that failed, is said, Lenovo's with its tool" {
  export NOVA_FCC_ADMIN="$SCRATCH/fcc-admin" NOVA_FCC_PACKAGE="$SCRATCH/fcc-package" NOVA_FCC_AVAILABLE="$SCRATCH/fcc-available"
  mkdir -p "$NOVA_FCC_ADMIN" "$NOVA_FCC_PACKAGE" "$NOVA_FCC_AVAILABLE" "$NOVA_SYS/class/dmi/id"
  pci 0000:08:00.0 0x0d4000 0x14c3 0x4d75 mtk_t7xx
  echo LENOVO >"$NOVA_SYS/class/dmi/id/sys_vendor"
  mm_journal "[modem0] state changed (disabled -> enabling)" "[modem0] couldn't enable interface: 'Invalid transition'"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the cellular modem (14c3:4d75) is locked by its maker, and ModemManager has no unlock for it"* ]]
  [[ $output == *"https://github.com/lenovo/lenovo-wwan-unlock"* ]]
  # Where ModemManager looks first, and no package's file is.
  [[ $output == *"Lenovo's unlock script turns it on, put in $NOVA_FCC_ADMIN/14c3:4d75"* ]]
  touch "$SCRATCH/unlock"
  ln -sfn "$SCRATCH/unlock" "$NOVA_FCC_PACKAGE/14c3:4d75"
  run doctor
  [[ $output == *"warn  the cellular modem (14c3:4d75) is locked by its maker, and ModemManager's unlock for it did not work"* ]]
}

@test "parts: a locked modem whose unlock ModemManager ships, not turned on, is said with the link that turns it on" {
  export NOVA_FCC_ADMIN="$SCRATCH/fcc-admin" NOVA_FCC_PACKAGE="$SCRATCH/fcc-package" NOVA_FCC_AVAILABLE="$SCRATCH/fcc-available"
  mkdir -p "$NOVA_FCC_ADMIN" "$NOVA_FCC_PACKAGE" "$NOVA_FCC_AVAILABLE"
  pci 0000:08:00.0 0x0d4000 0x105b 0xe0ab mhi-pci-generic
  touch "$NOVA_FCC_AVAILABLE/105b:e0ab"
  mm_journal "[modem0] couldn't enable interface: 'Invalid transition'"
  run doctor
  [[ $output == *"warn  the cellular modem (105b:e0ab) is locked by its maker, and ModemManager's unlock for it is not turned on"* ]]
  [[ $output == *"sudo ln -s $NOVA_FCC_AVAILABLE/105b:e0ab $NOVA_FCC_ADMIN/"* ]]
  [[ $output != *"lenovo-wwan-unlock"* ]]
}

@test "parts: a modem that came on after a failed try, or never failed, says nothing" {
  pci 0000:08:00.0 0x0d4000 0x105b 0xe0ab mhi-pci-generic
  mm_journal "[modem0] couldn't enable interface: 'Invalid transition'" "[modem0] state changed (enabling -> enabled)"
  run doctor
  [[ $output != *"locked by its maker"* ]]
  mm_journal "[modem0] state changed (enabling -> enabled)"
  run doctor
  [[ $output != *"locked by its maker"* ]]
}

@test "parts: an Intel MIPI camera with no video device, or no libcamera for apps to see it" {
  pci 0000:00:05.0 0x048000 0x8086 0xa75d intel-ipu6
  run doctor
  [[ $output == *"warn  the camera (Intel IPU) has no video device: its driver or firmware did not load"* ]]
  mkdir -p "$NOVA_SYS/bus/pci/devices/0000:00:05.0/intel_ipu6.isys.40/video4linux/video0"
  NOT_INSTALLED="pipewire-libcamera" run doctor
  [[ $output == *"warn  apps cannot see the camera: it needs libcamera"*"sudo pacman -S libcamera libcamera-ipa pipewire-libcamera"* ]]
  run doctor
  [[ $output != *camera* ]]
  # Not every Intel device is a camera.
  rm -r "$NOVA_SYS/bus/pci/devices/0000:00:05.0"
  pci 0000:00:05.0 0x048000 0x8086 0x1234
  run doctor
  [[ $output != *camera* ]]
}

@test "parts: sleep without hibernation: why, as a warning on a laptop and as information on a desktop" {
  write_file "$NOVA_SYS/power/mem_sleep" '[s2idle]'
  write_file "$NOVA_SYS/power/state" 'freeze mem'
  write_file "$NOVA_PROC/swaps" $'Filename\tType\tSize\tUsed\tPriority\n/dev/zram0 partition 8388604 0 100\n'
  write_file "$NOVA_PROC/meminfo" 'MemTotal:       16000000 kB'
  write_file "$NOVA_PROC/cmdline" 'root=PARTUUID=x rw quiet'
  run doctor
  [[ $output == *"--    sleep: s2idle, and hibernation"* ]]
  stub nova-hibernation-available 'exit 1'
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"--    sleep: s2idle; no hibernation"$'\n'"      The kernel offers no hibernation."$'\n'"      There is no swap on a disk to keep the memory in."$'\n'"      The boot line has no resume=, so a hibernated image may not be found."* ]]
  stub nova-hw-laptop 'exit 0'
  write_file "$NOVA_SYS/power/state" 'freeze mem disk'
  write_file "$NOVA_PROC/swaps" $'Filename\tType\tSize\tUsed\tPriority\n/swap/swapfile file 8388604 0 -2\n'
  write_file "$NOVA_PROC/cmdline" 'root=PARTUUID=x rw resume=PARTUUID=x resume_offset=1'
  run doctor
  [[ $output == *"warn  this computer cannot hibernate, so a closed lid only suspends, which empties the battery in a few days"$'\n'"      The swap (8 GiB) is smaller than the memory (15 GiB)."* ]]
  write_file "$NOVA_PORTABLE_MARKER"
  run doctor
  [[ $output == *"--    sleep: s2idle; a portable Nova never hibernates"* ]]
  [[ $output != *"cannot hibernate"* ]]
}

# The whole platform waits for every device to be down before it reaches
# S0ix, NVIDIA's card too: its driver puts it down for the sleep only when
# allowed (NVreg_EnableS0ixPowerManagement), and only where the computer and
# the card both can. Where the card is on the bus, the driver's power file
# says which, and whether it puts the card down while idle (runtime D3).
@test "parts: a laptop that sleeps in s2idle with NVIDIA's driver not allowed to put its card down for it warns; allowed, a computer that cannot, S3, no driver and desktops say nothing" {
  stub nova-hw-laptop 'exit 0'
  write_file "$NOVA_SYS/power/mem_sleep" '[s2idle]'
  write_file "$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement" 0
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the NVIDIA card keeps this laptop out of its deep sleep whenever it sleeps with the card on the bus, which empties the battery in a night"$'\n'"      Its driver can put the card down for the sleep: echo 'options nvidia NVreg_EnableS0ixPowerManagement=1' | sudo tee /etc/modprobe.d/nova-nvidia-s0ix.conf, then restart."* ]]
  echo 1 >"$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  echo 0 >"$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement"
  echo 's2idle [deep]' >"$NOVA_SYS/power/mem_sleep"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  echo '[s2idle]' >"$NOVA_SYS/power/mem_sleep"
  stub nova-hw-laptop 'exit 1'
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  stub nova-hw-laptop 'exit 0'
  # The card on the bus, awake for good (runtime D3 off), on a computer
  # and a card that can: a real risk.
  local power="$NOVA_PROC/driver/nvidia/gpus/0000:01:00.0/power"
  write_file "$power" "$(printf '%s\n' \
    'Runtime D3 status:          Disabled by default' 'Video Memory:               Active' '' \
    'GPU Hardware Support:' ' Video Memory Self Refresh: Supported' ' Video Memory Off:          Supported' '' \
    'S0ix Power Management:' ' Platform Support:          Supported' ' Status:                    Disabled' '' \
    'Notebook Dynamic Boost:     Supported')"
  run doctor
  [[ $output == *"warn  the NVIDIA card keeps this laptop out of its deep sleep"* ]]
  # The driver's word, not the setting's: set, but not in force, warns;
  # in force says nothing.
  echo 1 >"$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement"
  run doctor
  [[ $output == *"warn  the NVIDIA card keeps this laptop out of its deep sleep"* ]]
  sed -i 's/ Status: *Disabled/ Status:                    Enabled/' "$power"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  sed -i 's/ Status: *Enabled/ Status:                    Disabled/' "$power"
  echo 0 >"$NOVA_SYS/module/nvidia/parameters/NVreg_EnableS0ixPowerManagement"
  # A card put down while idle: said, not warned of.
  sed -i 's/^Runtime D3 status: .*/Runtime D3 status:          Enabled (fine-grained)/' "$power"
  run doctor
  [[ $output == *"--    the NVIDIA card sleeps when idle, but a program using it as the lid shuts keeps this laptop out of its deep sleep"$'\n'"      Its driver can put the card down for the sleep"* ]]
  [[ $output != *"warn  the NVIDIA card"* ]]
  sed -i 's/^Runtime D3 status: .*/Runtime D3 status:          Disabled by default/' "$power"
  # A card that cannot keep its memory for it, or a computer that cannot
  # let it: the setting cannot help, so nothing is said.
  sed -i 's/Video Memory Self Refresh: *Supported/Video Memory Self Refresh: Not Supported/' "$power"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  sed -i 's/Video Memory Self Refresh: .*/Video Memory Self Refresh: Supported/' "$power"
  sed -i 's/Platform Support: *Supported/Platform Support:          Not Supported/' "$power"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
  rm -r "$NOVA_SYS/module/nvidia"
  run doctor
  [[ $output != *"NVIDIA card"* ]]
}

@test "parts: a laptop's last sleep that never reached the processor's deep sleep warns; one that did, none yet, S3, no driver and desktops say nothing" {
  working_laptop
  # The real reader, on the test's /sys (its own cases are in hw.bats).
  ln -s "$REPO_ROOT/src/cli/bin/nova-hw-last-sleep" "$SCRATCH/bin/"
  write_file "$NOVA_SYS/power/mem_sleep" '[s2idle]'
  local stats=$NOVA_SYS/power/suspend_stats
  write_file "$stats/success" 3
  write_file "$stats/last_hw_sleep" 0
  # What amd_pmc sets as it loads: 2^64 - 1, past bash's arithmetic.
  write_file "$stats/max_hw_sleep" 18446744073709551615
  mkdir -p "$NOVA_SYS/bus/platform/drivers/amd_pmc"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"warn  the last sleep never reached the processor's deep sleep, so it emptied the battery almost as fast as staying awake"$'\n'"      nova sleep report says what the kernel said kept it awake"* ]]
  run doctor --json
  jq -e 'any(.[]; .level == "warn" and (.what | startswith("the last sleep never reached")))' <<<"$output"
  # One that got there: 41 minutes of it.
  echo 2460000000 >"$stats/last_hw_sleep"
  run doctor
  [[ $output != *"deep sleep"* ]]
  # No sleep yet this boot: the 0 is no sleep's.
  echo 0 >"$stats/last_hw_sleep"
  echo 0 >"$stats/success"
  run doctor
  [[ $output != *"deep sleep"* ]]
  # S3, where the firmware sleeps and the kernel learns nothing of how deep.
  echo 3 >"$stats/success"
  echo 's2idle [deep]' >"$NOVA_SYS/power/mem_sleep"
  run doctor
  [[ $output != *"deep sleep"* ]]
  # A desktop has no battery for it to empty.
  echo '[s2idle]' >"$NOVA_SYS/power/mem_sleep"
  stub nova-hw-laptop 'exit 1'
  run doctor
  [[ $output != *"deep sleep"* ]]
  # No driver that reports it: the files are there, at 0, and say nothing.
  stub nova-hw-laptop 'exit 0'
  echo 0 >"$stats/max_hw_sleep"
  run doctor
  [[ $output != *"deep sleep"* ]]
  echo 18446744073709551615 >"$stats/max_hw_sleep"
  # A kernel without the files.
  rm "$stats/last_hw_sleep"
  run doctor
  [ "$status" -eq 0 ]
  [[ $output != *"deep sleep"* ]]
}

# --- --bundle --------------------------------------------------------------------

# A world with something to hide in each place a report reads from: the
# journal, the crashes, the firmware's serial numbers.
bundle_world() {
  mkdir -p "$HOME/Fetched" "$HOME/.config"
  # shellcheck disable=SC2016 # $HOME is user-dirs.dirs' own
  printf 'XDG_DOWNLOAD_DIR="$HOME/Fetched"\n' >"$HOME/.config/user-dirs.dirs"
  ln -s "$REPO_ROOT/src/cli/bin/nova-user-dir" "$SCRATCH/bin/"
  write_file "$NOVA_PROC/sys/kernel/hostname" 'andres-p1'
  # The report of a user's own run: not under sudo, as CI runs the tests.
  unset SUDO_USER SUDO_UID SUDO_GID
  export USER=andres
  local field
  for field in sys_vendor:LENOVO product_name:20Y4S34G33 "product_version:ThinkPad P1 Gen 4i" "bios_version:N40ET53W (1.35 )" \
    product_serial:SERIAL-PRODUCT board_serial:SERIAL-BOARD product_uuid:4c4c4544-0042-3510-8051-b4c04f4b3732; do
    write_file "$NOVA_SYS/class/dmi/id/${field%%:*}" "${field#*:}"
  done
  export SECRET_LINE="wlan0: a4:c3:f0:12:34:56 at 192.168.1.23 and fe80::1c2b:3cff:fe4d:5e6f, SSID 'HomeNet', $HOME/notes.txt, SerialNumber: ABC123, IMEI: 356938035643809, boot 0d3c1f5e-7a2b-4c9d-8e1f-2a3b4c5d6e7f, machine 4c1e2a7b9d3f4e5a8b6c7d8e9f0a1b2c, host Andres-P1.local, pam session for user \"andres\" on /run/media/andres/disk"
  stub journalctl 'case " $* " in
    *" -p warning "*) printf "%s\n" \
      "2026-11-16T10:00:00+01:00 NetworkManager[700]: <warn> $SECRET_LINE" \
      "2026-11-16T10:00:00+01:00 nova-airdrop-bell[650]: the controller dropped 1a2b 3c4d" \
      "    with a line that goes with it" ;;
    *" -k "*) ;;
    *) printf "%s\n" \
      "2026-11-16T10:00:01+01:00 kernel: usb 3-9: $SECRET_LINE" \
      "2026-11-16T10:00:01+01:00 nova-airdropd[640]: this computer is \"Den\" to senders" \
      "2026-11-16T10:00:01+01:00 nova-airdrop-bell[650]: near: 1a2b 3c4d 5e6f 7a8b" \
      "    with a line that goes with it" \
      "2026-11-16T10:00:01+01:00 nova-iphone-notifications[660]: nova-iphone-notifications: Anna B connected" \
      "    with a line that goes with it" \
      "2026-11-16T10:00:02+01:00 nova-powerd[900]: tier 2" \
      "    and a line that goes with it" \
      "2026-11-16T10:00:03+01:00 ModemManager[744]: <info> not Nova" \
      "2026-11-16T10:00:04+01:00 systemd[1]: nova-power.service: Deactivated successfully." \
      "2026-11-16T10:00:05+01:00 quickshell[1200]: the shell" ;;
  esac'
  stub coredumpctl 'echo "Sun 2026-11-16 10:00:00 CET 4242 1000 1000 SIGSEGV missing $HOME/bin/crashy"'
  stub snapper 'echo "No permissions."'
  # lspci would wake a sleeping graphics card: the devices come from sysfs.
  stub lspci 'echo "lspci ran" >>"$SCRATCH/lspci-ran"'
  write_file "$NOVA_SYS/bus/pci/devices/0000:00:1f.6/vendor" 0x8086
  write_file "$NOVA_SYS/bus/pci/devices/0000:00:1f.6/device" 0x15fc
  write_file "$NOVA_SYS/bus/pci/devices/0000:00:1f.6/class" 0x020000
  mkdir -p "$NOVA_SYS/bus/pci/drivers/e1000e"
  ln -s ../../drivers/e1000e "$NOVA_SYS/bus/pci/devices/0000:00:1f.6/driver"
  stub lsusb 'echo "Bus 003 Device 008: ID 13d3:5271 IMC Networks Integrated RGB Camera"'
  # The compositor's graphics memory, in the DRM fdinfo of its /dev/dri file.
  ln -s "$REPO_ROOT/src/cli/bin/nova-doctor-gpu-memory" "$SCRATCH/bin/"
  mkdir -p "$NOVA_PROC/964/fd" "$NOVA_PROC/964/fdinfo"
  echo Hyprland >"$NOVA_PROC/964/comm"
  ln -s /dev/dri/renderD128 "$NOVA_PROC/964/fd/43"
  printf 'drm-driver:\ti915\ndrm-client-id:\t7\ndrm-pdev:\t0000:00:02.0\ndrm-total-system0:\t841984 KiB\ndrm-shared-system0:\t479744 KiB\n' >"$NOVA_PROC/964/fdinfo/43"
  # What the memory in use is made of, from the kernel's two files.
  ln -s "$REPO_ROOT/src/cli/bin/nova-doctor-memory" "$SCRATCH/bin/"
  write_file "$NOVA_PROC/meminfo" 'MemTotal:       16000000 kB
MemFree:        12000000 kB
MemAvailable:   13000000 kB
Cached:          2000000 kB
Active(file):    1000000 kB
Inactive(file):   800000 kB
AnonPages:       1500000 kB
Shmem:            200000 kB
KReclaimable:     200000 kB
SUnreclaim:       100000 kB'
  write_file "$NOVA_PROC/zoneinfo" 'Node 0, zone   Normal
        min      16000
        low      41000
        high     66000
        managed  4000000
        protection: (0, 0, 0, 0, 0)
  pagesets
    cpu: 0
              count:    2560'
  stub pacman 'case $1 in
    -Qq) printf "%s\n" nova linux-nova hyprland quickshell firefox ;;
    -Q) shift; if (($#)); then for p; do echo "$p 1.0-1"; done; else echo "nova 1.0.0beta.1-1"; fi ;;
    -Qk) echo "nova: 1200 total files, 0 missing files" ;;
  esac'
}

unpacked() { # the report, unpacked into $SCRATCH/report; prints its folder
  mkdir -p "$SCRATCH/report"
  tar -C "$SCRATCH/report" -xzf "$1"
  echo "$SCRATCH/report"/nova-report-*
}

@test "--bundle: one file in the downloads folder, its path, then a line of what is in it" {
  bundle_world
  run doctor --bundle
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^"$HOME/Fetched/nova-report-"[0-9-]+\.tar\.gz$ ]]
  [[ ${lines[1]} == "Inside: this check, the journal of this start and the last"*", crashes, snapshots, package versions, no boot menu (sudo adds it), the model, its PCI and USB devices, what the memory in use is made of, and the graphics memory each program holds. Masked: "* ]]
  [ "${#lines[@]}" -eq 2 ]
  [ "$(stat -c %a "${lines[0]}")" = 600 ]
  # Packed elsewhere and moved in: nothing else is left there.
  [ "$(ls -A "$HOME/Fetched")" = "${lines[0]##*/}" ]
  local dir
  dir=$(unpacked "${lines[0]}")
  [ "$(cd "$dir" && ls | paste -sd' ')" = "boot-entries.txt crashes.txt doctor.txt gpu-memory.txt journal-last-start-nova.txt journal-last-start-warnings.txt journal-this-start-nova.txt journal-this-start-warnings.txt memory.txt model.txt packages.txt pci.txt snapshots.txt usb.txt" ]
  grep -qx '     822.2      468.5        0.0        0.0  Hyprland (964)' "$dir/gpu-memory.txt"
  grep -q '^Memory in use: 2.86 of 15.26 GiB' "$dir/memory.txt"
  grep -q '^    257.8  the kernel reserve' "$dir/memory.txt"
  grep -q '^     10.0  free pages on the per-CPU lists' "$dir/memory.txt"
  grep -q '^ok    / is writable btrfs' "$dir/doctor.txt"
  [ "$(cat "$dir/packages.txt")" = "nova 1.0-1
linux-nova 1.0-1
hyprland 1.0-1
quickshell 1.0-1" ]
  grep -qx 'product_version  ThinkPad P1 Gen 4i' "$dir/model.txt"
  grep -qx '0000:00:1f.6 class 0x020000 id 0x8086:0x15fc driver e1000e' "$dir/pci.txt"
  [ ! -e "$SCRATCH/lspci-ran" ]
  grep -q 'Integrated RGB Camera' "$dir/usb.txt"
  grep -qx 'No permissions.' "$dir/snapshots.txt"
  # Nova's own lines, the shell's and the kernel's, and nobody else's.
  grep -q 'nova-powerd\[900\]: tier 2' "$dir/journal-this-start-nova.txt"
  grep -qx '    and a line that goes with it' "$dir/journal-this-start-nova.txt"
  grep -q 'systemd\[1\]: nova-power.service: Deactivated' "$dir/journal-this-start-nova.txt"
  grep -q 'quickshell\[1200\]: the shell' "$dir/journal-this-start-nova.txt"
  grep -q 'kernel: usb 3-9' "$dir/journal-this-start-nova.txt"
  fails grep -q ModemManager "$dir/journal-this-start-nova.txt"
  grep -q 'NetworkManager\[700\]' "$dir/journal-this-start-warnings.txt"
  # AirDrop's lines and the iPhone notifications', from a start before the
  # update that took them away: none, nor the lines that went with them.
  fails grep -rqi -e airdrop -e 1a2b -e 'goes with it' "$dir"/journal-*-warnings.txt
  fails grep -rqi -e airdrop -e 1a2b -e 'to senders' -e 'with a line' -e iphone -e Anna "$dir"/journal-*-nova.txt
}

@test "--bundle: nothing in it says whose computer it is" {
  bundle_world
  run doctor --bundle
  [ "$status" -eq 0 ]
  local dir secret
  dir=$(unpacked "${lines[0]}")
  for secret in a4:c3:f0:12:34:56 192.168.1.23 fe80::1c2b 3cff:fe4d HomeNet "$HOME" ABC123 356938035643809 \
    0d3c1f5e-7a2b 4c1e2a7b9d3f4e5a8b6c7d8e9f0a1b2c andres-p1 SERIAL-PRODUCT SERIAL-BOARD 4c4c4544; do
    fails grep -rqF -- "$secret" "$dir"
  done
  fails grep -rqiF andres "$dir"
  grep -qF "XX:XX:XX:XX:XX:XX at <ip> and <ip>, SSID '<network>', ~/notes.txt, SerialNumber: <serial>, IMEI: <serial>, boot <uuid>, machine <id>, host <computer>.local, pam session for user \"<user>\" on /run/media/<user>/disk" "$dir/journal-this-start-warnings.txt"
  grep -qF '~/bin/crashy' "$dir/crashes.txt"
}

@test "--bundle: BlueZ's MACs, USB network names, any SSID, phone numbers, S/N and the owner's name masked; versions, ids and times not" {
  bundle_world
  stub getent 'if [[ $1 == passwd && $2 == andres ]]; then echo "andres:x:1000:1000:Andre Sample,,,:/home/andres:/bin/bash"; else exec /usr/bin/getent "$@"; fi'
  stub journalctl 'case " $* " in
    *" -p warning "*) printf "%s\n" \
      "2026-11-16T10:00:06+01:00 wireplumber[1300]: /org/bluez/hci0/dev_A4_83_E7_11_22_33 and bluez_output.A4_83_E7_11_22_33.1" \
      "2026-11-16T10:00:07+01:00 NetworkManager[700]: device (enx001122334455): SSID='"'"'Cafe'"'"' then ssid: Hotel Lobby" \
      "2026-11-16T10:00:08+01:00 ModemManager[744]: own numbers: +4915112345678, and a call from +1 (555) 123-4567" \
      "2026-11-16T10:00:09+01:00 kernel: usb 3-9: S/N: QX7781" \
      "2026-11-16T10:00:10+01:00 nova-shell[1200]: Andre Sample, andres:andres" \
      "2026-11-16T10:00:11+01:00 kernel: Linux version 7.2.11-arch-nova, 0000:00:14.0 [8086:a0f0], +12.5 ms, firmware 1.0+20251111" ;;
  esac'
  run doctor --bundle
  [ "$status" -eq 0 ]
  local dir
  dir=$(unpacked "${lines[0]}")
  [ "$(cut -d' ' -f2- "$dir/journal-this-start-warnings.txt")" = "wireplumber[1300]: /org/bluez/hci0/dev_XX:XX:XX:XX:XX:XX and bluez_output.XX:XX:XX:XX:XX:XX.1
NetworkManager[700]: device (enxXXXXXXXXXXXX): SSID='<network>' then ssid: <network>
ModemManager[744]: own numbers: <number>, and a call from <number>
kernel: usb 3-9: S/N: <serial>
nova-shell[1200]: <name> <name>, <user>:<user>
kernel: Linux version 7.2.11-arch-nova, 0000:00:14.0 [8086:a0f0], +12.5 ms, firmware 1.0+20251111" ]
  grep -q '^2026-11-16T10:00:11+01:00 ' "$dir/journal-this-start-warnings.txt"
}

@test "--bundle: e-mail addresses masked; units' instances, files and local names not" {
  bundle_world
  stub journalctl 'case " $* " in
    *" -p warning "*) printf "%s\n" \
      "2026-11-16T10:00:12+01:00 gpg[900]: key of Some One <some.one+nova@mail.example.co.uk>, ANDRE@EXAMPLE.ORG" \
      "2026-11-16T10:00:13+01:00 systemd[1]: user@1000.service, getty@tty1.service, wayland-wm@hyprland.desktop.service, dbus-:1.2-org.a11y.atspi.Registry@0.service" \
      "2026-11-16T10:00:14+01:00 uwsm[950]: icon@2x.png, mesa@25.1.git, wayland-wm@hyprland.desktop, user@host.local, Logo@3x.SVG; ssh to user@host.local." \
      "2026-11-16T10:00:15+01:00 gpg[900]: root@163.com, a.b@sub.example.io, me@my.name.xyz, pics@2x.png.example.com, x@y.so" ;;
  esac'
  run doctor --bundle
  [ "$status" -eq 0 ]
  local dir
  dir=$(unpacked "${lines[0]}")
  [ "$(cut -d' ' -f2- "$dir/journal-this-start-warnings.txt")" = "gpg[900]: key of Some One <<email>>, <email>
systemd[1]: user@1000.service, getty@tty1.service, wayland-wm@hyprland.desktop.service, dbus-:1.2-org.a11y.atspi.Registry@0.service
uwsm[950]: icon@2x.png, mesa@25.1.git, wayland-wm@hyprland.desktop, user@host.local, Logo@3x.SVG; ssh to user@host.local.
gpg[900]: <email>, <email>, <email>, <email>, <email>" ]
}

# Downloads is a folder Flatpaks are given: a link at a name the report is
# written by (one known to the second) took the writing on to the account's
# own files.
# The report's own name taken takes the next free one: an app that may write
# Downloads kept the report out with a file at each name it might have.
@test "--bundle: a link left at the report's name, or at its .part, is not written through: the next free name" {
  bundle_world
  local at stamp
  echo 'my shell' >"$SCRATCH/bashrc"
  echo 'my notes' >"$SCRATCH/notes"
  # Every name of the next half minute: the report's own stamp is taken as
  # it starts, which a busy CI runner can put seconds after this (CI run
  # 47564400171 got past six).
  for at in $(seq 0 29); do
    stamp=$(date -d "+$at seconds" +%Y-%m-%d-%H%M%S)
    ln -s "$SCRATCH/bashrc" "$HOME/Fetched/nova-report-$stamp.tar.gz.part"
    ln -s "$SCRATCH/notes" "$HOME/Fetched/nova-report-$stamp.tar.gz"
  done
  run doctor --bundle
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^"$HOME/Fetched/nova-report-"[0-9-]+-2\.tar\.gz$ ]]
  [[ -f ${lines[0]} && ! -L ${lines[0]} ]]
  tar -tzf "${lines[0]}" | grep -q '/doctor.txt$'
  [ "$(cat "$SCRATCH/bashrc")" = 'my shell' ]
  [ "$(cat "$SCRATCH/notes")" = 'my notes' ]
  # So into a folder given, its names of the next half minute taken too.
  mkdir "$SCRATCH/out"
  for at in $(seq 0 29); do
    ln -s "$SCRATCH/notes" "$SCRATCH/out/nova-report-$(date -d "+$at seconds" +%Y-%m-%d-%H%M%S).tar.gz"
  done
  run doctor --bundle "$SCRATCH/out"
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^"$SCRATCH/out/nova-report-"[0-9-]+-2\.tar\.gz$ ]]
  [ "$(cat "$SCRATCH/notes")" = 'my notes' ]
  # Named by the user, and there already: refused, not gone over.
  echo mine >"$SCRATCH/mine.tar.gz"
  run doctor --bundle "$SCRATCH/mine.tar.gz"
  [ "$status" -eq 1 ]
  [[ $output == *"could not write $SCRATCH/mine.tar.gz: something is there already"* ]]
  [ "$(cat "$SCRATCH/mine.tar.gz")" = mine ]
}

@test "--bundle into a folder, or into a file named" {
  bundle_world
  mkdir -p "$SCRATCH/out"
  run doctor --bundle "$SCRATCH/out"
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^"$SCRATCH/out/nova-report-"[0-9-]+\.tar\.gz$ ]]
  [ -f "${lines[0]}" ]
  run doctor --bundle "$SCRATCH/out/mine.tar.gz"
  [ "${lines[0]}" = "$SCRATCH/out/mine.tar.gz" ]
  tar -tzf "$SCRATCH/out/mine.tar.gz" | grep -q '/doctor.txt$'
  # No downloads folder: the home.
  rm -rf "$HOME/Fetched" "$HOME/.config"
  run doctor --bundle
  [[ ${lines[0]} =~ ^"$HOME/nova-report-" ]]
  run doctor --bundle a b
  [ "$status" -eq 2 ]
}

@test "--bundle with the boot menu readable names its entries, never their command lines" {
  bundle_world
  write_file "$NOVA_BOOT_ESP/limine.conf" '/+Nova
  comment: machine-id=4c1e2a7b9d3f4e5a8b6c7d8e9f0a1b2c
  //linux-nova
    cmdline: root=UUID=0d3c1f5e-7a2b-4c9d-8e1f-2a3b4c5d6e7f rw
'
  run doctor --bundle
  [[ ${lines[1]} == *"the boot menu's entries"* ]]
  local dir
  dir=$(unpacked "${lines[0]}")
  [ "$(cat "$dir/boot-entries.txt")" = "/+Nova
//linux-nova" ]
}

# Games & apps: a pacman whose installed packages are $PKGS, of which $DEPS
# came as dependencies, and that says which of its arguments are in
# $NOT_INSTALLED.
games_pacman() {
  stub pacman 'case $1 in
    -Qq) printf "%s\n" $PKGS ;;
    -Qqd) shift; for p in "$@"; do [[ " $DEPS " == *" $p "* ]] && echo "$p"; done; exit 0 ;;
    -Q) [[ -z ${2:-} ]] && exit 0; [[ $2 == nova ]] && { echo "nova 1.0.0beta.1-1"; exit 0; }; [[ " $PKGS " == *" $2 "* ]] ;;
    -Qk) echo "nova: 1200 total files, 0 missing files" ;;
    -T) shift; for p in "$@"; do [[ " ${NOT_INSTALLED:-} " != *" $p "* ]] || echo "$p"; done ;;
  esac'
}

@test "games: with everything in place, one line says so" {
  games_pacman
  PKGS="nova steam-devices" DEPS='' run doctor
  [ "$status" -eq 0 ]
  [[ $output == *"ok    games and apps: 32-bit repository, graphics drivers, ntsync and controllers in place"* ]]
}

@test "games: Steam on an Intel laptop that pacman gave NVIDIA's driver, and nothing else in place" {
  games_pacman
  stub pacman-conf 'echo core; echo extra'
  stub nova-flatpak-gl 'echo "the user Flatpak installation lacks org.freedesktop.Platform.GL.nvidia-620-73-04 for NVIDIA'"'"'s driver"; exit 1'
  rm "$NOVA_NTSYNC"
  PKGS="nova steam lib32-glibc nvidia-utils lib32-nvidia-utils" DEPS="nvidia-utils lib32-nvidia-utils" \
    NOT_INSTALLED="lib32-mesa lib32-vulkan-intel" STRAY="nvidia-utils lib32-nvidia-utils" run doctor
  # Warnings: the run passes.
  [ "$status" -eq 0 ]
  [[ $output == *"Arch's 32-bit repository (multilib) is off"* ]]
  [[ $output == *"32-bit games lack this computer's graphics drivers: lib32-mesa lib32-vulkan-intel"* ]]
  [[ $output == *"NVIDIA's driver is installed without NVIDIA's kernel module to run it: nvidia-utils lib32-nvidia-utils"* ]]
  [[ $output == *"The user Flatpak installation lacks org.freedesktop.Platform.GL.nvidia-620-73-04"* ]]
  [[ $output == *"ntsync is not loaded"* ]]
  # With multilib off, nova update cannot install them until it is on.
  [[ $output == *"They come from the 32-bit repository: with it on (above), nova update installs them."* ]]
  [[ $output == *"steam-devices) are not installed"* ]]
  [[ $output != *"games and apps: 32-bit repository"* ]]
}

@test "games: what is stray and what is missing is the resolver's, as nova update reads it, a portable Nova's too" {
  games_pacman
  # NVIDIA's driver as a dependency, which the resolver does not call stray
  # (its module is installed, or it is an older driver's): no warning.
  PKGS="nova steam-devices nvidia-utils" DEPS="nvidia-utils" run doctor
  [[ $output != *"NVIDIA's driver is installed"* ]]
  grep -qx -- --stray "$SCRATCH/hw-asked"
  # On a portable Nova both are asked as for one: nouveau's drivers, never
  # NVIDIA's (nova-update-apply asks the same).
  : >"$SCRATCH/hw-asked"
  touch "$NOVA_PORTABLE_MARKER"
  PKGS="nova steam-devices steam lib32-glibc" DEPS="" run doctor
  grep -qx -- '--portable --lib32' "$SCRATCH/hw-asked"
  grep -qx -- '--portable --stray' "$SCRATCH/hw-asked"
  fails grep -qvE '^--portable ' "$SCRATCH/hw-asked"
}

# pacman -Qq lists thousands of packages: grep -q stopped reading at the first
# lib32- one, pacman died of SIGPIPE, and under pipefail the check read "none".
@test "games: 32-bit packages are seen among thousands, not only in a short list" {
  games_pacman
  # The same pacman, with 20000 more packages after the 32-bit one.
  sed -i 's|-Qq) printf "%s\\n" $PKGS ;;|-Qq) printf "%s\\n" $PKGS; seq -f "zz-package-%05g" 20000 ;;|' "$SCRATCH/bin/pacman"
  grep -q 'seq -f' "$SCRATCH/bin/pacman"
  PKGS="nova steam lib32-glibc" DEPS="" NOT_INSTALLED="lib32-mesa lib32-vulkan-intel" run doctor
  [[ $output == *"32-bit games lack this computer's graphics drivers: lib32-mesa lib32-vulkan-intel"* ]]
}
