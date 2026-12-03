#!/usr/bin/env bats

# The memory patch's list of bad memory beyond the boot entries: taken out of
# use at once (the kernel's soft_offline_page, a file here that keeps what is
# written to it), kept in the firmware (a fake efivarfs) so that a reinstall
# finds it, and taken out of use at a start whose boot entry lacks it. Against
# a scratch /etc and /var/lib, with pkexec, limine-update, chattr, systemctl
# and udevadm stubbed; tests/unit/cli/patch.bats has the patch itself.

load ../test_helper

GUID=0757137a-3a33-42ca-a5e5-37c9e5a351b3

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root NOVA_SYS=$SCRATCH/sys NOVA_PROC=$SCRATCH/proc CALLS=$SCRATCH/calls
  export NOVA_PATCH_APPLY=$REPO_ROOT/src/patch/bin/nova-patch-apply
  mkdir -p "$SCRATCH/bin" "$NOVA_ROOT/etc/limine-entry-tool.d" "$NOVA_PROC" \
    "$NOVA_SYS/devices/system/memory" "$NOVA_SYS/firmware/efi/efivars"
  write_file "$NOVA_SYS/class/dmi/id/product_uuid" $'4c4c4544-0051-3010-8052-b4c04f4e4d32\n'
  write_file "$NOVA_SYS/class/dmi/id/product_serial" $'PF3XYZ12\n'
  echo 'root=PARTUUID=x rw quiet' >"$NOVA_PROC/cmdline"
  OFFLINE=$NOVA_SYS/devices/system/memory/soft_offline_page
  VAR=$NOVA_SYS/firmware/efi/efivars/NovaBadMemory-$GUID
  : >"$OFFLINE"
  : >"$CALLS"
  printf '#!/bin/bash\nexec "$@"\n' >"$SCRATCH/bin/pkexec"
  chmod +x "$SCRATCH/bin/pkexec"
  stub limine-update
  stub chattr
  stub systemctl
  stub udevadm
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s${*:+ $*}" >>"$CALLS"\n%s\n' "$1" "${2:-exit 0}" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

nova_patch() { "$REPO_ROOT/src/patch/bin/nova-patch" "$@"; }
apply() { "$NOVA_PATCH_APPLY" "$@"; }

ram_conf() { grep -v '^#' "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"; }
ram_description() { sed -n 's/^description=//p' "$NOVA_ROOT/etc/nova/patches/ram/patch"; }

# The firmware's variable as efivarfs shows it: four bytes of attributes, then
# the value. firmware_list sets it; firmware_value reads the value back.
firmware_list() { # line...
  { printf '\x07\x00\x00\x00'; printf '%s\n' "$@"; } >"$VAR"
}
firmware_value() { tail -c +5 "$VAR"; }
firmware_attributes() { od -An -tx1 -N4 "$VAR" | tr -d ' \n'; }

# What was written to soft_offline_page, a line a page.
offlined() { cat "$OFFLINE"; }

@test "nova patch ram <address> takes the page out of use at once, and keeps it in the firmware" {
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [ "$(offlined)" = 0x65c5f4000 ]
  [[ $output == *"Took the bad memory out of use now: 1 page (4 KiB)."* ]]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
  [ "$(firmware_attributes)" = 07000000 ]
  [ "$(firmware_value)" = 'memmap=4K$0x65c5f4000' ]
  [[ $output == *"The list is in this computer's firmware too, so a reinstall keeps it."* ]]
  grep -qx "chattr +i -- $VAR" "$CALLS"
  grep -qx limine-update "$CALLS"
}

@test "the firmware is written only when its list grows" {
  nova_patch ram 0x65c5f4e18
  : >"$CALLS"
  touch -d 2020-01-01 "$VAR"
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [ "$(stat -c %Y "$VAR")" = "$(date -d 2020-01-01 +%s)" ]
  [[ $output != *firmware* ]]
  [ ! -s "$CALLS" ]
  # Another spot: the list in the firmware grows, unmarked to be written and
  # marked again.
  run nova_patch ram 0x1d4e1a008
  [ "$(firmware_value)" = $'memmap=4K$0x1d4e1a000\nmemmap=4K$0x65c5f4000' ]
  [ "$(sed -n 1p "$CALLS")" = "chattr -i -- $VAR" ]
  grep -qx "chattr +i -- $VAR" "$CALLS"
}

