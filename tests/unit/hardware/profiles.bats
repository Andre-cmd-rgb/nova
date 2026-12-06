#!/usr/bin/env bats

# The hardware profiles tree (data/hardware/profiles; docs/hardware/README.md):
# how nova-hw-detect walks it and the owner's own (/etc/nova/hardware), what
# each folder of a profile adds (etc/, packages, hyprland.lua), and Nova's own
# profiles as they ship.

bats_require_minimum_version 1.5.0
load ../test_helper

detect="$REPO_ROOT/data/hardware/bin/nova-hw-detect"
apply="$REPO_ROOT/data/hardware/bin/nova-hw-apply"
packages="$REPO_ROOT/data/hardware/bin/nova-hw-packages"

setup() {
  setup_scratch
  export NOVA_HARDWARE="$SCRATCH/hardware" NOVA_HARDWARE_LOCAL="$SCRATCH/mine"
  export NOVA_DMI_PATH="$SCRATCH/dmi" NOVA_ROOT="$SCRATCH/root"
  mkdir -p "$NOVA_HARDWARE/profiles" "$NOVA_DMI_PATH" "$NOVA_ROOT"
}

teardown() { teardown_scratch; }

lines() { printf '%s\n' "$@"; }

# A folder of Nova's tree, or with --mine of the owner's, and its match file,
# a condition a line; none for a folder that only groups.
folder() { # [--mine] path [condition...]
  local root=$NOVA_HARDWARE/profiles
  if [[ $1 == --mine ]]; then
    root=$NOVA_HARDWARE_LOCAL
    shift
  fi
  mkdir -p "$root/$1"
  (($# > 1)) || return 0
  printf '%s\n' "${@:2}" >"$root/$1/match"
}

# This computer's DMI fields, each field=value, with the trailing space the
# kernel's files can have.
computer() { # field=value...
  local pair
  rm -rf "$NOVA_DMI_PATH"
  mkdir -p "$NOVA_DMI_PATH"
  for pair in "$@"; do printf '%s \n' "${pair#*=}" >"$NOVA_DMI_PATH/${pair%%=*}"; done
}

# The profile nova-hw-detect names, or - for none.
picks() { # profile|-
  run "$detect"
  if [[ $1 == - ]]; then
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  else
    [ "$status" -eq 0 ]
    [ "$output" = "$1" ]
  fi
}

# The folders --folders names, relative to their tree, the owner's as mine:.
folders() {
  "$detect" --folders | sed -e "s|^$NOVA_HARDWARE/profiles/||" -e "s|^$NOVA_HARDWARE_LOCAL/|mine:|"
}

@test "a profile is the deepest folder whose match file fits, and a folder without one only groups" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-p1-gen4i 'product_version=ThinkPad P1 Gen 4i'
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd '# AMD, not the Intel one' 'sys_vendor=LENOVO' '  product_name=21J3*|21J4*  '
  folder dell
  folder dell/xps-13 'sys_vendor=Dell Inc.' 'product_name=XPS 13 93*'

  computer sys_vendor=LENOVO product_name=20Y4S34G33 "product_version=ThinkPad P1 Gen 4i"
  picks thinkpad-p1-gen4i
  [ "$(folders)" = "$(lines lenovo lenovo/thinkpad lenovo/thinkpad/thinkpad-p1-gen4i)" ]
  computer sys_vendor=LENOVO product_name=21J4000AUS "product_version=ThinkPad X13 Gen 4"
  picks thinkpad-x13-gen4-amd
  # The Intel X13 Gen 4 has the same name, and machine types of its own.
  computer sys_vendor=LENOVO product_name=21EXCTO1WW "product_version=ThinkPad X13 Gen 4"
  picks -
  computer "sys_vendor=Dell Inc." "product_name=XPS 13 9340" product_version=A06
  picks xps-13
  [ "$(folders)" = "$(lines dell dell/xps-13)" ]
  # A model with no profile has none, whatever folders group its maker's.
  computer sys_vendor=LENOVO "product_version=ThinkPad X1 Carbon Gen 11"
  picks -
  run "$detect" --folders
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a folder with a match file of its own is a profile for every computer it fits, and one below it that fits wins" {
  folder lenovo sys_vendor=LENOVO
  folder lenovo/thinkpad 'product_version=ThinkPad *'
  folder lenovo/thinkpad/thinkpad-p1-gen4i 'product_version=ThinkPad P1 Gen 4i'
  computer sys_vendor=LENOVO "product_version=ThinkPad X1 Carbon Gen 11"
  picks thinkpad
  [ "$(folders)" = "$(lines lenovo lenovo/thinkpad)" ]
  computer sys_vendor=LENOVO "product_version=Legion 5 15ACH6H"
  picks lenovo
  computer sys_vendor=LENOVO "product_version=ThinkPad P1 Gen 4i"
  picks thinkpad-p1-gen4i
  # Below a folder whose match file does not fit, nothing is looked at.
  computer "sys_vendor=Dell Inc." "product_version=ThinkPad P1 Gen 4i"
  picks -
}

@test "a match file: every line holds, only * and | are special, and a field it does not know or the computer lacks matches nothing" {
  folder any-board 'board_name=*'
  folder nothing '# a comment, and no condition'
  folder odd 'product_name=Odd [model]?'
  folder serial 'product_serial=1234'
  folder two 'sys_vendor=Two' 'product_name=One|Two|Three'
  computer "product_name=Odd [model]?"
  picks odd
  computer "product_name=Odd m?"
  picks -
  computer product_serial=1234 product_name=Something
  picks -
  computer product_name=Something board_name=B650
  picks any-board
  computer sys_vendor=Two product_name=Two
  picks two
  computer sys_vendor=Two product_name=Four
  picks -
  computer sys_vendor=Other product_name=Two
  picks -
}

@test "a match file names the field the maker keeps the model in" {
  folder lenovo-p1 'product_version=ThinkPad P1 Gen 4i'
  folder framework-13-amd 'sys_vendor=Framework' 'product_name=Laptop 13 (AMD Ryzen 7040Series)'
  folder strix-b650e 'board_vendor=ASUSTeK COMPUTER INC.' 'board_name=ROG STRIX B650E-F GAMING WIFI'
  computer sys_vendor=Framework "product_name=Laptop 13 (AMD Ryzen 7040Series)" product_version=A6
  picks framework-13-amd
  computer sys_vendor=Other "product_name=Laptop 13 (AMD Ryzen 7040Series)"
  picks -
  computer "board_vendor=ASUSTeK COMPUTER INC." "board_name=ROG STRIX B650E-F GAMING WIFI" "product_name=System Product Name"
  picks strix-b650e
  computer sys_vendor=LENOVO product_name=20Y3S0CU00 "product_version=ThinkPad P1 Gen 4i"
  picks lenovo-p1
  computer sys_vendor=LENOVO "product_name=ThinkPad P1 Gen 4i"
  picks -
}

@test "a computer with a name but no product_version is still known, and one with no field at all cannot be told" {
  folder framework-13 'product_name=Laptop 13*'
  computer "product_name=Laptop 13 (Intel Core Ultra 1)"
  picks framework-13
  computer
  run "$detect"
  [ "$status" -eq 2 ]
  run "$detect" --folders
  [ "$status" -eq 2 ]
  # A word it does not take is a usage error, with an exit of its own.
  run "$detect" --all
  [ "$status" -eq 3 ]
  [ "$output" = "Usage: nova-hw-detect [--folders]" ]
}

@test "the owner's profiles: theirs are looked at first, one at a place of Nova's adds to it, and its match file is used instead" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_name=21J3*'
  folder dell
  folder dell/xps-13 'product_name=XPS 13*'
  # A computer Nova has no profile for, at the top of the owner's tree.
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  computer "board_name=B650 AORUS ELITE AX" "sys_vendor=Gigabyte Technology Co., Ltd."
  picks my-desktop
  [ "$(folders)" = "mine:my-desktop" ]
  # One under Nova's maker and series: their folders apply too.
  folder --mine lenovo/thinkpad/thinkpad-x1-carbon-gen11 'product_version=ThinkPad X1 Carbon Gen 11'
  computer sys_vendor=LENOVO "product_version=ThinkPad X1 Carbon Gen 11"
  picks thinkpad-x1-carbon-gen11
  [ "$(folders)" = "$(lines lenovo lenovo/thinkpad mine:lenovo mine:lenovo/thinkpad mine:lenovo/thinkpad/thinkpad-x1-carbon-gen11)" ]
  # A folder of the owner's at the place of Nova's profile adds to it.
  folder --mine lenovo/thinkpad/thinkpad-x13-gen4-amd
  computer sys_vendor=LENOVO product_name=21J3CTO1WW
  picks thinkpad-x13-gen4-amd
  [ "$(folders)" = "$(lines lenovo lenovo/thinkpad lenovo/thinkpad/thinkpad-x13-gen4-amd mine:lenovo mine:lenovo/thinkpad mine:lenovo/thinkpad/thinkpad-x13-gen4-amd)" ]
  # With a match file of its own, that one decides.
  folder --mine lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_name=21J3CTO1WW'
  picks thinkpad-x13-gen4-amd
  computer sys_vendor=LENOVO product_name=21J3000AUS
  picks -
  # The owner's folder comes first at its level: theirs is the XPS's profile.
  folder --mine my-xps 'product_name=XPS 13 9340'
  computer "product_name=XPS 13 9340"
  picks my-xps
  computer "product_name=XPS 13 9310"
  picks xps-13
  # None of the owner's: an empty path is none, as for the installer.
  NOVA_HARDWARE_LOCAL='' picks xps-13
  computer "board_name=B650 AORUS ELITE AX"
  NOVA_HARDWARE_LOCAL='' picks -
}

