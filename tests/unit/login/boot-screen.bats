#!/usr/bin/env bats

# What the computer shows when it starts: `on` and `off` of nova-boot-screen
# give back plymouth's settings and Limine's menu byte for byte, and what is not
# as CachyOS makes it is left alone.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root CALLS=$SCRATCH/calls
  conf=$NOVA_ROOT/etc/plymouth/plymouthd.conf menu=$NOVA_ROOT/boot/limine.conf
  mkdir -p "$SCRATCH/bin" "$NOVA_ROOT"/{boot/0123abcd/linux-cachyos,etc/mkinitcpio.conf.d,etc/plymouth,etc/default,usr/bin,usr/lib/plymouth,usr/lib/nova/bin} \
    "$NOVA_ROOT/usr/share/plymouth/themes/nova"
  cp "$REPO_ROOT/src/login/nova-boot-screen" "$NOVA_ROOT/usr/lib/nova/"
  cp "$REPO_ROOT/src/cli/bin/nova-written-out" "$NOVA_ROOT/usr/lib/nova/bin/"
  cp "$REPO_ROOT"/src/login/plymouth/nova.{plymouth,script} "$NOVA_ROOT/usr/share/plymouth/themes/nova/"
  touch "$NOVA_ROOT/usr/lib/plymouth/script.so" "$CALLS"
  printf '[Daemon]\nUseSimpledrm=1\nTheme=cachyos\n# Administrator customizations go in this file\n' >"$conf"
  printf 'HOOKS=(base systemd autodetect keyboard sd-vconsole plymouth filesystems)\n' >"$NOVA_ROOT/etc/mkinitcpio.conf"
  printf 'HOOKS+=(sd-btrfs-overlayfs)\n' >"$NOVA_ROOT/etc/mkinitcpio.conf.d/10-limine-snapper-sync.conf"
  printf cachyos >"$NOVA_ROOT/boot/0123abcd/linux-cachyos/initramfs"
  printf cachyos >"$NOVA_ROOT/boot/initramfs-linux-cachyos.img" # the installer's, which nothing builds again
  # An image here is the name of the theme in it; to build is to write it.
  cat >"$SCRATCH/bin/lsinitcpio" <<'STUB'
#!/bin/sh
echo "usr/share/plymouth/themes/$(cat "$1")/"
STUB
  cat >"$NOVA_ROOT/usr/bin/limine-mkinitcpio" <<'STUB'
