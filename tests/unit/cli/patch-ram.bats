#!/usr/bin/env bats

# The memory patch's list of bad memory beyond the boot entries: taken out of
# use at once (the kernel's soft_offline_page, a file here that keeps what is
# written to it), kept in the firmware (a fake efivarfs) so that a reinstall
# finds it, its form named and its addresses held to nova patch ram's rules,
# and taken out of use at a start whose boot entry lacks it. Against a
# scratch /etc and /var/lib, with pkexec, limine-update, chattr, systemctl,
# udevadm and dd stubbed; tests/unit/cli/patch.bats has the patch itself.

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
  # efivarfs takes a write as the variable's whole new value, where a plain
  # file keeps what was past its end: written whole here, as there.
  stub dd "args=(); for a; do [[ \$a == conv=notrunc ]] || args+=(\"\$a\"); done; exec $(command -v dd) \"\${args[@]}\""
  export PATH="$SCRATCH/bin:$PATH"
  # Where the memory ends, as the firmware's map says: 0x880000000.
  memory_map 0x0 0x9efff 'System RAM' 0x100000 0x87fffffff 'System RAM'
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
# the value. firmware_list sets it, in the form Nova writes (its line first);
# firmware_value reads back the list under that line, which it checks.
firmware_list() { # line...
  { printf '\x07\x00\x00\x00'; printf '%s\n' "nova-bad-memory 1" "$@"; } >"$VAR"
}
# A list as the first Nova to keep one wrote it: no line for its form.
firmware_list_unformed() { # line...
  { printf '\x07\x00\x00\x00'; printf '%s\n' "$@"; } >"$VAR"
}
firmware_value() {
  [ "$(tail -c +5 "$VAR" | sed -n 1p)" = "nova-bad-memory 1" ] || { echo "no form line"; return 0; }
  tail -c +5 "$VAR" | sed 1d
}
firmware_attributes() { od -An -tx1 -N4 "$VAR" | tr -d ' \n'; }

