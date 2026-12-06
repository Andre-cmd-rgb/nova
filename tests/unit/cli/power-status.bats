#!/usr/bin/env bats

# nova power status on each kind of computer: the power and the graphics as
# the machine has them. The model, the cards, the chargers and the batteries
# are a scratch copy of sysfs; systemd's answer on the plug is a stub.

load ../test_helper

setup() {
  setup_scratch
  export SYS_PCI=$SCRATCH/pci NVIDIA_PCI_CACHE=$SCRATCH/nvidia-pci
  export NOVA_DMI_PATH=$SCRATCH/dmi NOVA_LID_PATH=$SCRATCH/lid
  export NOVA_POWER_SUPPLY=$SCRATCH/supplies NOVA_PORTABLE_MARKER=$SCRATCH/portable
  export NOVA_POWER_CONFIG=/dev/null NOVA_POWER_CONFIG_D=$SCRATCH/no-conf.d
  # The side the policy applied, and the governor's state: none of this
  # computer's own.
  export POWER_SOURCE_STATE=$SCRATCH/power-source NOVA_POWER_TYPEC=$SCRATCH/typec
  export NOVA_POWERD_OWNS_CPU=$SCRATCH/powerd-owns-cpu NOVA_POWERD_STATE=$SCRATCH/powerd-state
  mkdir -p "$SYS_PCI" "$NOVA_DMI_PATH" "$NOVA_LID_PATH" "$NOVA_POWER_SUPPLY" "$SCRATCH/bin"
  echo 'Not a P1' >"$NOVA_DMI_PATH/product_version"
  # systemd's answer on the plug: plugged in until a test says (0 in $SCRATCH/ac).
  printf '#!/bin/bash\n[[ $(cat "$SCRATCH/ac" 2>/dev/null) != 0 ]]\n' >"$SCRATCH/bin/systemd-ac-power"
  # power-profiles-daemon's answer on the bus, to the one question status
  # asks it.
  cat >"$SCRATCH/bin/busctl" <<'EOF'
#!/bin/bash
[[ $1 == --system && $2 == get-property && ${*: -1} == ActiveProfile ]] || exit 1
echo 's "balanced"'
EOF
  chmod +x "$SCRATCH/bin/systemd-ac-power" "$SCRATCH/bin/busctl"
  ln -s "$REPO_ROOT/src/cli/bin/nova-hw-laptop" "$SCRATCH/bin/"
  export PATH="$SCRATCH/bin:$PATH"
  POWER=$REPO_ROOT/src/power/bin/nova-power
}

teardown() { teardown_scratch; }

# A graphics card: <address> <vendor> <class> [runtime status] [boot_vga].
card() {
  mkdir -p "$SYS_PCI/$1/power"
  echo "$2" >"$SYS_PCI/$1/vendor"
  echo "$3" >"$SYS_PCI/$1/class"
  echo "${4:-active}" >"$SYS_PCI/$1/power/runtime_status"
  [[ -z ${5:-} ]] || echo "$5" >"$SYS_PCI/$1/boot_vga"
}

laptop() { echo 10 >"$NOVA_DMI_PATH/chassis_type"; }
desktop() { echo 3 >"$NOVA_DMI_PATH/chassis_type"; }

# The value of one row of the status.
shown() { # label
  "$POWER" status | awk -v label="$1" '{ line = $0; sub(/^ +/, "", line) }
    index(line, label "  ") == 1 { line = substr(line, length(label) + 1); sub(/^ +/, "", line); print line }'
}

# A desktop has no supply at all, and logind counts it plugged in: the mains
# adapter's supply alone called it on battery, with a draw it could not read.
@test "a desktop: plugged in, no draw, and its one card said to be one, a Radeon too" {
  desktop
  card 0000:03:00.0 0x1002 0x030000 active 1
  run "$POWER" status
  [ "$status" -eq 0 ]
  [ "$(shown 'power source')" = 'AC (balanced)' ]
  [[ $output != *draw* ]]
  [ "$(shown graphics)" = 'one card' ]
  [[ $output != *'discrete GPU'* ]]
}

# A laptop whose charger shows on a USB-C port's supply alone: plugged in by
# systemd's word, as logind has it, not on battery.
@test "a laptop off the P1: the power by systemd's word, a USB-C charger's too; the draw on battery" {
  laptop
  card 0000:00:02.0 0x8086 0x030000 suspended 1
  mkdir -p "$NOVA_POWER_SUPPLY/AC" "$NOVA_POWER_SUPPLY/BAT0"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  echo 0 >"$NOVA_POWER_SUPPLY/AC/online"
  echo Battery >"$NOVA_POWER_SUPPLY/BAT0/type"
  echo 7250000 >"$NOVA_POWER_SUPPLY/BAT0/power_now"
  [ "$(shown 'power source')" = 'AC (balanced)' ]
  echo 0 >"$SCRATCH/ac"
  [ "$(shown 'power source')" = 'battery (balanced)' ]
  [ "$(shown draw)" = '7.25 W' ]
  [ "$(shown graphics)" = 'one card' ]
}

