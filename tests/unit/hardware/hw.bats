#!/usr/bin/env bats

load ../test_helper

setup() {
  setup_scratch
  export NOVA_HARDWARE="$REPO_ROOT/data/hardware"
  export NOVA_DMI_PATH="$SCRATCH/dmi"
  export NOVA_ROOT="$SCRATCH/root"
  mkdir -p "$NOVA_DMI_PATH" "$NOVA_ROOT"
}

teardown() { teardown_scratch; }

detect="$REPO_ROOT/data/hardware/bin/nova-hw-detect"
apply="$REPO_ROOT/data/hardware/bin/nova-hw-apply"

# A Lenovo's model: its name is in product_version.
model() {
  printf '%s\n' "$1" >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
}

@test "detect: the P1 Gen 4i matches exactly, a Lenovo's name and no other maker's" {
  model "ThinkPad P1 Gen 4i"
  run "$detect"
  [ "$status" -eq 0 ]
  [ "$output" = thinkpad-p1-gen4i ]
  echo "Dell Inc." >"$NOVA_DMI_PATH/sys_vendor"
  run "$detect"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "detect: a Legion 5, whose placeholder profile is gone, is a computer without one" {
  model "Legion 5 15ACH6H"
  run "$detect"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "detect: a near miss is not a match" {
  model "ThinkPad P1 Gen 4"
  run "$detect"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "detect: no DMI at all is not knowing, not a machine without a profile" {
  run "$detect"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}

@test "apply: installs the profile and records exactly what it installed" {
  model "ThinkPad P1 Gen 4i"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -f "$NOVA_ROOT/etc/modprobe.d/nova-hw-nvidia-fbdev.conf" ]
  [ -f "$NOVA_ROOT/etc/NetworkManager/conf.d/nova-hw-wifi-powersave.conf" ]
  [ "$(wc -l <"$NOVA_ROOT/var/lib/nova/hardware-files")" -eq "$(find "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/etc" -type f | wc -l)" ]
}

@test "apply: a file an earlier release shipped and this one does not is removed" {
  model "ThinkPad P1 Gen 4i"
  write_file "$NOVA_ROOT/etc/modprobe.d/nova-hw-old.conf" "options old x=1"
  write_file "$NOVA_ROOT/var/lib/nova/hardware-files" $'modprobe.d/nova-hw-old.conf\n'
  run "$apply"
  [ "$status" -eq 0 ]
  [ ! -e "$NOVA_ROOT/etc/modprobe.d/nova-hw-old.conf" ]
  ! grep -q nova-hw-old "$NOVA_ROOT/var/lib/nova/hardware-files"
}

@test "apply: files Nova never installed are left alone" {
  model "ThinkPad P1 Gen 4i"
  write_file "$NOVA_ROOT/etc/modprobe.d/mine.conf" "options mine x=1"
  run "$apply"
  [ -f "$NOVA_ROOT/etc/modprobe.d/mine.conf" ]
}

@test "apply: a manifest entry cannot reach outside /etc" {
  model "XPS 13"
  write_file "$NOVA_ROOT/precious" x
  write_file "$NOVA_ROOT/var/lib/nova/hardware-files" $'../precious\n/precious\n'
  run "$apply"
  [ "$status" -eq 0 ]
  [ -f "$NOVA_ROOT/precious" ]
}

@test "apply: an unknown machine ends with nothing installed" {
  model "ThinkPad P1 Gen 4i"
  "$apply"
  model "XPS 13"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$(find "$NOVA_ROOT/etc" -type f)" ]
  [ ! -s "$NOVA_ROOT/var/lib/nova/hardware-files" ]
}

@test "apply: a model it cannot read leaves the installed files alone" {
  model "ThinkPad P1 Gen 4i"
  "$apply"
  local before
  before=$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")
  # No DMI field at all, as in a chroot without /sys.
  rm "$NOVA_DMI_PATH/product_version" "$NOVA_DMI_PATH/sys_vendor"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -f "$NOVA_ROOT/etc/modprobe.d/nova-hw-nvidia-fbdev.conf" ]
  [ "$(cat "$NOVA_ROOT/var/lib/nova/hardware-files")" = "$before" ]
}

@test "apply: a portable Nova takes no model's files, and drops any it had" {
  model "ThinkPad P1 Gen 4i"
  "$apply"
  [ -n "$(find "$NOVA_ROOT/etc" -type f)" ]
  write_file "$NOVA_ROOT/etc/nova/portable" "# portable"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$(find "$NOVA_ROOT/etc" -type f ! -path '*/etc/nova/portable')" ]
  [ ! -s "$NOVA_ROOT/var/lib/nova/hardware-files" ]
}

@test "a portable Nova started on a P1 runs none of the P1's power services" {
  local unit
  for unit in nova-power.service nova-power.path nova-power-gpu.service nova-power-gpu.path nova-power-gpu-logout@.service nova-power-gpu.timer nova-powerd.service nova-undervolt.service; do
    grep -qx 'ConditionPathExists=!/etc/nova/portable' "$REPO_ROOT/src/power/systemd/$unit"
  done
}

@test "the P1's GPU retry timer is enabled by nothing: nova-power starts it when there is something to retry" {
  fails grep -q '^\[Install\]' "$REPO_ROOT/src/power/systemd/nova-power-gpu.timer"
  fails grep -q 'OnUnitActiveSec\|OnBootSec' "$REPO_ROOT/src/power/systemd/nova-power-gpu.timer"
  fails grep -q 'nova-power-gpu.timer' "$REPO_ROOT/src/power/install.mk"
  grep -q 'systemctl restart --no-block nova-power-gpu.timer' "$REPO_ROOT/src/power/bin/nova-power"
}

# A charger plugged in or out while the policy runs had its start merged by
# systemd into that run, and was lost: the GPU's retry, started after every
# run of the policy for it, found the side never applied two minutes on.
# Now udev's rule, and nova-power's own asks, put down an event's file that
# the run takes as it starts, and nova-power.path starts the policy while
# it is there, after a run too; the retry is for a card that would not go.
@test "a plug event that lands during a run of the policy is the next run's by the path unit, with no retry for it" {
  local power=$REPO_ROOT/src/power/bin/nova-power units=$SCRATCH/install/usr/lib/systemd/system event line
  event=$(sed -nE 's|^POWER_EVENT=(/run/[^ ]*)$|\1|p' "$power")
  [ "$event" = /run/nova-power.event ]
  mkdir -p "$SCRATCH/target/release"
  printf '#!/bin/sh\n' >"$SCRATCH/target/release/nova-powerd"
  printf '#!/bin/sh\n' >"$SCRATCH/target/release/nova-undervolt"
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/install" CARGO_TARGET_DIR="$SCRATCH/target" install-power >/dev/null
  [ "$(readlink "$units/multi-user.target.wants/nova-power.path")" = ../nova-power.path ]
  grep -qx "PathExists=$event" "$units/nova-power.path"
  grep -qx 'Unit=nova-power.service' "$units/nova-power.path"
  [ "$(grep '^Condition' "$units/nova-power.path")" = "$(grep '^Condition' "$units/nova-power.service")" ]
  # The unit takes the event before the run, and runs thirty times a minute
  # at most (power-path.bats runs both in systemd).
  grep -qx "ExecStartPre=-/usr/bin/rm -f $event" "$units/nova-power.service"
  grep -qx 'StartLimitIntervalSec=60' "$units/nova-power.service"
  grep -qx 'StartLimitBurst=30' "$units/nova-power.service"
  # udev's rule puts it down before it starts the run, and starts the path
  # unit with it: one stopped by the policy's start limit watches again.
  line=$(sed -e '/^#/d' -e ':a' -e '/\\$/{N;s/\\\n *//;ba}' "$REPO_ROOT/src/power/udev/99-nova-power.rules" | grep 'SUBSYSTEM=="power_supply"')
  [[ $line == *"RUN+=\"/usr/bin/touch /run/nova-powerd.mains $event\", RUN+=\"/usr/bin/systemctl --no-block start nova-power.service nova-power.path\"" ]]
  [ "$(sed -n '/^auto)$/,/^  ;;$/p' "$power" | grep -v '^ *#' | sed -n 2p)" = '  rm -f "$POWER_EVENT"' ]
  # No retry of the GPU's after every run: a decline's and a failed rescan's.
  fails grep -q gpu_retry_later <(sed -n '/^auto)$/,/^  ;;$/p' "$power")
  command -v systemd-analyze >/dev/null || needs systemd-analyze
  run systemd-analyze verify --root="$SCRATCH/install" nova-power.path nova-power.service
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "apply --remove: takes everything back off" {
  model "ThinkPad P1 Gen 4i"
  "$apply"
  run "$apply" --remove
  [ "$status" -eq 0 ]
  [ -z "$(find "$NOVA_ROOT/etc" -type f)" ]
}

@test "apply: rejects unknown arguments" {
  run "$apply" --bogus
  [ "$status" -eq 2 ]
}

# uwsm sources these with /bin/sh at every login, on every machine: one that
# fails to parse or run costs the login (docs/hardware/thinkpad-p1-gen4i.md,
# fact 3).
@test "session env: every profile's uwsm env.d file is POSIX sh that sources cleanly" {
  local f
  command -v shellcheck >/dev/null || needs shellcheck
  for f in $(find "$NOVA_HARDWARE/profiles" -name uwsm-env); do
    sh -n "$f"
    shellcheck -s sh -S warning "$f"
    run sh -c '. "$1" && echo sourced' sh "$f"
    [ "$status" -eq 0 ]
    [ "$output" = sourced ]
  done
}

# The P1's file acts only where the P1's profile fits: a Lenovo, by its name
# in product_version. Read from a DMI folder of the test's own.
@test "session env: the P1's file acts on a Lenovo named ThinkPad P1 Gen 4i, and no other maker's" {
  local env=$SCRATCH/uwsm-env vendor
  sed "s|/sys/class/dmi/id|$NOVA_DMI_PATH|g" "$NOVA_HARDWARE/profiles/lenovo/thinkpad/thinkpad-p1-gen4i/uwsm-env" >"$env"
  fails grep -q /sys/class/dmi "$env"
  echo "ThinkPad P1 Gen 4i" >"$NOVA_DMI_PATH/product_version"
  for vendor in LENOVO "Dell Inc."; do
    echo "$vendor" >"$NOVA_DMI_PATH/sys_vendor"
    # A clean environment: a session on a P1 has these set already.
    run env -i PATH=/usr/bin sh -c '. "$1" && echo "${VK_LOADER_DRIVERS_DISABLE:-none}"' sh "$env"
    [ "$status" -eq 0 ]
    if [[ $vendor == LENOVO ]]; then [ "$output" = '*nvidia*' ]; else [ "$output" = none ]; fi
  done
}

# nova-hw-model: the name, from the field its maker keeps it in.
hw_model="$REPO_ROOT/data/hardware/bin/nova-hw-model"

dmi() { # field value...
  while (($# >= 2)); do
    printf '%s\n' "$2" >"$NOVA_DMI_PATH/$1"
    shift 2
  done
}

@test "model: a Lenovo's name is its product_version, not the type number" {
  dmi sys_vendor LENOVO product_name 20Y4S0ER00 product_version "ThinkPad P1 Gen 4i" board_name 20Y4S0ER00
  run "$hw_model"
  [ "$status" -eq 0 ]
  [ "$output" = "ThinkPad P1 Gen 4i" ]
}

@test "model: every other maker's is its product_name, whatever revision product_version holds" {
  dmi sys_vendor Framework product_name "Laptop 13 (AMD Ryzen 7040Series)" product_version A6 board_name FRANMDCP06
  run "$hw_model"
  [ "$output" = "Laptop 13 (AMD Ryzen 7040Series)" ]
  dmi sys_vendor "ASUSTeK COMPUTER INC." product_name "ROG Zephyrus G14 GA401QM" product_version 1.0
  run "$hw_model"
  [ "$output" = "ROG Zephyrus G14 GA401QM" ]
  dmi sys_vendor "Dell Inc." product_name "XPS 13 9310 " product_version ""
  run "$hw_model"
  [ "$output" = "XPS 13 9310" ]
}

@test "model: a PC built from parts is named by its mainboard" {
  dmi sys_vendor "To Be Filled By O.E.M." product_name "To Be Filled By O.E.M." product_version "To Be Filled By O.E.M." \
    board_name "B550 AORUS ELITE"
  run "$hw_model"
  [ "$output" = "B550 AORUS ELITE" ]
  dmi sys_vendor ASUS product_name "System Product Name" product_version "System Version" board_name "ROG STRIX B550-F GAMING"
  run "$hw_model"
  [ "$output" = "ROG STRIX B550-F GAMING" ]
  dmi sys_vendor "Micro-Star" product_name "Default string" product_version "Default string" board_name "MAG B650 TOMAHAWK"
  run "$hw_model"
  [ "$output" = "MAG B650 TOMAHAWK" ]
}

@test "model: a Lenovo with nothing in product_version falls back to its product_name" {
  dmi sys_vendor LENOVO product_name "Legion 5 15ACH6H" product_version None
  run "$hw_model"
  [ "$output" = "Legion 5 15ACH6H" ]
}

@test "model: no field that names the computer, no name, and exit 1" {
  run "$hw_model"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  dmi sys_vendor QEMU product_name "Not Specified" product_version "N/A" board_name "Default string"
  run "$hw_model"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

# The profile's boot files (modprobe.d, the kernel's command line) are read
# again in every update of nova, after this runs (below): an update that
# changes one has nothing to say about it.
@test "apply: an update that changes a boot file says nothing" {
  model "ThinkPad P1 Gen 4i"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # An update that brings a file to blacklist a module.
  rm "$NOVA_ROOT/etc/modprobe.d/nova-hw-xe.conf"
  run "$apply"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$NOVA_ROOT/etc/modprobe.d/nova-hw-xe.conf" ]
}

# nova carries a file the initramfs' pacman hook watches (usr/lib/initcpio/*,
# 90-mkinitcpio-install, limine-entry-tool's), which then builds every
# kernel's image and boot entry again; nova-hw-apply's hook runs after the
# transaction, before that one. So a profile's modprobe.d or command-line
# file, and Nova's own boot drop-ins, take effect at the restart after the
# update that brings them.
@test "every update of nova builds the boot entries again, after the profile's files are in /etc" {
  grep -qE '[$][(]DESTDIR[)][$][(]PREFIX[)]/lib/initcpio/' "$REPO_ROOT/data/boot/install.mk"
  local hook=$REPO_ROOT/data/hardware/hooks/10-nova-hw-apply.hook
  grep -qx 'When = PostTransaction' "$hook"
  local name=${hook##*/}
  ((10#${name%%-*} < 90))
}

# A model's document says how Nova wires it: each file a profile folder copies
# into /etc is named there (docs/hardware/<folder>.md), by its path under /etc.
@test "every file a profile puts in /etc is named in its model's document" {
  local missing=() folder model file
  while IFS= read -r folder; do
    folder=${folder%/etc}
    model=${folder##*/}
    [ -f "$REPO_ROOT/docs/hardware/$model.md" ]
    while IFS= read -r file; do
      grep -qF -- "\`$file\`" "$REPO_ROOT/docs/hardware/$model.md" || missing+=("$model: $file")
    done < <(cd "$folder/etc" && find . -type f | sed 's|^\./||')
  done < <(find "$NOVA_HARDWARE/profiles" -type d -name etc -prune -print)
  [ "${#missing[@]}" -eq 0 ] || { printf 'not named: %s\n' "${missing[@]}"; false; }
}
