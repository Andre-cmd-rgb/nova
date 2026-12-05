#!/usr/bin/env bats

# nova patch and its root half, against a scratch /etc and /var/lib, a fake
# /sys (this computer's serial numbers) and /proc (the command line and the
# memory test's total), with pkexec, limine-update, systemctl and udevadm
# stubbed.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root NOVA_SYS=$SCRATCH/sys NOVA_PROC=$SCRATCH/proc CALLS=$SCRATCH/calls
  export NOVA_PATCH_APPLY=$REPO_ROOT/src/patch/bin/nova-patch-apply
  mkdir -p "$SCRATCH/bin" "$NOVA_ROOT/etc/limine-entry-tool.d" "$NOVA_PROC"
  write_file "$NOVA_SYS/class/dmi/id/product_uuid" $'4c4c4544-0051-3010-8052-b4c04f4e4d32\n'
  write_file "$NOVA_SYS/class/dmi/id/product_serial" $'PF3XYZ12\n'
  : >"$CALLS"
  printf '#!/bin/bash\nexec "$@"\n' >"$SCRATCH/bin/pkexec"
  chmod +x "$SCRATCH/bin/pkexec"
  stub limine-update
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

this_machine() { printf '%s' '4c4c4544-0051-3010-8052-b4c04f4e4d32/PF3XYZ12///' | sha256sum | cut -c1-16; }

# A patch folder of one file: make <folder> <machine> <path under etc> [content]
make_patch() {
  write_file "$1/patch" "description=Fixes ${1##*/}
machine=$2
"
  write_file "$1/etc/$3" "${4:-options btusb enable_autosuspend=0}"
}

etc() { cat "$NOVA_ROOT/etc/$1"; }

@test "a patch made by hand goes into /etc, for this computer, and its boot entries are rebuilt" {
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 0 ]
  [[ $output == *"Added bluetooth: Fixes bluetooth"* ]]
  [[ $output == *"+ /etc/modprobe.d/90-nova-patch-bluetooth.conf"* ]]
  [ "$(etc modprobe.d/90-nova-patch-bluetooth.conf)" = "options btusb enable_autosuspend=0" ]
  grep -qx "machine=$(this_machine)" "$NOVA_ROOT/etc/nova/patches/bluetooth/patch"
  [ "$(cat "$NOVA_ROOT/var/lib/nova/patch-files")" = "modprobe.d/90-nova-patch-bluetooth.conf" ]
  grep -qx 'limine-update' "$CALLS"
  [ -z "$(find "$NOVA_ROOT/etc/nova/patches" -name '.add.*')" ]
  run nova_patch
  [ "$output" = "$(printf 'bluetooth, on\n    Fixes bluetooth')" ]
}

@test "a patch holds only files, each named after it" {
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/btusb.conf
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 1 ]
  [[ $output == *"etc/modprobe.d/btusb.conf: each file's name holds nova-patch-bluetooth"* ]]

  make_patch "$SCRATCH/link/sudo" this sudoers.d/nova-patch-sudo-x
  ln -s /etc/shadow "$SCRATCH/link/sudo/etc/sudoers.d/nova-patch-sudo"
  run nova_patch add "$SCRATCH/link/sudo"
  [ "$status" -eq 1 ]
  [[ $output == *"a link or a device"* ]]

  make_patch "$SCRATCH/odd/Odd" this modprobe.d/nova-patch-Odd.conf
  run nova_patch add "$SCRATCH/odd/Odd"
  [ "$status" -eq 1 ]

  [ -z "$(ls -A "$NOVA_ROOT/etc/nova/patches")" ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d" ]
  [ ! -s "$CALLS" ]
}