# Nova knows a model by its profile's name: a desktop the owner named
# thinkpad-p1-gen4i would have been given the P1's GPU switch.
@test "a folder of the owner's that a profile cannot be named is passed over, and said" {
  folder --mine My-Desktop 'board_name=B650 AORUS ELITE AX'
  folder --mine 'my desktop' 'board_name=B650 AORUS ELITE AX'
  folder --mine my-desktop/etc
  computer "board_name=B650 AORUS ELITE AX"
  run --separate-stderr "$detect"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "$(lines \
    "nova-hw-detect: $NOVA_HARDWARE_LOCAL/My-Desktop is passed over: a profile's folder is named in a-z, 0-9, ., _ and -, beginning with a letter or digit" \
    "nova-hw-detect: $NOVA_HARDWARE_LOCAL/my\\ desktop is passed over: a profile's folder is named in a-z, 0-9, ., _ and -, beginning with a letter or digit")" ]
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  run --separate-stderr "$detect"
  [ "$status" -eq 0 ]
  [ "$output" = my-desktop ]
}

@test "a profile of the owner's somewhere else may not have the name of one of Nova's" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-p1-gen4i 'product_version=ThinkPad P1 Gen 4i'
  folder --mine thinkpad-p1-gen4i 'board_name=B650 AORUS ELITE AX'
  folder --mine dell/thinkpad-p1-gen4i 'board_name=B650 AORUS ELITE AX'
  computer "board_name=B650 AORUS ELITE AX"
  run --separate-stderr "$detect"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [ "$stderr" = "$(lines \
    "nova-hw-detect: $NOVA_HARDWARE_LOCAL/dell/thinkpad-p1-gen4i is passed over: thinkpad-p1-gen4i is the name of one of Nova's profiles, so a profile of your own needs another" \
    "nova-hw-detect: $NOVA_HARDWARE_LOCAL/thinkpad-p1-gen4i is passed over: thinkpad-p1-gen4i is the name of one of Nova's profiles, so a profile of your own needs another")" ]
  # A name of its own is taken.
  folder --mine my-desktop 'board_name=B650*'
  run --separate-stderr "$detect"
  [ "$status" -eq 0 ]
  [ "$output" = my-desktop ]
  # At the place of Nova's own, it is that profile, its match file the owner's.
  folder --mine lenovo/thinkpad/thinkpad-p1-gen4i 'board_name=B650 AORUS ELITE AX'
  rm -r "$NOVA_HARDWARE_LOCAL/thinkpad-p1-gen4i" "$NOVA_HARDWARE_LOCAL/dell"
  picks thinkpad-p1-gen4i
}