@test "pages this start's boot entry keeps out of use already are left alone" {
  echo 'root=PARTUUID=x rw quiet memmap=4K$0x65c5f4000' >"$NOVA_PROC/cmdline"
  run nova_patch ram 0x65c5f4e18 0x65c5f6010
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=12K$0x65c5f4000"' ]
  # The page between, joined to keep the command line short, and the new one.
  [ "$(offlined)" = $'0x65c5f5000\n0x65c5f6000' ]
  [[ $output == *"Took the bad memory out of use now: 2 pages (8 KiB)."* ]]
}

@test "a kernel that will not take memory out of use as it runs is said plainly, and the patch still goes in" {
  rm "$OFFLINE"
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [[ $output == *"This kernel cannot take memory out of use while it runs: the bad memory is out of use from the next start."* ]]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]

  # Every write refused (here: no room, as /dev/full answers).
  ln -s /dev/full "$OFFLINE"
  run nova_patch ram 0x1d4e1a008
  [ "$status" -eq 0 ]
  [[ $output == *"Could not take the bad memory out of use now (the kernel said: No space left on device): it is out of use from the next start."* ]]
  grep -q 'memmap=4K$0x1d4e1a000' "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
}

@test "the list in the firmware joins the patch's, so a system that lost the patch gets it all back" {
  firmware_list 'memmap=4K$0x65c5f4000'
  run nova_patch ram 0x1d4e1a008
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = "$(printf '%s\n' 'KERNEL_CMDLINE[default]+=" memmap=4K$0x1d4e1a000"' 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"')" ]
  [ "$(offlined)" = $'0x1d4e1a000\n0x65c5f4000' ]
  [ "$(firmware_value)" = $'memmap=4K$0x1d4e1a000\nmemmap=4K$0x65c5f4000' ]
}

@test "a list in the firmware Nova did not write is not read, and is written over" {
  firmware_list 'memmap=4K$0x65c5f4000' 'rm -rf /'
  run nova_patch ram 0x1d4e1a008
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x1d4e1a000"' ]
  [ "$(firmware_value)" = 'memmap=4K$0x1d4e1a000' ]
  # More than the patch ever keeps is not Nova's either.
  local i lines=()
  for ((i = 0; i < 17; i++)); do lines+=("$(printf 'memmap=4K$0x%x' $((0x100000000 + i * 0x400000)))"); done
  firmware_list "${lines[@]}"
  run apply ram-offline
  [ "$status" -eq 0 ]
  [ "$(offlined)" = 0x1d4e1a000 ]
}

@test "the memory test's finish takes out of use what the test did not set aside itself" {
  echo 'root=PARTUUID=x rw quiet memmap=4K$0x1d4e1a000' >"$NOVA_PROC/cmdline"
  nova_patch ram 0x1d4e1a008
  nova_patch ram test
  : >"$OFFLINE"
  echo 'root=PARTUUID=x rw quiet memmap=4K$0x1d4e1a000 memtest=4' >"$NOVA_PROC/cmdline"
  printf 'MemTotal:       32555792 kB\nEarlyMemtestBad:       1 kB\n' >"$NOVA_PROC/meminfo"
  printf '%s\n' 'early_memtest: # of tests: 4' \
    '  0000000000000000 bad mem addr 0x00000001d4e1c008 - 0x00000001d4e1c010 reserved' >"$SCRATCH/kernel.log"
  NOVA_KERNEL_LOG=$SCRATCH/kernel.log run apply ram-finish
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=12K$0x1d4e1a000"' ]
  # 0x1d4e1a000 is the command line's, 0x1d4e1c000 the test's: the page between is left.
  [ "$(offlined)" = 0x1d4e1b000 ]
  [ "$(firmware_value)" = 'memmap=12K$0x1d4e1a000' ]
}