# The review of 2026-12-05: add looked for README.md with -e and copied it
# with cp -P, which opened a FIFO there and waited for a writer for good, as
# root, holding the patch lock; cp -RP opened one under etc swapped in after
# it looked. nova patch hands the root half a copy of its own, in a folder of
# the account's in /tmp, and the root half copies a file at a time, without
# waiting for anything (copy_file).
@test "a patch's notes or files that are no files, or are swapped for a FIFO as root copies them, are refused at once" {
  local kind
  make_patch "$SCRATCH/mine/demo" this modprobe.d/nova-patch-demo.conf
  mkfifo "$SCRATCH/mine/demo/README.md"
  stub pkexec 'exec "$@"'
  run timeout 10 "$REPO_ROOT/src/patch/bin/nova-patch" add "$SCRATCH/mine/demo"
  [ "$status" -eq 1 ]
  [[ $output == *"its patch file and notes must be files, not links"* ]]
  # What the root half was given: a copy in a folder of the account's in
  # /tmp, gone once it ends.
  [[ $(sed -n 's/^pkexec //p' "$CALLS") == "$NOVA_PATCH_APPLY add /tmp/nova-patch."*/0/demo ]]
  [ ! -e "$(sed -n 's/^pkexec [^ ]* add //p' "$CALLS")" ]
  # The root half given the folder itself: the same, and for a FIFO under etc.
  run timeout 10 "$NOVA_PATCH_APPLY" add "$SCRATCH/mine/demo"
  [ "$status" -eq 1 ]
  [[ $output == *"its patch file and notes must be files, not links"* ]]
  rm "$SCRATCH/mine/demo/README.md"
  mkfifo "$SCRATCH/mine/demo/etc/modprobe.d/nova-patch-demo-2.conf"
  run timeout 10 "$NOVA_PATCH_APPLY" add "$SCRATCH/mine/demo"
  [ "$status" -eq 1 ]
  [[ $output == *"a link or a device"* ]]
  [ -z "$(ls -A "$NOVA_ROOT/etc/nova/patches")" ]
  # Swapped for a FIFO after the root half looked, as dd opens it: nothing
  # waits, and a patch file with nothing in it is no patch.
  for kind in patch README.md etc/modprobe.d/nova-patch-demo.conf; do
    rm -rf "$SCRATCH/mine/demo"
    make_patch "$SCRATCH/mine/demo" this modprobe.d/nova-patch-demo.conf
    write_file "$SCRATCH/mine/demo/README.md" "Why."
    stub dd "if [[ \$* == *if=$SCRATCH/mine/demo/$kind\\ * ]]; then /usr/bin/rm -f -- '$SCRATCH/mine/demo/$kind'; /usr/bin/mkfifo -- '$SCRATCH/mine/demo/$kind'; fi
exec /usr/bin/dd \"\$@\""
    run timeout 10 "$NOVA_PATCH_APPLY" add "$SCRATCH/mine/demo"
    [ "$status" -ne 124 ]
    if [[ $kind == patch ]]; then
      [ "$status" -eq 1 ]
      [[ $output == *"its patch file needs a description= line"* ]]
    else
      [ "$status" -eq 0 ]
    fi
    [ -z "$(find "$NOVA_ROOT/etc/nova/patches" -name '.add.*')" ]
  done
  rm "$SCRATCH/bin/dd"
  [ ! -s "$NOVA_ROOT/etc/nova/patches/demo/etc/modprobe.d/nova-patch-demo.conf" ]
  # Nothing holds the patch lock.
  run timeout 10 "$NOVA_PATCH_APPLY" apply
  [ "$status" -eq 0 ]
}