@test "a profile's etc/ is every folder's, a later folder's file in place of an earlier one's, and the owner's last" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_name=21J3*'
  folder --mine lenovo/thinkpad/thinkpad-x13-gen4-amd
  write_file "$NOVA_HARDWARE/profiles/lenovo/etc/modprobe.d/nova-hw-a.conf" "the maker's"
  write_file "$NOVA_HARDWARE/profiles/lenovo/thinkpad/etc/modprobe.d/nova-hw-a.conf" "the series'"
  write_file "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-x13-gen4-amd/etc/modprobe.d/nova-hw-b.conf" "the model's"
  write_file "$NOVA_HARDWARE_LOCAL/lenovo/thinkpad/thinkpad-x13-gen4-amd/etc/modprobe.d/nova-hw-b.conf" "the owner's"
  write_file "$NOVA_HARDWARE_LOCAL/lenovo/thinkpad/thinkpad-x13-gen4-amd/etc/udev/rules.d/90-mine.rules" "the owner's own"
  computer sys_vendor=LENOVO product_name=21J3CTO1WW
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/nova-hw-a.conf")" = "the series'" ]
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/nova-hw-b.conf")" = "the owner's" ]
  [ "$(cat "$NOVA_ROOT/etc/udev/rules.d/90-mine.rules")" = "the owner's own" ]
  [ "$(sort "$NOVA_ROOT/var/lib/nova/hardware-files")" = "$(lines modprobe.d/nova-hw-a.conf modprobe.d/nova-hw-b.conf udev/rules.d/90-mine.rules)" ]
  # The owner takes theirs away: Nova's is back, and theirs alone goes.
  rm -r "$NOVA_HARDWARE_LOCAL/lenovo/thinkpad/thinkpad-x13-gen4-amd/etc"
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/nova-hw-b.conf")" = "the model's" ]
  [ ! -e "$NOVA_ROOT/etc/udev/rules.d/90-mine.rules" ]
  # Nova never writes the owner's tree.
  [ -d "$NOVA_HARDWARE_LOCAL/lenovo/thinkpad/thinkpad-x13-gen4-amd" ]
  [ -z "$(find "$NOVA_HARDWARE_LOCAL" -type f)" ]
}

# The owner's etc/fstab once took /etc/fstab's place, and taking it out of
# the profile left the computer with none. So did a file named fstab and a
# newline, or x, a newline and fstab: the list, a name a line, read it back
# as fstab.
@test "a profile's file never replaces one in /etc that apply did not install, so never deletes it either" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/fstab" "the profile's"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/fstab"$'\n' "a newline after its name"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/x"$'\n'fstab "a newline in its name"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/my-audio.conf" "options snd_hda_intel power_save=0"
  chmod 600 "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/my-audio.conf"
  write_file "$NOVA_ROOT/etc/fstab" "the system's"
  computer board_name='B650 AORUS ELITE AX'
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == *"/etc/fstab is not one this installed, so it is left as it is"* ]]
  [ "$(grep -c 'is passed over, as its name has a control character' <<<"$output")" -eq 2 ]
  [ "$(cat "$NOVA_ROOT/etc/fstab")" = "the system's" ]
  [ -f "$NOVA_ROOT/etc/modprobe.d/my-audio.conf" ]
  [ "$(cd "$NOVA_ROOT/etc" && find . -type f | LC_ALL=C sort)" = "$(lines ./fstab ./modprobe.d/my-audio.conf)" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = modprobe.d/my-audio.conf ]
  # Taken out of the profile, it stays, as it was never the profile's; and
  # the names with a newline are passed over again, so nothing names fstab.
  rm "$NOVA_HARDWARE_LOCAL/my-desktop/etc/fstab"
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output != *"not one this installed"* ]]
  [ "$(cat "$NOVA_ROOT/etc/fstab")" = "the system's" ]
  rm "$NOVA_HARDWARE_LOCAL/my-desktop/etc/"*$'\n'*
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$NOVA_ROOT/etc/fstab")" = "the system's" ]
  # And every file it does install is 0644, whatever the profile's mode.
  [ "$(stat -c %a "$NOVA_ROOT/etc/modprobe.d/my-audio.conf")" = 644 ]
}

# sort orders by the locale, and once ordered the list by it: the P1's test
# passed under C and failed under en_US. CI makes en_US.UTF-8 (ci.yml);
# where there is none, one is built here, and where neither can be the test
# needs one (it only read the script for C's setting until 2026-12-05).
@test "apply lists its files in C's order, under a locale whose order is another" {
  local -a env=()
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/a.conf" a
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/B.conf" b
  computer board_name='B650 AORUS ELITE AX'
  if [ "$(printf '%s\n' B a | LC_ALL=en_US.UTF-8 sort 2>/dev/null | head -n 1)" = a ]; then
    env=(LC_ALL=en_US.UTF-8)
  elif mkdir -p "$SCRATCH/locale" && localedef -c -i en_US -f UTF-8 "$SCRATCH/locale/en_US.UTF-8" >/dev/null 2>&1 &&
    [ "$(printf '%s\n' B a | LOCPATH=$SCRATCH/locale LC_ALL=en_US.UTF-8 sort | head -n 1)" = a ]; then
    env=(LOCPATH="$SCRATCH/locale" LC_ALL=en_US.UTF-8)
  else
    needs "an en_US.UTF-8 locale, whose order is not C's"
  fi
  run env "${env[@]}" "$apply"
  [ "$status" -eq 0 ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = "$(lines B.conf a.conf)" ]
}

# A file it could not install (etc/fstab/x, where /etc/fstab is a file)
# once stopped the run there, before it listed what it had installed. A
# name with .. in it, not as a part, was installed and never listed.
@test "a file apply cannot install or remove is passed over, and every one it did install is listed" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/fstab/x" "below a file"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a..b.conf" "two dots"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/zz.conf" "last"
  write_file "$NOVA_ROOT/etc/fstab" "the system's"
  computer board_name='B650 AORUS ELITE AX'
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == *"nova-hw-apply: /etc/fstab/x could not be installed:"* ]]
  [ "$(cat "$NOVA_ROOT/etc/fstab")" = "the system's" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = "$(lines modprobe.d/a..b.conf zz.conf)" ]
  # Its own file made a folder by hand is left, and no longer listed; the
  # one with dots goes as it came.
  rm "$NOVA_ROOT/etc/zz.conf"
  mkdir "$NOVA_ROOT/etc/zz.conf"
  rm "$NOVA_HARDWARE_LOCAL/my-desktop/etc/zz.conf" "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a..b.conf"
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == *"nova-hw-apply: /etc/zz.conf is a folder now, not the file this installed, so it is left as it is"* ]]
  [ -d "$NOVA_ROOT/etc/zz.conf" ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/a..b.conf" ]
  [ ! -s "$NOVA_ROOT/var/lib/nova/hardware-files" ]
}

# Every file and folder of both profile trees, to see apply write nothing
# there (it once wrote a list beside the owner's profile).
trees() { find "$NOVA_HARDWARE" "$NOVA_HARDWARE_LOCAL" -printf '%p %y %s %m\n' | sort; }

@test "a link in a profile is passed over, and apply writes only under its root" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" a
  write_file "$SCRATCH/elsewhere" "not the profile's"
  ln -s "$SCRATCH/elsewhere" "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/c.conf"
  computer board_name='B650 AORUS ELITE AX'
  local before
  before=$(trees)
  run "$apply"
  [ "$status" -eq 0 ]
  [ "$output" = "nova-hw-apply: $NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/c.conf is passed over: a profile holds plain files, not links" ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/c.conf" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = modprobe.d/a.conf ]
  [ "$(trees)" = "$before" ]
}

