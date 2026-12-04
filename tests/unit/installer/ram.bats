#!/usr/bin/env bats

# installer/install-ram.bash: the bad memory an earlier Nova left in this
# computer's firmware, carried into the new system. Against a scratch target
# root, a fake efivarfs and DMI, with arch-chroot standing in as the target's
# own nova-patch-apply run on that root (as the new system's is, inside it).

load ../test_helper

GUID=0757137a-3a33-42ca-a5e5-37c9e5a351b3

setup() {
  setup_scratch
  export NOVA_INSTALLER_SHARE="$SCRATCH/share"
  export NOVA_EFI_PATH="$SCRATCH/sys/firmware/efi"
  export NOVA_TARGET="$SCRATCH/mnt"
  export NOVA_INSTALL_LOG="$SCRATCH/install.log"
  # The kernel's map of the memory, which the list is checked against.
  export NOVA_PROC="$SCRATCH/proc"
  mkdir -p "$NOVA_EFI_PATH/efivars" "$NOVA_TARGET/etc/limine-entry-tool.d" "$SCRATCH/bin" "$SCRATCH/proc"
  : >"$NOVA_INSTALL_LOG"
  write_file "$SCRATCH/sys/class/dmi/id/product_uuid" $'4c4c4544-0051-3010-8052-b4c04f4e4d32\n'
  write_file "$SCRATCH/sys/class/dmi/id/product_serial" $'PF3XYZ12\n'
  VAR=$NOVA_EFI_PATH/efivars/NovaBadMemory-$GUID
  # arch-chroot <root> <program> args: the program is the new system's
  # nova-patch-apply, run on the root it would be inside.
  cat >"$SCRATCH/bin/arch-chroot" <<EOF
#!/bin/bash
echo "arch-chroot \$*" >>"$SCRATCH/calls"
[[ \$2 == /usr/lib/nova/nova-patch-apply ]] || exit 0
NOVA_ROOT=\$1 NOVA_SYS=$SCRATCH/sys NOVA_PROC=$SCRATCH/proc exec "$REPO_ROOT/src/patch/bin/nova-patch-apply" "\${@:3}"
EOF
  chmod +x "$SCRATCH/bin/arch-chroot"
  for tool in limine-update chattr systemctl udevadm; do
    printf '#!/bin/bash\necho "%s $*" >>"%s/calls"\n' "$tool" "$SCRATCH" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
  : >"$SCRATCH/calls"
  export PATH="$SCRATCH/bin:$PATH"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/installer/nova-install"
}

teardown() { teardown_scratch; }

firmware_list() { # line...
  { printf '\x07\x00\x00\x00'; printf '%s\n' "nova-bad-memory 1" "$@"; } >"$VAR"
}

@test "the firmware's list becomes the new system's memory patch, said in one line" {
  firmware_list 'memmap=4K$0x65c5f4000'
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"This computer has 1 bad memory spot; Nova keeps it out of use"* ]]
  grep -qx 'KERNEL_CMDLINE\[default\]+=" memmap=4K$0x65c5f4000"' "$NOVA_TARGET/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  grep -q '^description=Keeps 1 bad spot in memory (4 KiB) out of use; the install of' "$NOVA_TARGET/etc/nova/patches/ram/patch"
  grep -qx "arch-chroot $NOVA_TARGET /usr/lib/nova/nova-patch-apply ram-restore" "$SCRATCH/calls"
  # The installer builds the entries itself, next.
  fails grep -q limine-update "$SCRATCH/calls"
}

@test "two spots are said as two, and two the patch joins as one" {
  firmware_list 'memmap=4K$0x1d4e1a000' 'memmap=4K$0x65c5f4000'
  run keep_bad_memory
  [[ $(said "$output") == *"This computer has 2 bad memory spots; Nova keeps them out of use"* ]]
  [ "$(grep -c "^KERNEL_CMDLINE" "$NOVA_TARGET/etc/limine-entry-tool.d/85-nova-patch-ram.conf")" -eq 2 ]

  # Within 1 MiB of each other, the patch keeps them as one; the firmware
  # keeps its list as it is, written by no installer.
  rm -r "$NOVA_TARGET/etc/nova" "$NOVA_TARGET/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  firmware_list 'memmap=4K$0x1d4e1a000' 'memmap=4K$0x1d4e1c000'
  cp "$VAR" "$SCRATCH/listed"
  run keep_bad_memory
  [[ $(said "$output") == *"This computer has 1 bad memory spot; Nova keeps it out of use"* ]]
  cmp "$VAR" "$SCRATCH/listed"
  fails grep -q chattr "$SCRATCH/calls"
}