# review189: root's copy a file at a time held the notes to 64 KiB, as it
# does a patch's other files, where nova patch took notes of any size
# before; an export from then, with a kernel log pasted into its notes,
# would no longer add. Notes may hold 1 MiB; the patch file and the files
# for /etc stay at 64 KiB.
@test "a patch's notes may hold 1 MiB, its patch file and each of its files 64 KiB" {
  local demo=$SCRATCH/mine/demo
  make_patch "$demo" this modprobe.d/nova-patch-demo.conf
  head -c $((300 * 1024)) /dev/zero | tr '\0' 'x' >"$demo/README.md"
  run nova_patch add "$demo"
  [ "$status" -eq 0 ]
  cmp "$demo/README.md" "$NOVA_ROOT/etc/nova/patches/demo/README.md"
  head -c $((1024 * 1024)) /dev/zero | tr '\0' 'x' >"$demo/README.md"
  run apply add "$demo"
  [ "$status" -eq 0 ]
  cmp "$demo/README.md" "$NOVA_ROOT/etc/nova/patches/demo/README.md"
  # A byte more: refused, and the patch added before stays as it was.
  echo >>"$demo/README.md"
  run apply add "$demo"
  [ "$status" -eq 1 ]
  [[ $output == *"its notes (README.md) are over 1 MiB"* ]]
  [ "$(stat -c %s "$NOVA_ROOT/etc/nova/patches/demo/README.md")" -eq $((1024 * 1024)) ]
  write_file "$demo/README.md" "Why."
  head -c 65536 /dev/zero | tr '\0' '#' >>"$demo/patch"
  run apply add "$demo"
  [ "$status" -eq 1 ]
  [[ $output == *"its patch file is over 64 KiB"* ]]
  make_patch "$demo" this modprobe.d/nova-patch-demo.conf
  head -c 65537 /dev/zero | tr '\0' '#' >"$demo/etc/modprobe.d/nova-patch-demo.conf"
  run apply add "$demo"
  [ "$status" -eq 1 ]
  [[ $output == *"etc/modprobe.d/nova-patch-demo.conf is over 64 KiB"* ]]
  [ -z "$(find "$NOVA_ROOT/etc/nova/patches" -name '.add.*')" ]
}

@test "a patch for another computer is kept, but off" {
  make_patch "$SCRATCH/mine/bluetooth" 0123456789abcdef modprobe.d/90-nova-patch-bluetooth.conf
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-bluetooth.conf" ]
  run nova_patch
  [ "${lines[0]}" = "bluetooth, off: it was made for another computer" ]
}

@test "a patch never replaces a file it did not put there, nor another patch's" {
  write_file "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-bluetooth.conf" "mine"
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 0 ]
  [ "$(etc modprobe.d/90-nova-patch-bluetooth.conf)" = "mine" ]
  run nova_patch
  [ "${lines[0]}" = "bluetooth, off: /etc/modprobe.d/90-nova-patch-bluetooth.conf is there already, and not from a patch" ]

  make_patch "$SCRATCH/mine/bt" this modprobe.d/91-nova-patch-bt-wake.conf one
  make_patch "$SCRATCH/mine/bt-wake" any modprobe.d/91-nova-patch-bt-wake.conf two
  run nova_patch add "$SCRATCH/mine/bt" "$SCRATCH/mine/bt-wake"
  [ "$(etc modprobe.d/91-nova-patch-bt-wake.conf)" = "one" ]
  run nova_patch
  [[ $output == *"bt-wake, off: /etc/modprobe.d/91-nova-patch-bt-wake.conf is patch bt's too"* ]]
}

@test "removing a patch takes what it put in /etc out" {
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  make_patch "$SCRATCH/mine/wake" this udev/rules.d/90-nova-patch-wake.rules 'ACTION=="add"'
  nova_patch add "$SCRATCH/mine/bluetooth" "$SCRATCH/mine/wake"
  : >"$CALLS"
  run nova_patch remove bluetooth
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-bluetooth.conf" ]
  [ -e "$NOVA_ROOT/etc/udev/rules.d/90-nova-patch-wake.rules" ]
  [ ! -e "$NOVA_ROOT/etc/nova/patches/bluetooth" ]
  [ "$(cat "$CALLS")" = "limine-update" ]
  run nova_patch remove nothing
  [ "$status" -eq 1 ]
}