# The firmware's map of the memory, as /sys/firmware/memmap has it: a folder
# an entry, its end the last byte's address.
memory_map() { # start end type...
  local n=0 entry
  while (($#)); do
    entry=$NOVA_SYS/firmware/memmap/$n
    mkdir -p "$entry"
    printf '%s\n' "$1" >"$entry/start"
    printf '%s\n' "$2" >"$entry/end"
    printf '%s\n' "$3" >"$entry/type"
    shift 3
    n=$((n + 1))
  done
}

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
  # In one write, into the variable as it is (efivarfs truncates none).
  grep -q "^dd if=.* of=$VAR bs=[0-9]* count=1 conv=notrunc" "$CALLS"
  grep -qx "chattr +i -- $VAR" "$CALLS"
  grep -qx limine-update "$CALLS"
}

@test "an address at the start of its page is that page, and no more; 0X counts as 0x" {
  run nova_patch ram 0x65c5f4000
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
  [ "$(offlined)" = 0x65c5f4000 ]
  [[ $output == *"Took the bad memory out of use now: 1 page (4 KiB)."* ]]
  run nova_patch ram 0X1D4E1A000-0X1D4E1AFFF
  [ "$status" -eq 0 ]
  grep -q 'memmap=4K$0x1d4e1a000' "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
}

@test "pages the kernel will not move are counted, and said in words" {
  # Every write to soft_offline_page past 4 KiB fails: 341 lines of 12 bytes
  # go in, the rest do not (here as a file too large: the kernel says busy,
  # or an I/O error, for a page it cannot move).
  partly() { bash -c 'trap "" XFSZ; ulimit -f 4; exec "$@"' _ "$REPO_ROOT/src/patch/bin/nova-patch" "$@"; }
  run partly ram 0x100000000-0x100155fff
  [ "$status" -eq 0 ]
  [[ $output == *"Took 341 of the 342 pages out of use now; the other one is out of use from the next start (the kernel said: File too large)."* ]]
  nova_patch remove ram
  run partly ram 0x100000000-0x100158fff
  [[ $output == *"Took 341 of the 345 pages out of use now; the other 4 are out of use from the next start (the kernel said: File too large)."* ]]

  # The kernel's own two.
  source "$REPO_ROOT/src/patch/bin/nova-patch-ram"
  [ "$(ram_unmovable 'nova-patch-apply: line 9: printf: write error: Device or resource busy')" = "the kernel could not move what it holds" ]
  [ "$(ram_unmovable 'nova-patch-apply: line 9: printf: write error: Input/output error')" = "the kernel holds it itself" ]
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

@test "a firmware that does not take the list is said, with why, for nova doctor too" {
  # A store that is full, as /dev/full is (its zeros read as a damaged list,
  # which is written over).
  ln -s /dev/full "$VAR"
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [[ $output == *"This computer's firmware did not take the list (its store is full), so a reinstall would lose it: nova patch export saves it."* ]]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/patch-ram-firmware")" = "its store is full" ]
  # Taken at last: the reason goes.
  rm "$VAR"
  run nova_patch ram 0x1d4e1a008
  [[ $output == *"The list is in this computer's firmware too"* ]]
  [ ! -e "$NOVA_ROOT/var/lib/nova/patch-ram-firmware" ]
}

@test "a reason for nova doctor that cannot be kept stops nothing: the variable is marked again" {
  ln -s /dev/full "$VAR"
  # Where the reason goes, something it cannot be written over.
  mkdir -p "$NOVA_ROOT/var/lib/nova/patch-ram-firmware"
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [[ $output == *"This computer's firmware did not take the list (its store is full)"* ]]
  [ "$(grep chattr "$CALLS")" = "chattr -i -- $VAR"$'\n'"chattr +i -- $VAR" ]
  # Nor one that cannot be removed, once it does take it.
  rm "$VAR"
  run nova_patch ram 0x1d4e1a008
  [ "$status" -eq 0 ]
  [[ $output == *"The list is in this computer's firmware too"* ]]
  grep -qx "chattr +i -- $VAR" "$CALLS"
}

@test "Ctrl+C, a TERM or a hangup while the variable is unmarked do not stop the write" {
  # dd signals nova-patch-apply, then writes: a Ctrl+C's INT to the whole
  # of the terminal's group of processes (nova patch's own, here: setsid
  # gives it a session and group, apart from the tests'), which bash heeds
  # only once what it waits on ends of it; a shutdown's TERM and a hangup's
  # HUP to the script itself, the outermost of its processes in that
  # session ($(...) runs dd from a copy of it, with the same command line).
  # Nothing outside the session is signalled: none found, no write.
  cat >"$SCRATCH/bin/dd" <<EOF
#!/bin/bash
echo "dd \$*" >>"$CALLS"
session=\$(ps -o sid= -p \$\$ | tr -d ' ')
[[ \$session != "$(ps -o sid= -p $$ | tr -d ' ')" ]] || { echo "not in a session of its own" >>"$CALLS"; exit 1; }
p=\$PPID script=''
while ((p > 1)) && [[ \$(ps -o sid= -p "\$p" | tr -d ' ') == "\$session" ]]; do
  [[ \$(tr '\\0' ' ' </proc/\$p/cmdline) != *nova-patch-apply* ]] || script=\$p
  p=\$(ps -o ppid= -p "\$p" | tr -d ' ')
done
[[ -n \$script ]] || { echo "signalled nothing" >>"$CALLS"; exit 1; }
group=\$(ps -o pgid= -p "\$script" | tr -d ' ')
[[ \$group == "\$session" ]] || { echo "not in the session's group" >>"$CALLS"; exit 1; }
echo "signalled \$script and group \$group" >>"$CALLS"
kill -INT -- "-\$group"; kill -TERM "\$script"; kill -HUP "\$script"
args=(); for a; do [[ \$a == conv=notrunc ]] || args+=("\$a"); done
exec $(command -v -p dd) "\${args[@]}"
EOF
  # INT heeded, as from a terminal: a run started in the background has it
  # ignored, which a script cannot undo.
  run env --default-signal=INT setsid -w "$REPO_ROOT/src/patch/bin/nova-patch" ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  grep -qE '^signalled [0-9]+ and group [0-9]+$' "$CALLS"
  [[ $output == *"The list is in this computer's firmware too, so a reinstall keeps it."* ]]
  [ "$(firmware_value)" = 'memmap=4K$0x65c5f4000' ]
  [ "$(grep chattr "$CALLS")" = "chattr +i -- $VAR" ]
  grep -qx limine-update "$CALLS"
}

@test "a terminal gone in the middle of the write stops nothing before the variable is marked again" {
  # What reads nova-patch-apply's output goes away while dd writes, so
  # whatever it says next finds no reader (SIGPIPE, or a failed write).
  cat >"$SCRATCH/bin/dd" <<EOF
#!/bin/bash
echo "dd \$*" >>"$CALLS"
reader=\$(<"$SCRATCH/reader")
kill "\$reader"
for _ in {1..100}; do kill -0 "\$reader" 2>/dev/null || break; sleep 0.05; done
args=(); for a; do [[ \$a == conv=notrunc ]] || args+=("\$a"); done
exec $(command -v -p dd) "\${args[@]}"
EOF
  # SIGPIPE as a terminal has it, whatever this run inherited.
  run env --default-signal=PIPE bash -c '"$1" ram-set 0x65c5f4e18 | { echo "$BASHPID" >"$2/reader"; exec cat >"$2/out"; }' _ "$NOVA_PATCH_APPLY" "$SCRATCH"
  grep -q '^dd ' "$CALLS"
  [ "$(firmware_value)" = 'memmap=4K$0x65c5f4000' ]
  [ "$(grep chattr "$CALLS")" = "chattr +i -- $VAR" ]
}

@test "more than the firmware's list holds is said, and not written" {
  local i
  firmware_list 'memmap=4K$0x65c5f4000'
  nova_patch ram 0x1d4e1a008
  # A patch that came from elsewhere with more of its own (an export, by hand).
  for ((i = 0; i < 16; i++)); do
    printf 'KERNEL_CMDLINE[default]+=" memmap=4K$0x%x"\n' $((0x200000000 + i * 0x400000))
  done >>"$NOVA_ROOT/etc/nova/patches/ram/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  run apply apply
  [ "$status" -eq 0 ]
  [[ $output == *"The list is more than this computer's firmware keeps (16 places, 64 MiB in all), so a reinstall would lose it: nova patch export saves it."* ]]
  [ "$(firmware_value)" = $'memmap=4K$0x1d4e1a000\nmemmap=4K$0x65c5f4000' ]
}

@test "a patch's spots the firmware's list cannot have are said and left out, and the rest saved" {
  nova_patch ram 0x65c5f4e18
  rm "$VAR"
  # As main's memory test kept one where the kernel unpacks itself, and a
  # spot past the end of the memory since a module came out.
  printf '%s\n' '00001000-0009ffff : System RAM' '00100000-6fffffff : System RAM' \
    '100000000-87fffffff : System RAM' >"$NOVA_PROC/iomem"
  printf 'KERNEL_CMDLINE[default]+=" memmap=4K$0x%x"\n' 0x2345000 0x900000000 \
    >>"$NOVA_ROOT/etc/nova/patches/ram/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  run apply apply
  [ "$status" -eq 0 ]
  [[ $output == *"Left out of this computer's firmware's list, so a reinstall would lose it: 0x2345000-0x2345fff, between 16 and 128 MiB, where the kernel unpacks itself at each start, which memmap= cannot keep it from."* ]]
  [[ $output == *"Left out of this computer's firmware's list, so a reinstall would lose it: 0x900000000-0x900000fff, past the end of this computer's memory, 0x880000000."* ]]
  [[ $output == *"The list is in this computer's firmware too, so a reinstall keeps it."* ]]
  [ "$(firmware_value)" = 'memmap=4K$0x65c5f4000' ]
  # Said once, not at every change.
  run apply apply
  [ "$status" -eq 0 ]
  [[ $output != *"Left out"* ]]
  run nova_patch ram 0x1d4e1a008
  [[ $output != *"Left out"* ]]
  [ "$(firmware_value)" = $'memmap=4K$0x1d4e1a000\nmemmap=4K$0x65c5f4000' ]
  # What was said goes with the patch, so a new one's is said again.
  [ -s "$NOVA_ROOT/var/lib/nova/patch-ram-left-out" ]
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/var/lib/nova/patch-ram-left-out" ]
  # Where that cannot be removed, it stops nothing.
  nova_patch ram 0x65c5f4e18
  mkdir "$NOVA_ROOT/var/lib/nova/patch-ram-left-out"
  : >"$NOVA_ROOT/var/lib/nova/patch-ram-left-out/x"
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [[ $output == *"Removed ram"* ]]
  [[ $output != *"rm: "* ]]
  [ ! -e "$VAR" ]
}

@test "the end of the memory is the firmware's map's, which memmap= leaves as it was" {
  # The firmware's map; the kernel's, with its last page kept out of use by
  # memmap=, no longer RAM there.
  memory_map 0x0 0x9efff 'System RAM' 0x9f000 0xfffff Reserved 0x100000 0x6fffffff 'System RAM' \
    0x70000000 0x7fffffff Reserved 0x100000000 0x87fffffff 'System RAM' 0x880000000 0x8ffffffff Reserved
  printf '%s\n' '00001000-0009ffff : System RAM' '00100000-6fffffff : System RAM' \
    '100000000-87fffefff : System RAM' '87ffff000-87fffffff : Reserved' >"$NOVA_PROC/iomem"
  firmware_list 'memmap=4K$0x87ffff000'
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x87ffff000"' ]
  # Past its last RAM, whatever else it maps there.
  run nova_patch ram 0x880000000
  [ "$status" -eq 1 ]
  [[ $output == *"'0x880000000' is past the end of this computer's memory, 0x880000000"* ]]
  # A map with no RAM past the first 1 MiB: the kernel's map is read.
  rm -r "$NOVA_SYS/firmware/memmap"
  memory_map 0x0 0x9efff 'System RAM'
  run nova_patch ram 0x87ffff000
  [ "$status" -eq 1 ]
  [[ $output == *"'0x87ffff000' is past the end of this computer's memory, 0x87ffff000"* ]]
}

@test "an end of the memory that cannot be told is said, once a run, and nothing past it is caught" {
  # No firmware's map to read, and the kernel's in 0s, as anyone but root reads it.
  rm -r "$NOVA_SYS/firmware/memmap"
  printf '%s\n' '00000000-00000000 : System RAM' >"$NOVA_PROC/iomem"
  local said="Could not tell where this computer's memory ends, so an address past the end is not caught."
  run nova_patch ram 0x900000000
  [ "$status" -eq 0 ]
  # Said before the address is taken out of use, and not again as the
  # firmware's list is written.
  [[ $output == *"$said"$'\n'"Took the bad memory out of use now"* ]]
  [ "$(grep -cF "$said" <<<"$output")" -eq 1 ]
  [ "$(firmware_value)" = 'memmap=4K$0x900000000' ]
  # Nothing to write: nothing to say.
  run apply apply
  [ "$status" -eq 0 ]
  [[ $output != *"Could not tell"* ]]
  # The list written into the firmware again, by apply alone: said there.
  rm "$VAR"
  run apply apply
  [ "$status" -eq 0 ]
  [ "$(grep -cF "$said" <<<"$output")" -eq 1 ]
  [ "$(firmware_value)" = 'memmap=4K$0x900000000' ]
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
  # As the first Nova to keep it wrote it: read all the same.
  firmware_list_unformed 'memmap=4K$0x65c5f4000'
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

@test "a list in the firmware is held to the rules nova patch ram holds an address to" {
  printf '%s\n' '00001000-0009ffff : System RAM' '00100000-6fffffff : System RAM' \
    '100000000-87fffffff : System RAM' >"$NOVA_PROC/iomem"
  # Each a list no Nova writes: at 0 (on x86 a limit on memory, which turns
  # physical KASLR off), over where the kernel unpacks itself, past the end
  # of the memory, a part of a page.
  for bad in 'memmap=4K$0x0' 'memmap=65536K$0x1000000' 'memmap=4K$0x880000000' 'memmap=2K$0x65c5f4000' 'memmap=4K$0x65c5f4800'; do
    : >"$OFFLINE"
    firmware_list "$bad"
    run apply ram-offline
    [ "$status" -eq 0 ]
    [ ! -s "$OFFLINE" ] || { echo "$bad was taken out of use"; false; }
    run apply ram-restore
    [ "$status" -eq 1 ]
    [[ $output == *"the list of bad memory in this computer's firmware is damaged"* ]]
  done
  # nova patch ram refuses the same.
  run nova_patch ram 0x1000000
  [ "$status" -eq 1 ]
  [[ $output == *"'0x1000000' is between 16 and 128 MiB, where the kernel unpacks itself at each start"* ]]
  run nova_patch ram 0x7ffffff
  [ "$status" -eq 1 ]
  run nova_patch ram 0x8000000
  [ "$status" -eq 0 ]
}

@test "a list in a newer form is a newer Nova's: read by none older, and left as it is" {
  local form
  # Any first line that begins nova-bad-memory but is not this form's.
  for form in 'nova-bad-memory 2' 'nova-bad-memory 2 checksum=ab12' 'nova-bad-memory 2.1' \
    'nova-bad-memory 10000' 'nova-bad-memory' 'nova-bad-memory 1 checksum=ab12'; do
    { printf '\x07\x00\x00\x00'; printf '%s\n' "$form" 'bad 0x65c5f4000 4K'; } >"$VAR"
    cp "$VAR" "$SCRATCH/newer"
    run nova_patch ram 0x1d4e1a008
    [ "$status" -eq 0 ]
    [[ $output == *"This computer's firmware lists bad memory in a newer form than this Nova reads, so it is left as it is: nova update brings the newer Nova."* ]] ||
      { echo "$form: $output"; false; }
    cmp "$VAR" "$SCRATCH/newer"
    [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x1d4e1a000"' ]
    run apply ram-restore
    [ "$status" -eq 1 ]
    [[ $output == *"in a newer form than this Nova reads, so none is carried over"* ]]
    cmp "$VAR" "$SCRATCH/newer"
  done
}

@test "a list longer than a Nova writes is damaged, not cut short and read" {
  # The list, then 4092 bytes of blank lines, then a line no Nova writes.
  { printf '\x07\x00\x00\x00'; printf '%s\n' 'nova-bad-memory 1' 'memmap=4K$0x65c5f4000'; printf '%4092s' '' | tr ' ' '\n'; echo 'memmap=4K$0x0'; } >"$VAR"
  run apply ram-restore
  [ "$status" -eq 1 ]
  [[ $output == *"the list of bad memory in this computer's firmware is damaged"* ]]
  # At 4092 bytes, it is read.
  { printf '\x07\x00\x00\x00'; printf '%s\n' 'nova-bad-memory 1' 'memmap=4K$0x65c5f4000'; printf '%4052s' '' | tr ' ' '\n'; } >"$VAR"
  [ "$(($(stat -c %s "$VAR") - 4))" -eq 4092 ]
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
}

@test "addresses are read as ASCII, whatever the locale's digits" {
  local locale six=$'\xef\xbc\x96' # a fullwidth 6, in UTF-8
  # A locale in which bash's [0-9a-f] takes it too.
  locale=$(locale -a 2>/dev/null | grep -ixE 'en_US\.utf-?8' | head -n 1) || true
  [[ -n $locale ]] && LC_ALL=$locale bash -c '[[ $1 =~ ^[0-9a-f]$ ]]' _ "$six" ||
    skip "no locale here whose [0-9a-f] takes other digits"
  firmware_list "memmap=4K\$0x65c5f${six}000"
  LC_ALL=$locale run apply ram-restore
  [ "$status" -eq 1 ]
  # Not read as hex at all: no error of bash's arithmetic first.
  [ "$output" = "nova-patch-apply: the list of bad memory in this computer's firmware is damaged, so none is carried over" ]
  LC_ALL=$locale run nova_patch ram "0x65c5f${six}e18"
  [ "$status" -eq 1 ]
  [[ $output == *"is not a memory address"* ]]
  # A patch's boot command line file with one (by hand): not an option the
  # kernel takes, so not a spot, and nothing stops.
  nova_patch ram 0x65c5f4e18
  echo "KERNEL_CMDLINE[default]+=\" memmap=4K\$0x1d4e1a${six}000\"" \
    >>"$NOVA_ROOT/etc/nova/patches/ram/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  rm "$VAR"
  LC_ALL=$locale run apply apply
  [ "$status" -eq 0 ]
  [ "$(firmware_value)" = 'memmap=4K$0x65c5f4000' ]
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

@test "what the memory test finds where the kernel unpacks itself is said, and not kept" {
  nova_patch ram test
  echo 'root=PARTUUID=x rw quiet memtest=4' >"$NOVA_PROC/cmdline"
  printf 'MemTotal:       32555792 kB\nEarlyMemtestBad:       1 kB\n' >"$NOVA_PROC/meminfo"
  printf '%s\n' 'early_memtest: # of tests: 4' \
    '  0000000000000000 bad mem addr 0x0000000002345608 - 0x0000000002345610 reserved' \
    '  0000000000000000 bad mem addr 0x00000001d4e1c008 - 0x00000001d4e1c010 reserved' >"$SCRATCH/kernel.log"
  NOVA_KERNEL_LOG=$SCRATCH/kernel.log run apply ram-finish
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x1d4e1c000"' ]
  [ "$(ram_description)" = "Keeps 1 bad spot in memory (4 KiB) out of use; the memory test of $(date +%F) found 2, 1 of them between 16 and 128 MiB, where the kernel unpacks itself, which no memmap= keeps it from" ]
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

@test "nova patch remove ram takes the list out with no patch left, or a damaged one" {
  # A system that lost the patch: the list alone.
  firmware_list 'memmap=4K$0x65c5f4000'
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [ ! -e "$VAR" ]
  [[ $output == *"Removed the list of bad memory from this computer's firmware"* ]]
  [[ $output != *"Removed ram"* ]]
  # Neither: there is nothing to remove.
  run nova_patch remove ram
  [ "$status" -eq 1 ]
  [[ $output == *"there is no patch named ram"* ]]

  # A damaged patch: both go.
  nova_patch ram 0x65c5f4e18
  echo 'description=' >"$NOVA_ROOT/etc/nova/patches/ram/patch"
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [[ $output == *"Removed ram"* ]]
  [ ! -e "$VAR" ]
}

@test "nova patch remove ram leaves a list in a newer form, and says how to clear it" {
  local form
  for form in 'nova-bad-memory 2' 'nova-bad-memory 2 checksum=ab12' 'nova-bad-memory'; do
    { printf '\x07\x00\x00\x00'; printf '%s\n' "$form" 'bad 0x65c5f4000 4K'; } >"$VAR"
    cp "$VAR" "$SCRATCH/newer"
    # The list alone: nothing Nova removes.
    run nova_patch remove ram
    [ "$status" -eq 1 ]
    [[ $output == *"the list of bad memory in this computer's firmware is in a newer form than this Nova reads, so it is left as it is; to clear it anyway:"$'\n'"  sudo chattr -i /sys/firmware/efi/efivars/NovaBadMemory-$GUID"$'\n'"  sudo rm /sys/firmware/efi/efivars/NovaBadMemory-$GUID"* ]] ||
      { echo "$form: $output"; false; }
    cmp "$VAR" "$SCRATCH/newer"
    # With the patch: the patch goes, the list stays.
    nova_patch ram 0x1d4e1a008
    run nova_patch remove ram
    [ "$status" -eq 0 ]
    [[ $output == *"Removed ram"* ]]
    [[ $output == *"The list of bad memory in this computer's firmware is in a newer form than this Nova reads, so it is left as it is; to clear it anyway:"* ]]
    cmp "$VAR" "$SCRATCH/newer"
  done
  fails grep -q 'chattr -i' "$CALLS"
  # A damaged list in this form goes.
  firmware_list 'memmap=4K$0x65c5f4000' 'quiet'
  run nova_patch remove ram
  [ "$status" -eq 0 ]
  [ ! -e "$VAR" ]
}

@test "a list that is there but cannot be read is left as it is" {
  # A read that fails, as an I/O error from the firmware would.
  mkdir "$VAR"
  run nova_patch ram 0x65c5f4e18
  [ "$status" -eq 0 ]
  [[ $output == *"Could not read the list of bad memory in this computer's firmware, so it is left as it is."* ]]
  [ -d "$VAR" ]
  fails grep -qE '^(dd|chattr) ' "$CALLS"
  run apply ram-restore
  [ "$status" -eq 1 ]
  [[ $output == *"could not be read, so none is carried over"* ]]
}

@test "a NUL in the list ends a line, as a newline does" {
  # One after the list, as a C string ends: read.
  { printf '\x07\x00\x00\x00'; printf 'nova-bad-memory 1\nmemmap=4K$0x65c5f4000\n\0'; } >"$VAR"
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=4K$0x65c5f4000"' ]
  # One inside a line: no line Nova writes.
  { printf '\x07\x00\x00\x00'; printf 'nova-bad-memory 1\nmemmap=4K\0$0x1d4e1a000\n'; } >"$VAR"
  run apply ram-restore
  [ "$status" -eq 1 ]
  [[ $output == *"the list of bad memory in this computer's firmware is damaged"* ]]
}

@test "a list the firmware will not let go of keeps its mark against a stray rm" {
  (($(id -u))) || skip "root removes it whatever the folder's mode"
  firmware_list 'memmap=4K$0x65c5f4000'
  chmod a-w "$NOVA_SYS/firmware/efi/efivars"
  run apply remove ram
  chmod u+w "$NOVA_SYS/firmware/efi/efivars"
  [ "$status" -eq 0 ]
  [[ $output == *"Could not remove the list of bad memory from this computer's firmware: a reinstall brings the memory patch back"* ]]
  [ -e "$VAR" ]
  [ "$(grep chattr "$CALLS")" = "chattr -i -- $VAR"$'\n'"chattr +i -- $VAR" ]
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

  # Spots close together the patch joins: the firmware keeps its list as it is.
  rm -rf "$NOVA_ROOT/etc/nova" "$NOVA_ROOT/etc/limine-entry-tool.d/85-nova-patch-ram.conf"
  firmware_list 'memmap=4K$0x1d4e1a000' 'memmap=4K$0x1d4e1c000'
  cp "$VAR" "$SCRATCH/listed"
  : >"$CALLS"
  run apply ram-restore
  [ "$status" -eq 0 ]
  [ "$(ram_conf)" = 'KERNEL_CMDLINE[default]+=" memmap=12K$0x1d4e1a000"' ]
  cmp "$VAR" "$SCRATCH/listed"
  fails grep -qE '^(dd|chattr) ' "$CALLS"
  [[ $output != *firmware* ]]
}

# The variable's name is in places that cannot share it: they have to agree,
# or the start's unit would look for another.
@test "the firmware variable has one name everywhere" {
  local name=NovaBadMemory-$GUID place
  for place in src/patch/bin/nova-patch-ram \
    src/patch/systemd/nova-patch-ram-offline.service docs/patches.md; do
    grep -q "$name" "$REPO_ROOT/$place" || { echo "$place does not name $name"; false; }
  done
  [ -z "$(grep -rhoE 'NovaBadMemory-[0-9a-f-]+' "$REPO_ROOT/src" "$REPO_ROOT/installer" "$REPO_ROOT/docs" | grep -vx "$name")" ]
}