@test "no list, a damaged one, or a portable install: nothing is carried; a damaged one is said" {
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$SCRATCH/calls" ]

  firmware_list 'memmap=4K$0x65c5f4000' 'something else'
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Could not carry this computer's bad memory over: its list is damaged."* ]]
  [[ $(said "$output") == *"After the install, nova patch ram test finds it again."* ]]
  [ ! -s "$SCRATCH/calls" ]
  # One that cannot be read.
  rm "$VAR"
  mkdir "$VAR"
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Could not carry this computer's bad memory over: its list could not be read."* ]]
  [ ! -s "$SCRATCH/calls" ]
  rmdir "$VAR"

  # Lists no Nova writes, by the rules every Nova reads it by: at 0 (on x86
  # a limit on memory, which turns physical KASLR off), over where the
  # kernel unpacks itself, past the end of this computer's memory.
  printf '%s\n' '00001000-0009ffff : System RAM' '00100000-6fffffff : System RAM' \
    '100000000-87fffffff : System RAM' >"$NOVA_PROC/iomem"
  for bad in 'memmap=4K$0x0' 'memmap=65536K$0x1000000' 'memmap=4K$0x880000000'; do
    firmware_list "$bad"
    run keep_bad_memory
    [[ $(said "$output") == *"its list is damaged."* ]] || { echo "$bad: $output"; false; }
    [ ! -s "$SCRATCH/calls" ]
  done

  firmware_list 'memmap=4K$0x65c5f4000'
  portable_mode
  run keep_bad_memory
  [ -z "$output" ]
  [ ! -e "$NOVA_TARGET/etc/nova/patches/ram" ]
}

@test "the end of the memory is the firmware's map's: a spot on the last page is carried" {
  local entry=$SCRATCH/sys/firmware/memmap/0
  # The firmware's map; the kernel's, with that page kept out of use by
  # memmap= on the stick's command line, no longer RAM there.
  mkdir -p "$entry"
  echo 0x100000000 >"$entry/start"
  echo 0x87fffffff >"$entry/end"
  echo 'System RAM' >"$entry/type"
  printf '%s\n' '100000000-87fffefff : System RAM' '87ffff000-87fffffff : Reserved' >"$NOVA_PROC/iomem"
  firmware_list 'memmap=4K$0x87ffff000'
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"This computer has 1 bad memory spot; Nova keeps it out of use"* ]]
}

@test "a list in a newer form than this installer reads is said, and left" {
  { printf '\x07\x00\x00\x00'; printf '%s\n' 'nova-bad-memory 2' 'bad 0x65c5f4000 4K'; } >"$VAR"
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Could not carry this computer's bad memory over: a newer Nova listed it."* ]]
  [ ! -s "$SCRATCH/calls" ]
}

@test "a patch the new system cannot make is a warning, and the install goes on" {
  firmware_list 'memmap=4K$0x65c5f4000'
  # No serial number to tell this computer from another.
  rm -r "$SCRATCH/sys/class/dmi"
  run keep_bad_memory
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Could not carry this computer's bad memory over; the log says why."* ]]
  [ ! -e "$NOVA_TARGET/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
}

@test "the boot loader step carries the list before it builds the entries" {
  firmware_list 'memmap=4K$0x65c5f4000'
  PORTABLE=0
  run install_bootloader
  [ "$status" -eq 0 ]
  [ "$(grep -n 'ram-restore' "$SCRATCH/calls" | cut -d: -f1)" -lt "$(grep -n 'arch-chroot .* limine-update$' "$SCRATCH/calls" | cut -d: -f1)" ]
  [ -e "$NOVA_TARGET/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
}
