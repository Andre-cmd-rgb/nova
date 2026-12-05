#!/usr/bin/env bats

# nova-hw-hid-config and 70-nova-hid-config.rules: which raw HID nodes go to
# the person at the computer. The fixtures are real report descriptors, as
# hex: a NuPhy Air75 V3 (its four interfaces on the 2.4 GHz dongle; on its
# cable the settings one is the same; the one it has in its update mode), a
# Logitech receiver's three and an ELAN touchpad on I2C.

load ../test_helper

HELPER="$REPO_ROOT/data/hardware/bin/nova-hw-hid-config"
RULES="$REPO_ROOT/data/hardware/udev/70-nova-hid-config.rules"

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# A hidraw node's sysfs directory: node <name> <HID_ID> <hex descriptor>
# [driver], the hex an item a word if that reads better.
node() {
  local dir="$SCRATCH/$1" hex=${3// /}
  mkdir -p "$dir/device"
  printf 'DRIVER=%s\nHID_ID=%s\nHID_NAME=test\n' "${4-hid-generic}" "$2" >"$dir/device/uevent"
  # shellcheck disable=SC2059 # the format is the bytes, as \x escapes
  printf "$(sed 's/../\\x&/g' <<<"$hex")" >"$dir/device/report_descriptor"
  echo "$dir"
}

fixture() { tr -d '\n' <"$FIXTURES/hid/$1.hex"; }

NUPHY=0003:000019F5:00002620
NUPHY_CABLE=0003:000019F5:00001028
LOGITECH=0003:0000046D:0000C539

# Whether the node at <dir> is given out.
given() { [ "$("$HELPER" "$1")" = NOVA_HID_CONFIG=1 ]; }
kept() {
  run "$HELPER" "$1"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a keyboard's settings channel is given out, on its dongle and on its cable" {
  given "$(node dongle $NUPHY "$(fixture nuphy-dongle-settings)")"
  given "$(node cable $NUPHY_CABLE "$(fixture nuphy-dongle-settings)")"
}

@test "a keyboard and its dongle in their update mode are given out" {
  given "$(node upgrader 0003:000019F5:00000722 "$(fixture nuphy-upgrader)")"
  given "$(node dongle-upgrader 0003:000019F5:00001020 "$(fixture nuphy-upgrader)")"
}

@test "the same channel over Bluetooth is given out" {
  given "$(node bt 0005:000019F5:00002620 "$(fixture nuphy-dongle-settings)")"
}

@test "the nodes that carry typing, pointing and media keys stay root's" {
  kept "$(node keyboard $NUPHY "$(fixture nuphy-dongle-keyboard)")"
  kept "$(node nkro $NUPHY "$(fixture nuphy-dongle-nkro)")"
  kept "$(node mouse $NUPHY "$(fixture nuphy-dongle-mouse-media)")"
  kept "$(node lkeyboard $LOGITECH "$(fixture logitech-receiver-keyboard)")"
  kept "$(node lmouse $LOGITECH "$(fixture logitech-receiver-mouse)")"
}

@test "a device with a driver of its own stays root's: its vendor pages may mean more" {
  # A Wacom pen tablet's pen is on vendor page 0xFF0D (the kernel's own test
  # descriptor for the Intuos CTL line), which the wacom driver reads as a
  # digitizer.
  local wacom=060dff0901a101851009203500450015002501a10009420944095a0945093c093209362501750195078102950181030a30016511550d47803e000027803e00007518950181020a3101472823000027282300008102093055006500470000000026ff0f751081027508950681030a3201253f750895018102095b095c170000008027ffffff7f7520950281020977150026ff0f751095018102c0c0
  kept "$(node wacom 0003:0000056A:00000374 "$wacom" wacom)"
  kept "$(node djdriver $LOGITECH "$(fixture logitech-receiver-hidpp-dj)" logitech-djreceiver)"
  kept "$(node nodriver $NUPHY "$(fixture nuphy-dongle-settings)" "")"
  # The settings channel itself under hid-generic, for the contrast.
  given "$(node generic $NUPHY "$(fixture nuphy-dongle-settings)")"
}

@test "a Logitech receiver's DJ collection, which passes on its keyboards' keys, stays root's" {
  kept "$(node dj $LOGITECH "$(fixture logitech-receiver-hidpp-dj)")"
  # The same collections from any other maker are only vendor-defined.
  given "$(node other 0003:00001234:00005678 "$(fixture logitech-receiver-hidpp-dj)")"
}

@test "a device on I2C, SPI or a virtual bus stays root's, whatever it is" {
  kept "$(node touchpad 0018:000004F3:00003197 "$(fixture elan-touchpad)")"
  kept "$(node i2c 0018:000019F5:00002620 "$(fixture nuphy-dongle-settings)")"
  kept "$(node spi 001C:000019F5:00002620 "$(fixture nuphy-dongle-settings)")"
  kept "$(node virtual 0006:000019F5:00002620 "$(fixture nuphy-dongle-settings)")"
}

# A VIA keyboard's raw channel, as items: usage page 0xFF60, usage 0x61, an
# application collection, then 8 bytes in and 8 out.
VIA=0660ff0961a1010962150026ff009508750881020963150026ff00950875089102c0

@test "a range's ends of one and two bytes are one kind, as the kernel has them" {
  given "$(node min1max2 $NUPHY "0600ff 0901 a101 1901 2aff00 1500 26ff00 7508 9540 8100 c0")"
  kept "$(node min1max2keys $NUPHY "0600ff 0901 a101 0507 1900 2aff00 1500 26ff00 7508 9506 8100 c0")"
}

@test "a VIA keyboard's channel is given out, its page a short item or inside a 4-byte usage" {
  given "$(node via $NUPHY "$VIA")"
  # Usage 0xFF600061 as one 4-byte item, no usage page before it.
  given "$(node via4 $NUPHY 0b610060ffa1010962150026ff00950875088102c0)"
}

@test "a usage that may end under either of two pages passes only if it passes under both" {
  # Usage 0 first, then the Generic Desktop page: usage 0 either way.
  given "$(node late0 $NUPHY "0900 0501 a101 0902 1500 26ff00 9508 7508 8102 c0")"
  # Usage 0x06 first, then page 0xFF60: the kernel makes it 0xFF60's, but in
  # doubt it is kept.
  kept "$(node late $NUPHY "0906 0660ff a101 0962 1500 26ff00 9508 7508 8102 c0")"
  # Usage 0x06 first, then Generic Desktop: a keyboard.
  kept "$(node late6 $NUPHY "0906 0501 a101 0507 19e0 29e7 1500 2501 7501 9508 8102 c0")"
  # Usage 0x02 under page 0xFF60, then Generic Desktop: the kernel makes it a
  # mouse.
  kept "$(node latemouse $NUPHY "0660ff 0902 0501 a101 0600ff 0902 1500 26ff00 9508 7508 8102 c0")"
  # A mouse's usage, then a vendor one: the kernel keeps the first, the mouse.
  kept "$(node twousages $NUPHY "0501 0902 0600ff 0901 a101 0902 1500 26ff00 7508 9508 8102 c0")"
  # The first usage from a 4-byte range on Generic Desktop, a mouse.
  kept "$(node rangefirst $NUPHY "0600ff 1b02000100 2b02000100 0901 a101 0902 1500 26ff00 7508 9508 8102 c0")"
}

@test "a 4-byte usage page counts its low 16 bits, as the kernel does" {
  # 0x00010001 is Generic Desktop: a keyboard collection.
  kept "$(node page4 $NUPHY "0701000100 0906 a101 0507 19e0 29e7 1500 2501 7501 9508 8102 c0")"
  # 0x00010007 is the Keyboard page: keys in a vendor collection.
  kept "$(node page4keys $NUPHY "0660ff 0961 a101 0707000100 19e0 29e7 1500 2501 7501 9508 8102 c0")"
}

@test "a vendor-defined node with a key field in it stays root's" {
  # Page 0xFF60, then a field of Keyboard-page usages 0xE0-0xE7.
  kept "$(node keys $NUPHY "0660ff 0961 a101 0507 19e0 29e7 1500 2501 7501 9508 8102 c0")"
  # The page set to Keyboard only after the usage range: still keys.
  kept "$(node keys2 $NUPHY "0660ff 0961 a101 19e0 29e7 0507 1500 2501 7501 9508 8102 c0")"
  # A 4-byte Keyboard-page usage in a vendor collection.
  kept "$(node keys3 $NUPHY "0660ff 0961 a101 0b04000700 1500 2501 7501 9501 8102 c0")"
  # A second Usage Maximum reuses the first Usage Minimum, as the kernel does:
  # from 0x20 to 0x01 its count runs over, and the kernel takes 0x20 onwards,
  # X (0x30) and Y among them.
  kept "$(node reusedmin $NUPHY "0501 0900 a101 0501 1920 2921 2901 1581 257f 7508 9504 8106 c0")"
  # A 4-byte range from page 6 to page 8 runs across the Keyboard page.
  kept "$(node straddle $NUPHY "0501 0900 a101 1b00f00600 2b00000800 1500 26ff2f 7510 9506 8100 c0")"
}

@test "a field on a page hid-input reads as keys or controls stays root's" {
  local gd0="0501 0900 a101"
  # Media keys, and AC Pan, a sideways scroll.
  kept "$(node consumer $NUPHY "$gd0 050c 0ae900 0aea00 1500 2501 7501 9502 8102 9506 8103 0a3802 1581 257f 7508 9501 8106 c0")"
  # A telephone keypad's digits, * and #.
  kept "$(node telephony $NUPHY "$gd0 050b 19b0 29bb 1500 250b 7508 9501 8100 c0")"
  # Generic Desktop's system controls (power, sleep, the arrows) and a D-pad.
  kept "$(node sysctl $NUPHY "$gd0 0501 1981 298d 1500 2501 7501 950d 8102 9503 8103 0990 0991 0992 0993 1500 2501 7501 9504 8102 9504 8103 c0")"
  # A throttle and a steering wheel.
  kept "$(node simulation $NUPHY "$gd0 0502 09bb 09c8 1500 26ff00 7508 9502 8102 c0")"
  # HP's key page beside a usage-0 application.
  kept "$(node hp $NUPHY "$gd0 c0 067fff 0901 a101 1980 2986 1500 2501 7501 9507 8102 9501 8103 c0")"
}

@test "a node with no usage of its own that sends buttons, axes or touches stays root's" {
  # Generic Desktop usage 0 is an input application to the kernel: a mouse's
  # buttons and X and Y in it make it a mouse.
  kept "$(node gd0mouse $NUPHY "0501 0900 a101 0509 1901 2903 1500 2501 9503 7501 8102 9501 7505 8103 0501 0930 0931 1581 257f 7508 9502 8106 c0")"
  # A touch's tip switch on the Digitizer page.
  kept "$(node gd0touch $NUPHY "0501 0900 a101 050d 0942 1500 2501 7501 9501 8102 9507 8103 c0")"
  # A wheel (0x38) alone.
  kept "$(node gd0wheel $NUPHY "0501 0900 a101 0938 1581 257f 7508 9501 8106 c0")"
}

@test "an application or physical collection inside counts as one at the top" {
  # A vendor collection holding a physical one for a mouse.
  kept "$(node nested $NUPHY "0600ff 0901 a101 0501 0902 a100 0600ff 0902 1500 26ff00 7508 9508 8102 c0 c0")"
  # A logical collection inside, with no usage, is only grouping.
  given "$(node logical $NUPHY "0600ff 0901 a101 a102 0902 1500 26ff00 7508 9508 8102 c0 c0")"
}

@test "a node whose collections are a keyboard, a mouse or a touchpad stays root's on any bus" {
  kept "$(node mixed $NUPHY "$VIA$(fixture nuphy-dongle-keyboard)")"
  kept "$(node mixed2 $NUPHY "$(fixture nuphy-dongle-keyboard)$VIA")"
  kept "$(node usbpad 0003:000004F3:00003197 "$(fixture elan-touchpad)")"
}

@test "push and pop keep the usage page as it was" {
  # Push 0xFF60, set Generic Desktop, pop: the collection is 0xFF60's.
  given "$(node pop $NUPHY "0660ff a4 0501 b4 0961 a101 0962 1500 26ff00 9508 7508 8102 c0")"
  # A pop with nothing pushed is a broken descriptor.
  kept "$(node badpop $NUPHY "b4$VIA")"
}

@test "a long item or a delimiter keeps the node root's" {
  # The kernel refuses a descriptor with a long item.
  kept "$(node long $NUPHY "fe0201aabb$VIA")"
  kept "$(node longf0 $NUPHY "f0$VIA")"
  # Delimiters set out alternative usages.
  kept "$(node delimiter $NUPHY "0660ff a901 0961 0962 a900 a101 0962 1500 26ff00 9508 7508 8102 c0")"
}

@test "a broken descriptor stays root's" {
  kept "$(node empty $NUPHY "")"
  kept "$(node truncated $NUPHY 0660ff0961a1010962150026ff)"
  kept "$(node open $NUPHY "${VIA%c0}")"
  kept "$(node unopened $NUPHY "c0$VIA")"
  kept "$(node nousage $NUPHY "0660ff a101 0962 1500 26ff00 9508 7508 8102 c0")"
  kept "$(node backwards $NUPHY "0660ff 0961 a101 1909 2902 1500 26ff00 9508 7508 8102 c0")"
  kept "$(node mixedsizes $NUPHY "0660ff 0961 a101 1b01000700 2909 1500 26ff00 9508 7508 8102 c0")"
}

@test "a node with no HID_ID or no descriptor stays root's" {
  local dir
  dir=$(node noid $NUPHY "$VIA")
  sed -i '/^HID_ID=/d' "$dir/device/uevent"
  kept "$dir"
  dir=$(node nodesc $NUPHY "")
  rm "$dir/device/report_descriptor"
  kept "$dir"
  kept "$SCRATCH/not-there"
}

@test "without a node it says how it is used" {
  run "$HELPER"
  [ "$status" -eq 2 ]
  [[ $output == Usage:* ]]
}

@test "the rule: udev reads it" {
  command -v udevadm >/dev/null || needs udevadm
  udevadm verify --help >/dev/null 2>&1 || needs "udevadm verify (systemd 253 or later)"
  run udevadm verify "$RULES"
  [ "$status" -eq 0 ]
}

@test "the rule: hidraw nodes only, through the installed helper, before uaccess is applied" {
  grep -qx 'SUBSYSTEM!="hidraw", GOTO="nova_hid_config_end"' "$RULES"
  grep -qx 'IMPORT{program}="/usr/lib/nova/bin/nova-hw-hid-config $sys$devpath"' "$RULES"
  grep -qx 'ENV{NOVA_HID_CONFIG}=="1", TAG+="uaccess"' "$RULES"
  # 73-seat-late.rules turns the tag into access: a rule after it is too late.
  local number
  number=$(basename "$RULES")
  ((10#${number%%-*} < 73))
  # The helper's install path: data/hardware/bin goes to NOVA_BIN.
  grep -q 'install -Dm755 -t $(DESTDIR)$(NOVA_BIN) $(HARDWARE_SRC)/bin/\*' "$REPO_ROOT/data/hardware/install.mk"
  grep -qE '^NOVA_BIN +:= \$\(NOVA_LIB\)/bin$' "$REPO_ROOT/Makefile"
  grep -qE '^NOVA_LIB +:= \$\(PREFIX\)/lib/nova$' "$REPO_ROOT/Makefile"
}