# An AMD laptop with an AMD card beside its own graphics (or an Intel one with
# an Arc): the card the screen did not start on is the discrete one, named by
# its sleep; one of class 0x0380 has no boot_vga at all. On a desktop the
# second card may be the processor's own, and is called the second.
@test "two cards and no NVIDIA: a laptop's discrete one by its sleep, a desktop's second" {
  laptop
  card 0000:c4:00.0 0x1002 0x030000 active 1
  card 0000:03:00.0 0x1002 0x038000 suspended
  [ "$(shown 'discrete GPU')" = asleep ]
  echo active >"$SYS_PCI/0000:03:00.0/power/runtime_status"
  [ "$(shown 'discrete GPU')" = awake ]
  desktop
  run "$POWER" status
  [[ $output == *'second GPU     awake'* ]]
  [[ $output != *'discrete GPU'* ]]
}

# An NVIDIA card nothing takes off the bus, as everywhere but on the P1: "on"
# said nothing; its sleep does.
@test "an NVIDIA card off the P1: asleep or awake, never on or off" {
  laptop
  card 0000:00:02.0 0x8086 0x030000 active 1
  card 0000:01:00.0 0x10de 0x030200 suspended
  [ "$(shown 'discrete GPU')" = asleep ]
  echo active >"$SYS_PCI/0000:01:00.0/power/runtime_status"
  [ "$(shown 'discrete GPU')" = awake ]
}

# The P1's own: its policy's side and the card on or off the bus, as nova
# power gpu's toggle reads them; a portable Nova started on one has the
# power of any laptop, and the card as the P1's, as its toggle is offered
# there too and reads the row back.
@test "the P1: its policy's power and the card on the bus or not; a portable Nova's power is any laptop's" {
  laptop
  echo 'ThinkPad P1 Gen 4i' >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  card 0000:00:02.0 0x8086 0x030000 active 1
  card 0000:01:00.0 0x10de 0x030000 suspended
  mkdir -p "$NOVA_POWER_SUPPLY/AC"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  echo 1 >"$NOVA_POWER_SUPPLY/AC/online"
  echo 0 >"$SCRATCH/ac"
  [ "$(shown 'power source')" = 'AC (balanced)' ]
  [ "$(shown 'discrete GPU')" = on ]
  # Off the bus, the boot's address kept.
  echo 0000:01:00.0 >"$NVIDIA_PCI_CACHE"
  rm -r "$SYS_PCI/0000:01:00.0"
  [ "$(shown 'discrete GPU')" = off ]
  : >"$NOVA_PORTABLE_MARKER"
  card 0000:01:00.0 0x10de 0x030000 suspended
  [ "$(shown 'power source')" = 'battery (balanced)' ]
  [ "$(shown 'discrete GPU')" = on ]
}

# A display on the P1's card keeps it on the bus, as nova-power's record has
# it; a test names its own record by NOVA_DGPU_DISPLAY, and the name root
# would have read before, DGPU_DISPLAY, is no way in any more.
@test "the P1: a display on the card, from nova-power's record, a test's by its NOVA_ name" {
  laptop
  echo 'ThinkPad P1 Gen 4i' >"$NOVA_DMI_PATH/product_version"
  card 0000:00:02.0 0x8086 0x030000 active 1
  card 0000:01:00.0 0x10de 0x030000 active
  echo DP-5 >"$SCRATCH/dgpu-display"
  echo HDMI-A-2 >"$SCRATCH/elsewhere"
  export NOVA_DGPU_DISPLAY=$SCRATCH/dgpu-display DGPU_DISPLAY=$SCRATCH/elsewhere
  [ "$(shown 'display on it')" = 'DP-5 — keeps it on' ]
  # Off the bus, the record is no row: the card it was of is gone.
  echo 0000:01:00.0 >"$NVIDIA_PCI_CACHE"
  rm -r "$SYS_PCI/0000:01:00.0"
  [ -z "$(shown 'display on it')" ]
}