@test "applying again changes nothing, and rebuilds nothing, when nothing changed" {
  make_patch "$SCRATCH/mine/wake" this udev/rules.d/90-nova-patch-wake.rules 'ACTION=="add"'
  nova_patch add "$SCRATCH/mine/wake"
  grep -qx 'udevadm control --reload' "$CALLS"
  : >"$CALLS"
  run nova_patch apply
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$CALLS" ]
  printf 'ACTION=="change"' >"$NOVA_ROOT/etc/nova/patches/wake/etc/udev/rules.d/90-nova-patch-wake.rules"
  run nova_patch apply
  [ "$(etc udev/rules.d/90-nova-patch-wake.rules)" = 'ACTION=="change"' ]
}

@test "export, then add the zip, brings the same patches back" {
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  make_patch "$SCRATCH/mine/wake" any udev/rules.d/90-nova-patch-wake.rules 'ACTION=="add"'
  write_file "$SCRATCH/mine/wake/README.md" "Why it wakes."
  nova_patch add "$SCRATCH/mine/bluetooth" "$SCRATCH/mine/wake"
  run nova_patch export "$SCRATCH/patches.zip"
  [ "$status" -eq 0 ]
  [[ $output == "Exported bluetooth wake to $SCRATCH/patches.zip."* ]]
  nova_patch remove bluetooth wake
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-bluetooth.conf" ]

  run nova_patch add "$SCRATCH/patches.zip"
  [ "$status" -eq 0 ]
  [ "$(etc modprobe.d/90-nova-patch-bluetooth.conf)" = "options btusb enable_autosuspend=0" ]
  [ "$(etc udev/rules.d/90-nova-patch-wake.rules)" = 'ACTION=="add"' ]
  [ "$(cat "$NOVA_ROOT/etc/nova/patches/wake/README.md")" = "Why it wakes." ]
  grep -qx "machine=$(this_machine)" "$NOVA_ROOT/etc/nova/patches/bluetooth/patch"
  grep -qx "machine=any" "$NOVA_ROOT/etc/nova/patches/wake/patch"
}

@test "a portable Nova takes no patches, and gives back those it had" {
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  nova_patch add "$SCRATCH/mine/bluetooth"
  write_file "$NOVA_ROOT/etc/nova/portable"
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 1 ]
  run nova_patch apply
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-bluetooth.conf" ]
  run nova_patch ram test
  [ "$status" -eq 1 ]
}

@test "no patches: says how to make one" {
  run nova_patch
  [ "$status" -eq 0 ]
  [[ $output == "No patches on this computer."* ]]
}

# The memory patch.

ram_conf() { cat "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"; }
ram_description() { sed -n 's/^description=//p' "$NOVA_ROOT/etc/nova/patches/ram/patch"; }

# A start with the memory test on its command line, which kept <KiB> and
# logged the lines given.
tested_start() { # <KiB> [log line...]
  echo 'root=PARTUUID=x rw quiet memtest=4' >"$NOVA_PROC/cmdline"
  printf 'MemTotal:       32555792 kB\nEarlyMemtestBad:   %5s kB\n' "$1" >"$NOVA_PROC/meminfo"
  {
    echo 'early_memtest: # of tests: 4'
    echo '  0x0000000000100000 - 0x0000000001000000 pattern aaaaaaaaaaaaaaaa'
    printf '%s\n' "${@:2}"
  } >"$SCRATCH/kernel.log"
  export NOVA_KERNEL_LOG=$SCRATCH/kernel.log
}

@test "nova patch ram test puts the memory test on the next start's command line" {
  run nova_patch ram test
  [ "$status" -eq 0 ]
  grep -qx 'KERNEL_CMDLINE\[default\]+=" memtest=4"' "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram-test.conf"
  grep -qx 'limine-update' "$CALLS"
  [ "$(ram_description)" = "Tests the memory at the next start" ]
  [ -s "$NOVA_ROOT/etc/nova/patches/ram/README.md" ]
}