@test "nova patch remove ram takes the list out of the firmware too; another computer's patch leaves it" {
  nova_patch ram 0x65c5f4e18
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [ ! -e "$VAR" ]
  [[ $output == *"Removed the list of bad memory from this computer's firmware"* ]]
  grep -qx "chattr -i -- $VAR" "$CALLS"

  nova_patch ram 0x65c5f4e18
  sed -i 's/^machine=.*/machine=0123456789abcdef/' "$NOVA_ROOT/etc/nova/patches/ram/patch"
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [ -e "$VAR" ]
}

@test "a portable Nova writes nothing into the firmware of the computer it starts" {
  nova_patch ram 0x65c5f4e18
  rm "$VAR"
  write_file "$NOVA_ROOT/etc/nova/portable"
  run apply apply
  [ ! -e "$VAR" ]
}

@test "at each start: what the boot entry does not keep out of use is taken out, from the firmware's list and the patch" {
  firmware_list 'memmap=4K$0x65c5f4000'
  run apply ram-offline
  [ "$status" -eq 0 ]
  [ "$(offlined)" = 0x65c5f4000 ]
  [[ $output == *"This start's boot entry does not keep all of this computer's bad memory out of use"* ]]
  [[ $output == *"Took the bad memory out of use now: 1 page (4 KiB)."* ]]
  # It writes nothing of its own: no lock, no state.
  [ ! -e "$NOVA_ROOT/var/lib/nova" ]

  # A boot entry with the list in it leaves nothing to do.
  : >"$OFFLINE"
  echo 'root=PARTUUID=x rw quiet memmap=4K$0x65c5f4000' >"$NOVA_PROC/cmdline"
  run apply ram-offline
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$OFFLINE" ]

  # The patch's spots count too, this computer's only.
  nova_patch ram 0x1d4e1a008
  : >"$OFFLINE"
  run apply ram-offline
  [ "$(offlined)" = 0x1d4e1a000 ]
  sed -i 's/^machine=.*/machine=0123456789abcdef/' "$NOVA_ROOT/etc/nova/patches/ram/patch"
  : >"$OFFLINE"
  rm "$VAR"
  run apply ram-offline
  [ -z "$output" ]
  [ ! -s "$OFFLINE" ]
}

@test "the installer's restore: the patch from the firmware's list, with no boot entries built" {
  firmware_list 'memmap=4K$0x65c5f4000'
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
  [ "$(grep -v '^#' "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf")" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
  [ "$(ram_description)" = "Keeps 1 bad spot in memory (4 KiB) out of use; the install of $(date +%F) carried the list over from this computer's firmware" ]
  [ "$(printf 'ram\ton\t')" = "$(cat "$NOVA_ROOT/var/lib/nova/patches")" ]
  fails grep -q limine-update "$CALLS"
  # The list is the same, so the firmware is not written again.
  fails grep -q chattr "$CALLS"
  [ ! -s "$OFFLINE" ]
  run nova_patch
  [[ ${lines[0]} == "ram, on" ]]

  # Nothing in the firmware: nothing to do.
  rm -rf "$NOVA_ROOT/etc/nova" "$VAR" "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/nova/patches/ram" ]
  # A damaged list is said, not guessed at.
  firmware_list 'memmap=4K$0x65c5f4000 quiet'
  run apply ram-restore
  [ "$status" -eq 1 ]
  [[ $output == *"the list of bad memory in this computer's firmware is damaged"* ]]
}

# The variable's name is in places that cannot share it: they have to agree,
# or the installer or the start's unit would look for another.
@test "the firmware variable has one name everywhere" {
  local name=NovaBadMemory-$GUID place
  for place in src/patch/bin/nova-patch-ram installer/install-ram.bash \
    src/patch/systemd/nova-patch-ram-offline.service docs/patches.md; do
    grep -q "$name" "$REPO_ROOT/$place" || { echo "$place does not name $name"; false; }
  done
  [ -z "$(grep -rhoE 'NovaBadMemory-[0-9a-f-]+' "$REPO_ROOT/src" "$REPO_ROOT/installer" "$REPO_ROOT/docs" | grep -vx "$name")" ]
}