# A folder apply makes for a file is listed, and goes once it is empty: after
# the file goes, or when the file could not go in. A folder that was there
# before stays, the owner's or a package's, and so does one reached through a
# link that leaves /etc.
@test "the folders apply makes go once empty; one that was there before stays" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  local mine=$NOVA_HARDWARE_LOCAL/my-desktop/etc
  write_file "$mine/modprobe.d/a.conf" a
  write_file "$mine/my-tool/deep/b.conf" b
  write_file "$mine/owners/c.conf" c
  write_file "$mine/linked/sub/d.conf" d
  # pacman's database: kmod owns /etc/modprobe.d.
  write_file "$NOVA_ROOT/var/lib/pacman/local/kmod-34-1/files" $'%FILES%\netc/\netc/modprobe.d/\n'
  mkdir -p "$NOVA_ROOT/etc/owners" "$SCRATCH/outside"
  ln -s "$SCRATCH/outside" "$NOVA_ROOT/etc/linked"
  computer board_name='B650 AORUS ELITE AX'
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-folders")" = "$(lines linked/sub modprobe.d my-tool/deep my-tool)" ]
  # A copy a run cut short left beside a file goes with it.
  write_file "$NOVA_ROOT/etc/my-tool/deep/.b.conf.nova-new" "half a copy"
  rm -r "$mine"
  # One that could not go in leaves no folder for it.
  write_file "$mine/new-tool/e.conf" e
  chmod 000 "$mine/new-tool/e.conf"
  run "$apply"
  [ "$status" -eq 0 ]
  [[ $output == "nova-hw-apply: /etc/new-tool/e.conf could not be installed: "* ]]
  [ -d "$NOVA_ROOT/etc/modprobe.d" ]
  [ -d "$NOVA_ROOT/etc/owners" ]
  [ -d "$SCRATCH/outside/sub" ]
  [ ! -e "$NOVA_ROOT/etc/my-tool" ]
  [ ! -e "$NOVA_ROOT/etc/new-tool" ]
  [ "$(cd "$NOVA_ROOT/etc" && find . -mindepth 1 | sort)" = "$(lines ./linked ./modprobe.d ./owners)" ]
  [ ! -s "$NOVA_ROOT/var/lib/nova/hardware-files" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-folders")" = "$(lines linked/sub modprobe.d)" ]
}

# As installed is the runner's (root's, on a computer), 0644, no ACL and not
# a link: a file changed in any of those ways is put back, as one a user
# owns or may write in modprobe.d is a user's code run as root.
@test "a file already as the profile has it is not copied again; one changed since is put back" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" a
  computer board_name='B650 AORUS ELITE AX'
  "$apply"
  local file=$NOVA_ROOT/etc/modprobe.d/a.conf inode
  inode=$(stat -c %i "$file")
  # Not copied again; a copy a run cut short left beside it goes.
  write_file "$NOVA_ROOT/etc/modprobe.d/.a.conf.nova-new" "half a copy"
  "$apply"
  [ "$(stat -c %i "$file")" = "$inode" ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/.a.conf.nova-new" ]
  chmod 600 "$file"
  "$apply"
  [ "$(stat -c %a "$file")" = 644 ]
  echo changed >"$file"
  "$apply"
  [ "$(cat "$file")" = a ]
  # A link to the same bytes somewhere else is not the file.
  write_file "$SCRATCH/elsewhere" a
  chmod 644 "$SCRATCH/elsewhere"
  ln -sf "$SCRATCH/elsewhere" "$file"
  "$apply"
  [ -f "$file" ]
  [ ! -L "$file" ]
  [ "$(cat "$SCRATCH/elsewhere")" = a ]
}

# Another group the runner is in. CI's builder is in users as well as its
# own (ci.yml's useradd, which workflows.bats checks), so this runs there;
# a user namespace (nova-verify's seal) maps the runner's own group alone,
# and shows the others as the overflow group, which no file can be given.
@test "a file given another group is put back in the runner's" {
  local file=$NOVA_ROOT/etc/modprobe.d/a.conf group
  group=$(id -G | tr ' ' '\n' | grep -vxF -e "$(id -g)" -e "$(cat /proc/sys/kernel/overflowgid)" | head -n 1)
  [[ -n $group ]] || skip "no group here besides its own to give a file"
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" a
  computer board_name='B650 AORUS ELITE AX'
  "$apply"
  chgrp "$group" "$file"
  [ "$(stat -c %g "$file")" = "$group" ]
  "$apply"
  [ "$(stat -c %g "$file")" = "$(id -g)" ]
}

# Any ACL is put back. This one names the runner itself, whom a user
# namespace maps too; another user's would do the same.
@test "a file with an ACL is put back without one" {
  local file=$NOVA_ROOT/etc/modprobe.d/a.conf
  command -v setfacl >/dev/null || needs setfacl
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" a
  computer board_name='B650 AORUS ELITE AX'
  "$apply"
  setfacl -m "u:$(id -u):rw" "$file"
  [[ $(ls -ld "$file") == '-rw-rw-r--+ '* ]]
  "$apply"
  [[ $(ls -ld "$file") == '-rw-r--r-- '* ]]
}

# The list is written to a .new beside it and renamed: if the .new cannot be
# written (a link to nowhere, here; no inode left, in the test on a small
# disk), /etc stays as it was, and a folder in the list's place does not
# take it in. Neither needs a namespace.
@test "a list that cannot be written, or whose place is a folder, leaves /etc as it was" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" v1
  computer board_name='B650 AORUS ELITE AX'
  "$apply"
  local list=$NOVA_ROOT/var/lib/nova/hardware-files
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" v2
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/b.conf" b
  ln -s "$SCRATCH/no-such-folder/x" "$list.new"
  run "$apply"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-hw-apply: cannot write $list, so /etc is left as it is" ]
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/a.conf")" = v1 ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/b.conf" ]
  [ "$(cat "$list")" = modprobe.d/a.conf ]
  rm -f "$list.new"
  rm "$list"
  mkdir "$list"
  run "$apply"
  [ "$status" -eq 1 ]
  # With no list to say so, a.conf is not known for its own.
  [ "$output" = "$(lines \
    "nova-hw-apply: /etc/modprobe.d/a.conf is not one this installed, so it is left as it is, not replaced by $NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" \
    "nova-hw-apply: cannot write $list, so /etc is left as it is")" ]
  [ -z "$(find "$list" -mindepth 1)" ]
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/a.conf")" = v1 ]
}