@test "the start that runs the test keeps the bad spots it found out of use, a page each" {
  nova_patch ram test
  tested_start 1 \
    '  0000000000000000 bad mem addr 0x00000001d4e1a008 - 0x00000001d4e1a010 reserved' \
    '  5555555555555555 bad mem addr 0x00000001d4e1a008 - 0x00000001d4e1a010 reserved' \
    '  0000000000000000 bad mem addr 0x0000000412345678 - 0x0000000412345680 reserved'
  : >"$CALLS"
  run apply ram-finish
  [ "$status" -eq 0 ]
  [ "$(ram_conf | grep -v '^#')" = "$(printf '%s\n' 'KERNEL_CMDLINE[default]+=" memmap=4K$0x1d4e1a000"' 'KERNEL_CMDLINE[default]+=" memmap=4K$0x412345000"')" ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram-test.conf" ]
  [ "$(ram_description)" = "Keeps 2 bad spots in memory (8 KiB) out of use; the memory test of $(date +%F) found 2" ]
  [ "$(cat "$CALLS")" = "limine-update" ]
}

@test "a test again keeps the spots found before, and joins those close together" {
  nova_patch ram 0x1d4e1a008
  nova_patch ram test
  tested_start 1 '  0000000000000000 bad mem addr 0x00000001d4e9a008 - 0x00000001d4e9a010 reserved'
  run apply ram-finish
  [ "$status" -eq 0 ]
  [ "$(ram_conf | grep -v '^#')" = 'KERNEL_CMDLINE[default]+=" memmap=516K$0x1d4e1a000"' ]
  [ "$(ram_description)" = "Keeps 1 bad spot in memory (516 KiB) out of use; the memory test of $(date +%F) found 1" ]
}

@test "a test that found nothing says so, and keeps nothing out of use" {
  nova_patch ram test
  tested_start 0
  run apply ram-finish
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram-test.conf" ]
  [ "$(ram_description)" = "The memory test of $(date +%F) found nothing bad" ]
}

@test "a start without the test on its command line leaves it for the next" {
  nova_patch ram test
  tested_start 1 '  0000000000000000 bad mem addr 0x00000001d4e1a008 - 0x00000001d4e1a010 reserved'
  echo 'root=PARTUUID=x rw quiet' >"$NOVA_PROC/cmdline"
  run apply ram-finish
  [ "$status" -eq 0 ]
  [ -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram-test.conf" ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
}

@test "bad spots the kernel's log lost, or too many, are not guessed at" {
  nova_patch ram test
  tested_start 8 '  0000000000000000 bad mem addr 0x00000001d4e1a008 - 0x00000001d4e1a010 reserved'
  run apply ram-finish
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
  [[ $(ram_description) == *"found more bad memory than the kernel's log could hold (8 KiB)"* ]]

  nova_patch ram test
  local i lines=()
  for ((i = 0; i < 17; i++)); do
    lines+=("$(printf '  0000000000000000 bad mem addr 0x%016x - 0x%016x reserved' $((0x100000000 + i * 0x400000)) $((0x100000000 + i * 0x400000 + 1024)))")
  done
  tested_start 17 "${lines[@]}"
  run apply ram-finish
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
  [[ $(ram_description) == *"found bad memory in 17 places: too many to keep out of use"* ]]
}

@test "a kernel that cannot test memory says so" {
  nova_patch ram test
  tested_start 0
  printf 'MemTotal:       32555792 kB\n' >"$NOVA_PROC/meminfo"
  run apply ram-finish
  [ "$(ram_description)" = "The memory test of $(date +%F) did not run: this kernel cannot test memory" ]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram-test.conf" ]
}

@test "nova patch ram <address> keeps the pages at those addresses out of use" {
  run nova_patch ram 0x1d4e1a008 1d4e1b000-1d4e1bfff
  [ "$status" -eq 0 ]
  [ "$(ram_conf | grep -v '^#')" = 'KERNEL_CMDLINE[default]+=" memmap=8K$0x1d4e1a000"' ]
  [ "$(ram_description)" = "Keeps 1 bad spot in memory (8 KiB) out of use" ]
  run nova_patch ram 0xZZ
  [ "$status" -eq 1 ]
  [[ $output == *"'0xZZ' is not a memory address"* ]]
  run nova_patch ram 0x2000-0x1000
  [ "$status" -eq 1 ]
}

@test "an address the computer's memory does not have is refused" {
  printf '%s\n' '00001000-0009ffff : System RAM' '00100000-6fffffff : System RAM' \
    '  01000000-02ffffff : Kernel code' 'e0000000-efffffff : PCI MMCONFIG' \
    '100000000-87fffffff : System RAM' >"$NOVA_PROC/iomem"
  run nova_patch ram 0
  [ "$status" -eq 1 ]
  [[ $output == *"'0' is in the first 1 MiB"* ]]
  run nova_patch ram 0xfffffffff000
  [ "$status" -eq 1 ]
  [[ $output == *"past the end of this computer's memory, 0x880000000"* ]]
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
  run nova_patch ram 0x87ffff008
  [ "$status" -eq 0 ]
  [ "$(ram_conf | grep -v '^#')" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x87ffff000"' ]
}

@test "a patch that stops halfway is taken up again, and its files are still its own" {
  make_patch "$SCRATCH/mine/wifi" this modprobe.d/90-nova-patch-wifi.conf one
  write_file "$SCRATCH/mine/wifi/etc/udev/rules.d/90-nova-patch-wifi.rules" two
  # The first file goes into /etc, the second does not: the disk is full, say.
  printf '%s\n' '#!/bin/bash' 'echo x >>"$CALLS.install"' \
    '[[ $* != */etc/* || -e $CALLS.fixed ]] || (($(wc -l <"$CALLS.install") != 2)) || exit 1' \
    'exec /usr/bin/install "$@"' >"$SCRATCH/bin/install"
  chmod +x "$SCRATCH/bin/install"
  : >"$CALLS.install"
  run apply add "$SCRATCH/mine/wifi"
  [ "$status" -ne 0 ]
  [ "$(find "$NOVA_ROOT/etc/modprobe.d" "$NOVA_ROOT/etc/udev" -type f 2>/dev/null | wc -l)" -eq 1 ]
  : >"$CALLS.fixed"
  run apply apply
  [ "$status" -eq 0 ]
  [ "$(etc modprobe.d/90-nova-patch-wifi.conf)" = one ]
  [ "$(etc udev/rules.d/90-nova-patch-wifi.rules)" = two ]
  run nova_patch
  [[ ${lines[0]} == "wifi, on"* ]]
  run nova_patch remove wifi
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/90-nova-patch-wifi.conf" ]
  [ ! -e "$NOVA_ROOT/etc/udev/rules.d/90-nova-patch-wifi.rules" ]
}

@test "the memory patch is this computer's only" {
  nova_patch ram 0x1d4e1a008
  write_file "$NOVA_SYS/class/dmi/id/product_uuid" 'another'
  run apply apply
  [ ! -e "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf" ]
  run nova_patch ram test
  [ "$status" -eq 1 ]
  [[ $output == *"the ram patch here is another computer's"* ]]
}

@test "the memory test is not offered where Limine does not start the computer" {
  rm -r "$NOVA_ROOT/etc/limine-entry-tool.d"
  run nova_patch ram test
  [ "$status" -eq 1 ]
  [[ $output == *"needs Limine's boot entries"* ]]
}

@test "serial numbers left as their maker shipped them tell no computer from another" {
  write_file "$NOVA_SYS/class/dmi/id/product_uuid" $'00000000-0000-0000-0000-000000000000\n'
  write_file "$NOVA_SYS/class/dmi/id/product_serial" $'To Be Filled By O.E.M.\n'
  write_file "$NOVA_SYS/class/dmi/id/board_serial" $'Default string\n'
  make_patch "$SCRATCH/mine/bluetooth" this modprobe.d/90-nova-patch-bluetooth.conf
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 1 ]
  [[ $output == *"cannot tell this computer from another"* ]]
  # One real serial among them is enough.
  write_file "$NOVA_SYS/class/dmi/id/board_serial" $'L1HF1234567\n'
  run nova_patch add "$SCRATCH/mine/bluetooth"
  [ "$status" -eq 0 ]
}