# The whole of status on the P1 with a program on the card, as it was when
# it took 250 ms: a fuser for each node and powerprofilesctl, Python, for the
# mode. Now one fuser for every node, and the mode from the bus.
@test "the P1: what holds the card, by one fuser for every node, and the mode by the bus" {
  laptop
  echo 'ThinkPad P1 Gen 4i' >"$NOVA_DMI_PATH/product_version"
  card 0000:00:02.0 0x8086 0x030000 active 1
  card 0000:01:00.0 0x10de 0x030000 active
  mkdir -p "$SYS_PCI/0000:01:00.0/drm/card1" "$SYS_PCI/0000:01:00.0/drm/renderD129" "$SCRATCH/dri"
  : >"$SCRATCH/dri/card1"
  : >"$SCRATCH/dri/renderD129"
  # None of this computer's records of the card.
  export DEV_DRI=$SCRATCH/dri NOVA_DGPU_DISPLAY=$SCRATCH/dgpu-display
  export GPU_MANUAL=$SCRATCH/gpu-manual GPU_MANUAL_OFF=$SCRATCH/gpu-manual-off
  mkdir -p "$NOVA_POWER_SUPPLY/AC"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  echo 1 >"$NOVA_POWER_SUPPLY/AC/online"
  # A program on the render node; fuser names it once for each node it has.
  /usr/bin/sleep 60 &
  holder=$!
  cat >"$SCRATCH/bin/fuser" <<EOF
#!/bin/bash
echo "\$*" >>"$SCRATCH/fuser-calls"
for node; do [[ \$node == */renderD129 ]] && printf ' %s %s' $holder $holder; done
exit 0
EOF
  printf '#!/bin/bash\necho slow >>"%s/ppctl-calls"\n' "$SCRATCH" >"$SCRATCH/bin/powerprofilesctl"
  chmod +x "$SCRATCH/bin/fuser" "$SCRATCH/bin/powerprofilesctl"
  run "$POWER" status
  kill "$holder"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '\n  power source   AC (balanced)\n  discrete GPU   on\n  held by         %s (sleep)\n' "$holder")" ]
  [ "$(wc -l <"$SCRATCH/fuser-calls")" -eq 1 ]
  grep -q "$SCRATCH/dri/renderD129" "$SCRATCH/fuser-calls"
  [ ! -e "$SCRATCH/ppctl-calls" ]
}

# Settings reads it every two seconds where the governor may run, the P1,
# and once elsewhere (governed).
@test "Settings' readout: the power by the same word, and whether the governor runs here at all" {
  desktop
  run "$POWER" status --json
  [ "$(jq -c '[.source, .governed]' <<<"$output")" = '["ac",false]' ]
  echo 0 >"$SCRATCH/ac"
  run "$POWER" status --json
  [ "$(jq -r .source <<<"$output")" = battery ]
  echo 'ThinkPad P1 Gen 4i' >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  run "$POWER" status --json
  [ "$(jq -r .governed <<<"$output")" = true ]
}

# The P1 says the side its policy applied, which the shell and the governor
# follow too, and Settings the governor's own side beside its limits. On
# 2026-12-05 status said "AC" and Settings "Plugged in: 30 W sustained, 60 W
# in bursts" while the governor held the battery's limits.
@test "the P1: the side its policy applied, and Settings' side the governor's own beside its limits" {
  laptop
  echo 'ThinkPad P1 Gen 4i' >"$NOVA_DMI_PATH/product_version"
  echo LENOVO >"$NOVA_DMI_PATH/sys_vendor"
  mkdir -p "$NOVA_POWER_SUPPLY/AC"
  echo Mains >"$NOVA_POWER_SUPPLY/AC/type"
  echo 1 >"$NOVA_POWER_SUPPLY/AC/online"
  # Before the policy's first run: the side it is about to apply.
  [ "$(shown 'power source')" = 'AC (balanced)' ]
  echo battery >"$POWER_SOURCE_STATE"
  [ "$(shown 'power source')" = 'battery (balanced)' ]
  run "$POWER" status --json
  [ "$(jq -r .source <<<"$output")" = battery ]
  echo ac >"$POWER_SOURCE_STATE"
  [ "$(shown 'power source')" = 'AC (balanced)' ]
  # The governor on the battery's side: so is Settings' readout.
  : >"$NOVA_POWERD_OWNS_CPU"
  echo 'battery/turbo 80 70 5 40.2' >"$NOVA_POWERD_STATE"
  run "$POWER" status --json
  [ "$(jq -c '[.source, .governor.tier]' <<<"$output")" = '["battery","turbo"]' ]
  echo 'ac 80 70 5 40.2' >"$NOVA_POWERD_STATE"
  run "$POWER" status --json
  [ "$(jq -c '[.source, .governor.tier]' <<<"$output")" = '["ac",null]' ]
}

# The iw nova power runs was the one IW named, a seam without the NOVA_
# prefix, which root read too (sec-root-2's follow-up). A test names its
# stand-in with NOVA_IW, which is read only when not root
# (tests/unit/tools/installed-tree.bats); IW names nothing.
@test "Wi-Fi power save is read with the iw NOVA_IW names, and with none IW names" {
  desktop
  card 0000:03:00.0 0x1002 0x030000 active 1
  export WIFI_NET_DIR=$SCRATCH/net
  mkdir -p "$WIFI_NET_DIR/wlan-test0/wireless"
  # The iw on PATH, and the test's own.
  printf '#!/bin/bash\nprintf "\\tPower save: off\\n"\n' >"$SCRATCH/bin/iw"
  printf '#!/bin/bash\nprintf "\\tPower save: on\\n"\n' >"$SCRATCH/iw-test"
  chmod +x "$SCRATCH/bin/iw" "$SCRATCH/iw-test"
  NOVA_IW=$SCRATCH/iw-test run "$POWER" status -v
  [ "$status" -eq 0 ]
  [[ $output == *"wifi ps"*"wlan-test0 on"* ]]
  IW=$SCRATCH/iw-test run "$POWER" status -v
  [ "$status" -eq 0 ]
  [[ $output == *"wifi ps"*"wlan-test0 off"* ]]
}