#!/bin/sh
echo built >>"$CALLS"
sed -n 's/^Theme=//p' "$NOVA_ROOT/etc/plymouth/plymouthd.conf" | tr -d '\n' >"$NOVA_ROOT/boot/0123abcd/linux-cachyos/initramfs"
STUB
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/systemd-inhibit"
  printf '#!/bin/sh\n:\n' >"$SCRATCH/bin/sync"
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/pgrep"
  chmod +x "$SCRATCH"/bin/* "$NOVA_ROOT/usr/bin/limine-mkinitcpio"
  PATH=$SCRATCH/bin:$PATH
  stock
}

teardown() { teardown_scratch; }

screen() { "$NOVA_ROOT/usr/lib/nova/nova-boot-screen" "$@"; }

# limine.conf as CachyOS's graphical installer writes it, with two snapshots.
stock() {
  { head_lines; entries; } >"$menu"
}

head_lines() {
  cat <<'EOF'
timeout: 5
default_entry: 2
remember_last_entry: yes

# CachyOS Limine theme
# Author: diegons490 (https://github.com/diegons490/cachyos-limine-theme)
term_palette: 1e1e2e;f38ba8;a6e3a1;f9e2af;89b4fa;f5c2e7;94e2d5;cdd6f4
term_palette_bright: 585b70;f38ba8;a6e3a1;f9e2af;89b4fa;f5c2e7;94e2d5;cdd6f4
term_background: ffffffff
term_foreground: cdd6f4
term_background_bright: ffffffff
term_foreground_bright: cdd6f4
interface_branding:
wallpaper: boot():/limine-splash.png

EOF
}

entries() {
  cat <<'EOF'
/+CachyOS
    comment: CachyOS
    comment: machine-id=0123abcd order-priority=50
    //linux-cachyos
    comment: Kernel version: 7.4.0-6-cachyos
    protocol: linux
    path: boot():/0123abcd/linux-cachyos/vmlinuz-linux-cachyos#aa11
    cmdline: quiet nowatchdog splash rw rootflags=subvol=/@ root=UUID=1
    module_path: boot():/0123abcd/linux-cachyos/initramfs-linux-cachyos#bb22
    //Snapshots
    comment: wallpaper: not a setting
    ///13 │ 2027-01-01 22:18:41
    ////linux-cachyos
    protocol: linux
    path: boot():/0123abcd/limine_history/vmlinuz_sha256_cc33

/EFI fallback
    comment: Default EFI loader
    protocol: efi
    path: boot():/EFI/BOOT/BOOTX64.EFI
EOF
}

# What Limine goes by: the first of a setting, before any entry.
setting() { sed '/^[[:space:]]*\//,$d' "$menu" | grep -m 1 "^$1:" | cut -d: -f2- | sed 's/^ //'; }

@test "on and off give back plymouth's settings and Limine's menu byte for byte" {
  cp -p "$conf" "$SCRATCH/conf"
  cp -p "$menu" "$SCRATCH/menu"
  run screen on
  [ "$status" -eq 0 ]
  grep -qx 'Theme=nova' "$conf"
  [ -z "$(grep 'Theme=cachyos' "$conf")" ]
  grep -qx 'UseSimpledrm=1' "$conf"
  grep -qx 'DeviceScale=1' "$conf"
  [ "$(setting interface_branding)" = Nova ]
  [ -z "$(grep '^wallpaper:' "$menu")" ]
  # Twice is once.
  cp "$menu" "$SCRATCH/menu-on"
  screen on
  cmp "$menu" "$SCRATCH/menu-on"
  [ "$(cat "$CALLS")" = built ]
  run screen off
  [ "$status" -eq 0 ]
  cmp "$conf" "$SCRATCH/conf"
  cmp "$menu" "$SCRATCH/menu"
  [ "$(cat "$CALLS")" = "$(printf 'built\nbuilt')" ]
  [ "$(cat "$NOVA_ROOT/boot/0123abcd/linux-cachyos/initramfs")" = cachyos ]
  [ ! -e "$NOVA_ROOT/var/lib/nova/boot" ]
  [ -z "$(find "$NOVA_ROOT/boot" "$NOVA_ROOT/etc" -name '*nova*')" ]
}

@test "a computer with only this system shows no menu, and every entry stays as it is" {
  screen on
  [ "$(setting timeout)" = 1 ]
  [ "$(setting quiet)" = yes ]
  [ "$(setting default_entry)" = 2 ]
  [ "$(setting remember_last_entry)" = yes ]
  sed -n '/^\/+CachyOS/,$p' "$menu" | cmp - <(entries)
}

@test "with another system in it the menu stays, with its wait" {
  printf '\n/+Other systems and bootloaders\n    //Windows Boot Manager\n    protocol: efi_chainload\n    path: uuid(1):/EFI/Microsoft/Boot/bootmgfw.efi\n' >>"$menu"
  cp "$menu" "$SCRATCH/menu"
  screen on
  [ "$(setting timeout)" = 5 ]
  [ -z "$(setting quiet)" ]
  [ "$(setting interface_branding)" = Nova ]
  screen off
  cmp "$menu" "$SCRATCH/menu"
  # Another Linux has an entry of its own, with its machine's id.
  stock
  printf '\n/+Arch\n    comment: machine-id=4567cdef\n    //linux\n    protocol: linux\n' >>"$menu"
  screen on
  [ -z "$(setting quiet)" ]
}

@test "a system that came later brings the menu back, and one that went hides it" {
  screen on
  [ "$(setting quiet)" = yes ]
  printf '\n/Windows\n    protocol: efi_chainload\n' >>"$menu"
  screen set
  [ -z "$(setting quiet)" ]
  [ "$(grep -c "^# Nova's menu" "$menu")" = 1 ]
  head -n -3 "$menu" >"$menu.new" && mv "$menu.new" "$menu"
  screen set
  [ "$(setting quiet)" = yes ]
}

@test "off takes out only what is Nova's, whatever the tools did to the entries meanwhile" {
  screen on
  printf '    ///14 │ 2027-01-02 09:00:00\n' >>"$menu"
  sed -i 's/linux-cachyos#aa11/linux-cachyos#dd44/' "$menu"
  screen off
  cmp "$menu" <(head_lines; entries | sed 's/linux-cachyos#aa11/linux-cachyos#dd44/'; printf '    ///14 │ 2027-01-02 09:00:00\n')
}

@test "a menu with a look or a setting of somebody's own stays theirs" {
  local own
  for own in 'wallpaper: boot():/mine.png' 'quiet: no' 'editor_enabled: no' '${NAME}=value'; do
    { echo "$own"; head_lines; entries; } >"$menu"
    cp "$menu" "$SCRATCH/menu"
    run screen on
    [ "$status" -eq 0 ]
    cmp "$menu" "$SCRATCH/menu"
  done
  # A wait of their own is kept in Nova's look.
  { head_lines | sed 's/^timeout: 5/timeout: 20/'; entries; } >"$menu"
  screen on
  [ "$(setting timeout)" = 20 ]
  [ -z "$(setting quiet)" ]
  [ "$(setting interface_branding)" = Nova ]
}

@test "what is not as CachyOS makes it is left alone, and nothing fails" {
  cp "$menu" "$SCRATCH/menu"
  echo 'ENABLE_ENROLL_LIMINE_CONFIG=yes' >"$NOVA_ROOT/etc/default/limine"
  run screen on
  [ "$status" -eq 0 ]
  cmp "$menu" "$SCRATCH/menu"
  screen off
  # Kernel and initramfs in one file.
  echo 'ENABLE_UKI=yes' >"$NOVA_ROOT/etc/default/limine"
  : >"$CALLS"
  cp "$conf" "$SCRATCH/conf"
  run screen on
  [ "$status" -eq 0 ]
  cmp "$menu" "$SCRATCH/menu"
  cmp "$conf" "$SCRATCH/conf"
  [ ! -s "$CALLS" ]
  # Another boot loader, and no plymouth.
  echo >"$NOVA_ROOT/etc/default/limine"
  rm "$menu" "$NOVA_ROOT/usr/lib/plymouth/script.so"
  run screen on
  [ "$status" -eq 0 ]
  [ ! -e "$menu" ]
  cmp "$conf" "$SCRATCH/conf"
  [ ! -s "$CALLS" ]
  # A file with no entry in it, which is no menu.
  head_lines >"$menu"
  run screen on
  [ "$status" -eq 0 ]
  cmp "$menu" <(head_lines)
}

@test "a boot partition that cannot be written changes nothing" {
  cp "$menu" "$SCRATCH/menu"
  chmod 555 "$NOVA_ROOT/boot"
  run screen on
  chmod 755 "$NOVA_ROOT/boot"
  [ "$status" -eq 0 ]
  cmp "$menu" "$SCRATCH/menu"
  [ ! -s "$CALLS" ]
}

@test "a new menu that did not get to the disk whole never takes the old one's place" {
  cp "$menu" "$SCRATCH/menu"
  # A disk that is full: what is sent to it ends in the middle.
  printf '#!/bin/sh\nfor f; do case $f in *.nova-new) head -c 900 "$f" >"$f.cut"; mv "$f.cut" "$f" ;; esac; done\n' >"$SCRATCH/bin/sync"
  run screen on
  [ "$status" -eq 0 ]
  [[ $output == *"could be changed (limine)"* ]]
  cmp "$menu" "$SCRATCH/menu"
  [ ! -e "$menu.nova-new" ]
}

@test "the initramfs is built once: not at all where pacman's hooks did it, or plymouth is not in it" {
  screen set
  [ ! -s "$CALLS" ]
  "$NOVA_ROOT/usr/bin/limine-mkinitcpio" # the hook
  screen on
  [ "$(cat "$CALLS")" = built ]
  screen off
  : >"$CALLS"
  printf 'HOOKS=(base udev keyboard filesystems)\n' >"$NOVA_ROOT/etc/mkinitcpio.conf"
  screen on
  [ ! -s "$CALLS" ]
  grep -qx 'Theme=nova' "$conf"
}

@test "what somebody changed in plymouth's settings meanwhile stays" {
  screen on
  echo 'ShowDelay=3' >>"$conf"
  screen off
  grep -qx 'ShowDelay=3' "$conf"
  grep -qx 'Theme=cachyos' "$conf"
  [ -z "$(grep DeviceScale "$conf")" ]
  # Another theme is a choice, and the one that off leaves.
  screen on
  sed -i 's/^Theme=nova$/Theme=spinner/' "$conf"
  screen off
  grep -qx 'Theme=spinner' "$conf"
}

@test "without settings of plymouth's own there are none again after off" {
  rm "$conf"
  screen on
  grep -qx 'Theme=nova' "$conf"
  screen off
  [ ! -e "$conf" ]
}

@test "the theme is told where the maker's logo is, if not where it expects it" {
  local acpi=$NOVA_ROOT/sys/firmware/acpi/bgrt
  mkdir -p "$acpi" "$NOVA_ROOT"/sys/class/drm/card1-{DP-1,eDP-1}
  : >"$NOVA_ROOT/sys/class/drm/card1-DP-1/modes"
  printf '1920x1200\n1920x1080\n' >"$NOVA_ROOT/sys/class/drm/card1-eDP-1/modes"
  # 768 x 256, as its header says it.
  { printf 'BM'; head -c 16 /dev/zero; printf '\0\3\0\0\0\1\0\0'; head -c 28 /dev/zero; } >"$acpi/image"
  echo 576 >"$acpi/xoffset"
  echo 330 >"$acpi/yoffset"
  screen on
  grep -qx 'Theme=nova' "$conf"
  screen off
  # In the middle of the screen instead: 600 of 1200.
  echo 472 >"$acpi/yoffset"
  screen on
  grep -qx 'Theme=nova-here' "$conf"
  grep -qx 'maker_middle=5000' "$NOVA_ROOT/usr/share/plymouth/themes/nova-here/nova-here.plymouth"
  screen off
  [ ! -e "$NOVA_ROOT/usr/share/plymouth/themes/nova-here" ]
  grep -qx 'Theme=cachyos' "$conf"
}