# Two at once once left files unlisted: each planned from the list as it
# was. One waits for the other's lock; and two started together, the
# profile changing between rounds, leave every file of Nova's listed.
# The lock held here, by the test itself, until it lets go: a holder in the
# background held it from whenever a busy computer started it, and for a
# second and a half from then.
@test "two applies at once: one waits its turn, and every file stays listed" {
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  local mine=$NOVA_HARDWARE_LOCAL/my-desktop/etc round f a b held
  write_file "$mine/modprobe.d/a.conf" a
  computer board_name='B650 AORUS ELITE AX'
  mkdir -p "$NOVA_ROOT/run"
  exec {held}>>"$NOVA_ROOT/run/nova-hw-apply.lock"
  flock "$held"
  "$apply" {held}>&- &
  b=$!
  sleep 0.5
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/a.conf" ]
  exec {held}>&-
  wait "$b"
  [ "$(cat "$NOVA_ROOT/etc/modprobe.d/a.conf")" = a ]
  for round in {1..15}; do
    rm -rf "$mine"
    for f in a b c d e f g h; do
      (((round + ${#f} + $(printf '%d' "'$f")) % 3)) || continue
      write_file "$mine/modprobe.d/$f.conf" "$f $round"
      write_file "$mine/tool-$f/x/$f.conf" "$f $round"
    done
    "$apply" &
    a=$!
    "$apply" &
    b=$!
    wait "$a"
    wait "$b"
    [ "$(cd "$NOVA_ROOT/etc" && find . -type f | sed 's|^\./||' | sort)" = "$(sort "$NOVA_ROOT/var/lib/nova/hardware-files")" ]
  done
}

# A full disk once left a profile's file cut short and unlisted (install
# took the old one away first), or every file it had installed unlisted (the
# list did not fit after them). The root is a 64 KiB tmpfs in a mount
# namespace of the test's own, mounted as this user (unshare -U
# --map-current-user, never -r: as root, nova-hw-apply reads no NOVA_ROOT and
# would act on the real /).
@test "a full disk leaves every file whole and listed, or /etc as it was" {
  unshare -U --map-current-user --keep-caps -m true 2>/dev/null || skip "no user namespaces here to mount a small disk in"
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  head -c 20000 /dev/zero | tr '\0' x >"$SCRATCH/big"
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" "$(cat "$SCRATCH/big")"
  computer board_name='B650 AORUS ELITE AX'
  cat >"$SCRATCH/full-disk" <<'SH'
set -eu
[ "$(id -u)" != 0 ]
mount -t tmpfs -o size=64k tmpfs "$NOVA_ROOT"
mkdir -p "$NOVA_ROOT/etc/modprobe.d" "$NOVA_ROOT/var/lib/nova"
echo old >"$NOVA_ROOT/etc/modprobe.d/a.conf"
chmod 644 "$NOVA_ROOT/etc/modprobe.d/a.conf"
echo modprobe.d/a.conf >"$NOVA_ROOT/var/lib/nova/hardware-files"
# Room for the list, not for the new a.conf: 8 KiB left.
head -c 8192 /dev/zero >"$NOVA_ROOT/spare"
head -c 1048576 /dev/zero >"$NOVA_ROOT/filler" 2>/dev/null || true
rm "$NOVA_ROOT/spare"
status=0; "$1" 2>"$2" || status=$?
echo "room for the list: exit $status, $(cat "$NOVA_ROOT/etc/modprobe.d/a.conf") $(stat -c %a "$NOVA_ROOT/etc/modprobe.d/a.conf"), listed $(cat "$NOVA_ROOT/var/lib/nova/hardware-files"), $(ls -A "$NOVA_ROOT/etc/modprobe.d" | tr '\n' ' ')"
grep -c 'could not be installed' "$2"
# No room at all: nothing is done.
mkdir -p "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d"
echo b >"$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/b.conf"
head -c 1048576 /dev/zero >>"$NOVA_ROOT/filler" 2>/dev/null || true
status=0; "$1" 2>"$2" || status=$?
echo "no room: exit $status, $(ls -A "$NOVA_ROOT/etc/modprobe.d" | tr '\n' ' ')listed $(tr '\n' ' ' <"$NOVA_ROOT/var/lib/nova/hardware-files")"
cat "$2"
# Room again: both go in.
rm "$NOVA_ROOT/filler"
status=0; "$1" 2>"$2" || status=$?
echo "room: exit $status, $(wc -c <"$NOVA_ROOT/etc/modprobe.d/a.conf") bytes, listed $(tr '\n' ' ' <"$NOVA_ROOT/var/lib/nova/hardware-files")"
# Full again, nothing changed: nothing to say.
head -c 1048576 /dev/zero >"$NOVA_ROOT/filler" 2>/dev/null || true
status=0; "$1" 2>"$2" || status=$?
echo "full, as it was: exit $status, $(wc -c <"$2") bytes said"
SH
  # What apply says goes outside the small disk, which it would take room on.
  run unshare -U --map-current-user --keep-caps -m bash "$SCRATCH/full-disk" "$apply" "$SCRATCH/said"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines \
    "room for the list: exit 0, old 644, listed modprobe.d/a.conf, a.conf " \
    1 \
    "no room: exit 1, a.conf listed modprobe.d/a.conf " \
    "nova-hw-apply: cannot write $NOVA_ROOT/var/lib/nova/hardware-files, so /etc is left as it is" \
    "room: exit 0, 20000 bytes, listed modprobe.d/a.conf modprobe.d/b.conf " \
    "full, as it was: exit 0, 0 bytes said")" ]
}

# With no inode left for a new file, the list cannot be written: /etc stays
# as it was, and apply says so in its own words alone (bash's if ! { ...; }
# >file once let a redirection that failed through). The same small disk,
# this time short of inodes, not bytes.
@test "no inode left for the list: /etc as it was, and only apply's own words" {
  unshare -U --map-current-user --keep-caps -m true 2>/dev/null || skip "no user namespaces here to mount a small disk in"
  folder --mine my-desktop 'board_name=B650 AORUS ELITE AX'
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/a.conf" new
  write_file "$NOVA_HARDWARE_LOCAL/my-desktop/etc/modprobe.d/b.conf" b
  computer board_name='B650 AORUS ELITE AX'
  cat >"$SCRATCH/no-inodes" <<'SH'
set -eu
[ "$(id -u)" != 0 ]
mount -t tmpfs -o size=1m,nr_inodes=64 tmpfs "$NOVA_ROOT"
mkdir -p "$NOVA_ROOT/etc/modprobe.d" "$NOVA_ROOT/var/lib/nova"
echo old >"$NOVA_ROOT/etc/modprobe.d/a.conf"
chmod 644 "$NOVA_ROOT/etc/modprobe.d/a.conf"
echo modprobe.d/a.conf >"$NOVA_ROOT/var/lib/nova/hardware-files"
# Its lock is in /run, a disk of its own on a computer.
mkdir -p "$NOVA_ROOT/run"
: >"$NOVA_ROOT/run/nova-hw-apply.lock"
i=0
while touch "$NOVA_ROOT/f$i" 2>/dev/null; do i=$((i + 1)); done
status=0; "$1" 2>"$2" || status=$?
echo "no inode: exit $status, $(cat "$NOVA_ROOT/etc/modprobe.d/a.conf"), $(ls -A "$NOVA_ROOT/etc/modprobe.d" "$NOVA_ROOT/var/lib/nova" | tr '\n' ' ')"
cat "$2"
rm "$NOVA_ROOT"/f*
status=0; "$1" 2>"$2" || status=$?
echo "inodes again: exit $status, $(cat "$NOVA_ROOT/etc/modprobe.d/a.conf"), listed $(tr '\n' ' ' <"$NOVA_ROOT/var/lib/nova/hardware-files")$(wc -c <"$2") bytes said"
SH
  run unshare -U --map-current-user --keep-caps -m bash "$SCRATCH/no-inodes" "$apply" "$SCRATCH/said"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines \
    "no inode: exit 1, old, $NOVA_ROOT/etc/modprobe.d: a.conf  $NOVA_ROOT/var/lib/nova: hardware-files " \
    "nova-hw-apply: cannot write $NOVA_ROOT/var/lib/nova/hardware-files, so /etc is left as it is" \
    "inodes again: exit 0, new, listed modprobe.d/a.conf modprobe.d/b.conf 0 bytes said")" ]
}

@test "a profile's packages are every folder's list, from the top down and the owner's last, each once" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_name=21J3*'
  folder --mine lenovo/thinkpad/thinkpad-x13-gen4-amd
  write_file "$NOVA_HARDWARE/profiles/lenovo/packages" $'fprintd\n'
  write_file "$NOVA_HARDWARE/profiles/lenovo/thinkpad/packages" $'# the series\ncalf\nfprintd\n'
  write_file "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-x13-gen4-amd/packages" $'nvidia-open-nova\nlsp-plugins-lv2'
  write_file "$NOVA_HARDWARE_LOCAL/lenovo/thinkpad/thinkpad-x13-gen4-amd/packages" $'htop\n'
  computer sys_vendor=LENOVO product_name=21J3CTO1WW
  run "$packages" --profile --kernel linux-nova
  [ "$status" -eq 0 ]
  [ "$output" = "$(lines fprintd calf nvidia-open-nova lsp-plugins-lv2 htop)" ]
  # The installer stick's offline packages have Nova's lists, not the owner's.
  run "$packages" --every
  [[ $output == *calf* && $output == *lsp-plugins-lv2* && $output != *htop* ]]
}

@test "Hyprland's loader runs the hyprland.lua of the same folders, from the top down and the owner's last" {
  folder lenovo
  folder lenovo/thinkpad
  folder lenovo/thinkpad/thinkpad-p1-gen4i 'product_version=ThinkPad P1 Gen 4i'
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_name=21J3*'
  folder --mine lenovo/thinkpad/thinkpad-x13-gen4-amd
  folder --mine my-desktop 'board_name=B650*'
  mkdir -p "$SCRATCH/nova/default"
  ln -s "$NOVA_HARDWARE" "$SCRATCH/nova/hardware"
  local dir
  while IFS= read -r dir; do
    printf 'print("%s")\n' "${dir#"$NOVA_HARDWARE/profiles/"}" >"$dir/hyprland.lua"
  done < <(find "$NOVA_HARDWARE/profiles" -mindepth 1 -type d)
  while IFS= read -r dir; do
    printf 'print("mine:%s")\n' "${dir#"$NOVA_HARDWARE_LOCAL/"}" >"$dir/hyprland.lua"
  done < <(find "$NOVA_HARDWARE_LOCAL" -mindepth 1 -type d)
  hypr() {
    NOVA_PATH=$SCRATCH/nova NOVA_BIN=$REPO_ROOT/data/hardware/bin HYPR=$REPO_ROOT/data/hypr HOME=$SCRATCH lua -e '
      dofile(os.getenv("HYPR") .. "/lib.lua")
      dofile(os.getenv("HYPR") .. "/hardware.lua")' </dev/null
  }
  computer sys_vendor=LENOVO product_name=21J3CTO1WW
  [ "$(hypr)" = "$(lines lenovo lenovo/thinkpad lenovo/thinkpad/thinkpad-x13-gen4-amd mine:lenovo mine:lenovo/thinkpad mine:lenovo/thinkpad/thinkpad-x13-gen4-amd)" ]
  # The owner's folders for the maker and the series apply to every model below.
  computer "product_version=ThinkPad P1 Gen 4i"
  [ "$(hypr)" = "$(lines lenovo lenovo/thinkpad lenovo/thinkpad/thinkpad-p1-gen4i mine:lenovo mine:lenovo/thinkpad)" ]
  computer board_name=B650M
  [ "$(hypr)" = "mine:my-desktop" ]
  computer board_name=X570
  [ -z "$(hypr)" ]
  # No DMI tables: nothing, and Hyprland starts as usual.
  computer
  [ -z "$(hypr)" ]
}

# Nova's own tree, as it ships.

# What a profile folder may hold. Anything else is a misspelt name nothing
# would read, or a profile below it.
KINDS=" match packages etc hyprland.lua uwsm-env "

@test "Nova's profiles: names a profile can have, each once, only files Nova reads, and match files that can fit" {
  local tree=$REPO_ROOT/data/hardware/profiles dir name entry line bad=() seen=" " conditions
  while IFS= read -r dir; do
    name=${dir##*/}
    [[ $name =~ ^[a-z0-9][a-z0-9._-]*$ && $name != etc ]] || bad+=("$dir: not a profile's name")
    [[ $seen != *" $name "* ]] || bad+=("$dir: a second folder of this name")
    seen+="$name "
    for entry in "$dir"/*; do
      [[ -e $entry ]] || continue
      [[ -d $entry && ${entry##*/} != etc ]] && continue
      [[ $KINDS == *" ${entry##*/} "* ]] || bad+=("$entry: nothing reads it")
    done
    if [[ -f $dir/match ]]; then
      conditions=0
      while IFS= read -r line; do
        [[ -n $line && $line != \#* ]] || continue
        conditions=$((conditions + 1))
        [[ $line =~ ^(sys_vendor|product_name|product_version|product_family|product_sku|board_vendor|board_name)=[^[:space:]] ]] ||
          bad+=("$dir/match: $line")
      done <"$dir/match"
      ((conditions > 0)) || bad+=("$dir/match: no condition")
      [ -f "$REPO_ROOT/docs/hardware/$name.md" ] || bad+=("$dir: no docs/hardware/$name.md")
    fi
  done < <(find "$tree" -mindepth 1 -type d -name etc -prune -o -type d -print)
  [ "${#bad[@]}" -eq 0 ] || { printf '%s\n' "${bad[@]}"; false; }
}

# The pairs of profiles in <tree> that some computer would fit both of,
# neither within the other: then the first in order of name wins, and the
# other is never used there. A profile's conditions are its match file's and
# those of the folders above it; two fit one computer when, field by field,
# some value fits every pattern both have on it.
overlapping() { # tree
  local tree=$1 dir rel path part
  while IFS= read -r dir; do
    rel=${dir#./}
    path=''
    for part in ${rel//\// }; do
      path+=${path:+/}$part
      [[ -f $tree/$path/match ]] || continue
      awk -v profile="$rel" '{ sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
        $0 == "" || /^#/ { next }
        { i = index($0, "="); print profile "\t" (i ? substr($0, 1, i - 1) : $0) "\t" (i ? substr($0, i + 1) : "") }' \
        "$tree/$path/match"
    done
  done < <(cd "$tree" && find . -name etc -prune -o -type f -name match -printf '%h\n' | LC_ALL=C sort) |
    lua -e "$OVERLAPPING"
}

OVERLAPPING=$(cat <<'LUA'
local known = { sys_vendor = 1, product_name = 1, product_version = 1, product_family = 1,
  product_sku = 1, board_vendor = 1, board_name = 1 }
local profiles, order = {}, {}
for line in io.lines() do
  local profile, field, pattern = line:match("^([^\t]*)\t([^\t]*)\t(.*)$")
  if not profiles[profile] then profiles[profile] = { fields = {}, never = false }; order[#order + 1] = profile end
  local p = profiles[profile]
  if not known[field] then p.never = true end
  p.fields[field] = p.fields[field] or {}
  local alternatives = {}
  for alternative in (pattern .. "|"):gmatch("([^|]*)|") do alternatives[#alternatives + 1] = alternative end
  table.insert(p.fields[field], alternatives)
end
-- Whether one string fits every glob (only * special): a walk through all of
-- them at once, each step a star passed over or a character every glob takes.
local function together(globs)
  local seen = {}
  local function walk(at)
    local key = table.concat(at, ",")
    if seen[key] then return false end
    seen[key] = true
    local over = true
    for k, glob in ipairs(globs) do if at[k] <= #glob then over = false end end
    if over then return true end
    for k, glob in ipairs(globs) do
      if glob:sub(at[k], at[k]) == "*" then
        local next = { table.unpack(at) }; next[k] = at[k] + 1
        if walk(next) then return true end
      end
    end
    local chars = {}
    for k, glob in ipairs(globs) do
      local c = glob:sub(at[k], at[k])
      if c ~= "" and c ~= "*" then chars[c] = true end
    end
    for c in pairs(chars) do
      local next, ok = {}, true
      for k, glob in ipairs(globs) do
        local g = glob:sub(at[k], at[k])
        if g == "*" then next[k] = at[k] elseif g == c then next[k] = at[k] + 1 else ok = false; break end
      end
      if ok and walk(next) then return true end
    end
    return false
  end
  local start = {}
  for k = 1, #globs do start[k] = 1 end
  return walk(start)
end
-- Whether one value fits every pattern, each one of its alternatives.
local function fits_all(patterns, k, chosen)
  if k > #patterns then return together(chosen) end
  for _, alternative in ipairs(patterns[k]) do
    chosen[k] = alternative
    if fits_all(patterns, k + 1, chosen) then return true end
  end
  chosen[k] = nil
  return false
end
local function both(a, b)
  if a.never or b.never then return false end
  local fields = {}
  for field in pairs(a.fields) do fields[field] = true end
  for field in pairs(b.fields) do fields[field] = true end
  for field in pairs(fields) do
    local patterns = {}
    for _, p in ipairs(a.fields[field] or {}) do patterns[#patterns + 1] = p end
    for _, p in ipairs(b.fields[field] or {}) do patterns[#patterns + 1] = p end
    if not fits_all(patterns, 1, {}) then return false end
  end
  return true
end
for i = 1, #order do
  for j = i + 1, #order do
    local a, b = order[i], order[j]
    local within = b:sub(1, #a + 1) == a .. "/" or a:sub(1, #b + 1) == b .. "/"
    if not within and both(profiles[a], profiles[b]) then print(a .. " and " .. b) end
  end
end
LUA
)

@test "two profiles that could fit one computer are found, and none of Nova's could" {
  folder lenovo
  folder lenovo/thinkpad 'sys_vendor=LENOVO'
  folder lenovo/thinkpad/thinkpad-x13-gen4-amd 'product_version=ThinkPad X13 Gen 4' 'product_name=21J3*|21J4*'
  folder lenovo/thinkpad/thinkpad-x13-gen4-intel 'product_version=ThinkPad X13 Gen 4' 'product_name=21EX*|21EY*'
  folder lenovo/thinkpad/thinkpad-x13-gen4 'product_version=ThinkPad X13 Gen 4'
  folder lenovo/thinkpad/thinkpad-p1 'product_version=ThinkPad P1 Gen *'
  folder lenovo/thinkpad/thinkpad-p1-gen4i 'product_version=ThinkPad P1 Gen 4i'
  folder lenovo/thinkpad/thinkpad-p1-gen4i/hdmi 'board_name=20Y4*'
  folder lenovo/thinkpad/thinkpad-z13 'product_name=21D2*'
  folder dell 'sys_vendor=Dell Inc.'
  folder dell/xps-13 'product_name=XPS 13*'
  folder never 'sys_vendor=LENOVO' 'colour=red'
  run overlapping "$NOVA_HARDWARE/profiles"
  [ "$status" -eq 0 ]
  # Both X13s by type are a Gen 4 too; every P1 Gen 4i is a P1 Gen something;
  # the Z13's type says nothing of the name the others go by. A profile
  # within another, the AMD and Intel X13s, and one that fits no computer
  # are no pair.
  [ "$output" = "$(lines \
    'lenovo/thinkpad/thinkpad-p1 and lenovo/thinkpad/thinkpad-p1-gen4i' \
    'lenovo/thinkpad/thinkpad-p1 and lenovo/thinkpad/thinkpad-p1-gen4i/hdmi' \
    'lenovo/thinkpad/thinkpad-p1 and lenovo/thinkpad/thinkpad-z13' \
    'lenovo/thinkpad/thinkpad-p1-gen4i and lenovo/thinkpad/thinkpad-z13' \
    'lenovo/thinkpad/thinkpad-p1-gen4i/hdmi and lenovo/thinkpad/thinkpad-z13' \
    'lenovo/thinkpad/thinkpad-x13-gen4 and lenovo/thinkpad/thinkpad-x13-gen4-amd' \
    'lenovo/thinkpad/thinkpad-x13-gen4 and lenovo/thinkpad/thinkpad-x13-gen4-intel' \
    'lenovo/thinkpad/thinkpad-x13-gen4 and lenovo/thinkpad/thinkpad-z13')" ]
  run overlapping "$REPO_ROOT/data/hardware/profiles"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Nova's profiles: the X13 Gen 4 with AMD by its machine types, not the Intel one of the same name" {
  export NOVA_HARDWARE=$REPO_ROOT/data/hardware
  computer sys_vendor=LENOVO product_name=21J3CTO1WW "product_version=ThinkPad X13 Gen 4" board_vendor=LENOVO board_name=21J3CTO1WW
  picks thinkpad-x13-gen4-amd
  computer sys_vendor=LENOVO product_name=21J4S00F00 "product_version=ThinkPad X13 Gen 4"
  picks thinkpad-x13-gen4-amd
  # The Intel X13 Gen 4 has the same name.
  computer sys_vendor=LENOVO product_name=21EXCTO1WW "product_version=ThinkPad X13 Gen 4"
  picks -
  computer sys_vendor=LENOVO product_name=21J3CTO1WW "product_version=ThinkPad X13 Gen 4"
  [ "$(folders)" = "$(lines lenovo lenovo/thinkpad lenovo/thinkpad/thinkpad-x13-gen4-amd)" ]
}

# The P1's pieces moved into the tree as they were: the files it gets, from
# the tree as `make install` lays it out, are the ones it had before, with the
# card's sleep its profile asks for since (facts 61, 65), and no plugins for its
# speaker tuning, which is all PipeWire's own nodes since.
@test "the ThinkPad P1 Gen 4i gets exactly its files: those it had before the profiles tree, its card's sleep, and no plugins" {
  local root=$SCRATCH/installed module
  make -s -C "$REPO_ROOT" DESTDIR="$root" install-hardware install-hypr >/dev/null
  export NOVA_HARDWARE=$root/usr/share/nova/hardware NOVA_HARDWARE_LOCAL=''
  computer sys_vendor=LENOVO product_name=20Y4S34G33 "product_version=ThinkPad P1 Gen 4i" \
    "product_family=ThinkPad P1 Gen 4i" board_vendor=LENOVO board_name=20Y4S34G33
  run "$root/usr/lib/nova/bin/nova-hw-apply"
  [ "$status" -eq 0 ]
  # In C's order, whatever the locale: capitals first.
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = "$(lines \
    NetworkManager/conf.d/nova-hw-wifi-powersave.conf \
    limine-entry-tool.d/80-nova-hw.conf \
    modprobe.d/nova-hw-btusb.conf \
    modprobe.d/nova-hw-nvidia-fbdev.conf \
    modprobe.d/nova-hw-nvidia-sleep.conf \
    modprobe.d/nova-hw-thinkpad-fan.conf \
    modprobe.d/nova-hw-xe.conf \
    nova/power.conf.d/50-nova-hw.conf)" ]
  [ "$(cd "$NOVA_ROOT/etc" && find . -type f | sort)" = "$(sed 's|^|./|' "$NOVA_ROOT/var/lib/nova/hardware-files" | sort)" ]
  # The card's sleep: runtime D3 (fact 61), and its S0ix sleep in a suspend
  # (fact 67).
  [ "$(grep -v '^#' "$NOVA_ROOT/etc/modprobe.d/nova-hw-nvidia-sleep.conf")" = "$(lines \
    'options nvidia NVreg_DynamicPowerManagement=0x02' \
    'options nvidia NVreg_EnableS0ixPowerManagement=1')" ]
  run "$root/usr/lib/nova/bin/nova-hw-packages" --profile --kernel linux-nova
  [ "$output" = fprintd ]
  [ "$(ls "$root/usr/share/uwsm/env.d")" = 20-nova-thinkpad-p1-gen4i ]
  [ ! -e "$root/usr/share/nova/default/hypr/hardware" ]
  module=$(NOVA_PATH=$root/usr/share/nova NOVA_BIN=$root/usr/lib/nova/bin HOME=$SCRATCH lua -e '
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/lib.lua")
    nova.run_if_present = function(path) local f = io.open(path) if f then f:close() print(path) end end
    dofile(os.getenv("NOVA_PATH") .. "/default/hypr/hardware.lua")' </dev/null)
  [ "$module" = "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/hyprland.lua" ]
  grep -q 'scale = 2' "$module"
}

# What the P1's profile asks of nova-power, as nova-power reads it from /etc
# once nova-hw-apply has put the profile's files there: a USB-C charger on
# the battery's policy (fact 59), and USB devices awake on battery too
# (fact 54; Andre's decision of 2026-12-05, as his keyboard's and mouse's
# receivers lagged each time they woke).
@test "the ThinkPad P1 Gen 4i's power settings, as nova-power reads them: USB-C chargers on the battery's policy, USB autosuspend off" {
  local root=$SCRATCH/installed lib=$SCRATCH/nova-power-lib.sh
  make -s -C "$REPO_ROOT" DESTDIR="$root" install-hardware >/dev/null
  export NOVA_HARDWARE=$root/usr/share/nova/hardware NOVA_HARDWARE_LOCAL=''
  computer sys_vendor=LENOVO product_name=20Y4S34G33 "product_version=ThinkPad P1 Gen 4i" \
    "product_family=ThinkPad P1 Gen 4i" board_vendor=LENOVO board_name=20Y4S34G33
  run "$root/usr/lib/nova/bin/nova-hw-apply"
  [ "$status" -eq 0 ]
  # The library half, everything above the dispatch, as src/power/test/roundtrip.sh
  # takes it; its paths into /sys and /run point at nothing of this computer's.
  sed '/^cmd=\${1:-/,$d' "$REPO_ROOT/src/power/bin/nova-power" >"$lib"
  grep -q '^usb_pm_battery()' "$lib"
  mkdir -p "$SCRATCH/pci"
  run env -u USB_C_CHARGER -u USB_AUTOSUSPEND_ON_BAT \
    NOVA_POWER_CONFIG="$NOVA_ROOT/etc/nova/power.conf" NOVA_POWER_CONFIG_D="$NOVA_ROOT/etc/nova/power.conf.d" \
    SYS_PCI="$SCRATCH/pci" NVIDIA_PCI_CACHE="$SCRATCH/nvidia-pci" NOVA_DMI_PATH="$NOVA_DMI_PATH" \
    bash -c '. "$1" && echo "$USB_C_CHARGER $USB_AUTOSUSPEND_ON_BAT"' _ "$lib"
  [ "$status" -eq 0 ]
  [ "$output" = "battery no" ]
}
