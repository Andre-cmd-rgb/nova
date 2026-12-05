#!/usr/bin/env bats

# nova power gpu toggle, the menu's Toggle, Discrete GPU: switched at once
# through the GPU's polkit rule, and said in a notification. nova power and the
# root half are stubs; the card is a file saying on or off.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" CARD="$SCRATCH/card"
  mkdir -p "$SCRATCH/lib" "$SCRATCH/bin"
  cp "$REPO_ROOT/src/cli/bin/nova-power-gpu" "$SCRATCH/lib/"
  stub lib/nova-hw-detect 'echo thinkpad-p1-gen4i'
  # On battery a draw row follows the card's, after a slow read of the battery.
  stub lib/nova-power 'case $1 in
    status) printf "\n  power source   %s\n  discrete GPU   %s\n" "${SOURCE:-AC}" "$(cat "$CARD")"
      [[ -z ${DISPLAY_ON:-} ]] || printf "  display on it  %s — keeps it on\n" "$DISPLAY_ON"
      [[ -z ${HELD:-} ]] || printf "  held by        %s\n" "$HELD"
      [[ ${SOURCE:-AC} == AC ]] || { sleep 0.3; printf "  draw           9.00 W\n"; }
      echo ;;
  esac'
  # The root half: off only when nothing holds the card and no display is on it.
  stub bin/nova-power-gpu-mode-apply 'if [[ $(cat "$CARD") == off ]]; then echo on >"$CARD"
    elif [[ -z ${HELD:-}${DISPLAY_ON:-} ]]; then echo off >"$CARD"; else exit 1; fi'
  stub bin/pkexec '"$@"'
  stub bin/nova-notification-send
  export NOVA_POWER_GPU_APPLY="$SCRATCH/bin/nova-power-gpu-mode-apply" PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

stub() { # path [body]: logs "name args" to $CALLS, then runs body
  printf '#!/bin/bash\necho "%s $*" >>"$CALLS"\n%s\n' "${1##*/}" "${2:-exit 0}" >"$SCRATCH/$1"
  chmod +x "$SCRATCH/$1"
}

toggle() { "$SCRATCH/lib/nova-power-gpu" toggle; }

@test "toggle: off to on, through the GPU's polkit rule, and said" {
  echo off >"$CARD"
  run toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$CARD")" = on ]
  grep -qx "pkexec $NOVA_POWER_GPU_APPLY toggle" "$CALLS"
  grep -qx 'nova-notification-send -g 󰢮 The discrete GPU is on' "$CALLS"
}

@test "toggle: on to off" {
  echo on >"$CARD"
  run toggle
  [ "$(cat "$CARD")" = off ]
  grep -qx 'nova-notification-send -g 󰢮 The discrete GPU is off' "$CALLS"
}

@test "toggle: a card in use stays on, and says what holds it" {
  echo on >"$CARD"
  HELD="steam (4242)" run toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$CARD")" = on ]
  grep -qx 'nova-notification-send -u normal -g 󰢮 The discrete GPU stays on In use by steam (4242): close it first.' "$CALLS"
}

# A display on the card keeps it, and the desktop that drives it holds it
# too: the display is what to say, not the desktop.
@test "toggle: a card with a display on it stays on, and says so before what holds it" {
  echo on >"$CARD"
  DISPLAY_ON="DP-5 DP-6" HELD="1393 (Hyprland)" run toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$CARD")" = on ]
  grep -qx 'nova-notification-send -u normal -g 󰢮 The discrete GPU stays on A display is plugged into it (DP-5 DP-6): it stays on until that display is unplugged.' "$CALLS"
}

# The rows the toggle reads and the refusal the menu's terminal shows are
# nova-power's own: here it runs for real, on a scratch copy of a P1 with a
# display on its card's record, so a row renamed there fails here, which the
# stub above would not.
real_power() {
  local fixture=$SCRATCH/real
  mkdir -p "$fixture/pci/0000:01:00.0/power" "$fixture/dmi" "$fixture/supplies/AC"
  echo 0x10de >"$fixture/pci/0000:01:00.0/vendor"
  echo 0x030000 >"$fixture/pci/0000:01:00.0/class"
  echo active >"$fixture/pci/0000:01:00.0/power/runtime_status"
  echo 'ThinkPad P1 Gen 4i' >"$fixture/dmi/product_version"
  echo Mains >"$fixture/supplies/AC/type"
  echo 1 >"$fixture/supplies/AC/online"
  echo DP-5 >"$fixture/dgpu-display"
  export SYS_PCI=$fixture/pci NVIDIA_PCI_CACHE=$fixture/nvidia-pci NOVA_DMI_PATH=$fixture/dmi
  export NOVA_POWER_SUPPLY=$fixture/supplies NOVA_PORTABLE_MARKER=$fixture/portable
  export NOVA_POWER_CONFIG=/dev/null NOVA_POWER_CONFIG_D=$fixture/no-conf.d
  export NOVA_DGPU_DISPLAY=$fixture/dgpu-display POWER_SOURCE_STATE=$fixture/source
  stub bin/powerprofilesctl 'echo balanced'
  stub lib/nova-power "exec '$REPO_ROOT/src/power/bin/nova-power' \"\$@\""
}

@test "toggle: the display's row as nova power status names it" {
  real_power
  echo on >"$CARD"
  run toggle
  [ "$status" -eq 0 ]
  grep -qx 'nova-notification-send -u normal -g 󰢮 The discrete GPU stays on A display is plugged into it (DP-5): it stays on until that display is unplugged.' "$CALLS"
}

@test "no arguments: a display on the card, said in the terminal, and no switch" {
  real_power
  run "$SCRATCH/lib/nova-power-gpu" </dev/null
  [ "$status" -eq 1 ]
  [[ $output == *'A display is on the discrete GPU (DP-5).'*'It stays on while that display is plugged in.'* ]]
  fails grep -q 'pkexec\|sudo' "$CALLS"
}

@test "toggle: a dismissed authentication says nothing" {
  echo off >"$CARD"
  stub bin/pkexec 'exit 126'
  run toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$CARD")" = off ]
  fails grep -q nova-notification-send "$CALLS"
}

@test "toggle: on battery, the row after the card's does not kill it" {
  # awk leaving at the card's row closed the pipe; the draw row then died of
  # SIGPIPE, and pipefail with set -e ended the toggle at 141 before pkexec.
  echo on >"$CARD"
  SOURCE="battery (power-saver)" run toggle
  [ "$status" -eq 0 ]
  grep -qx "pkexec $NOVA_POWER_GPU_APPLY toggle" "$CALLS"
  [ "$(cat "$CARD")" = off ]
}
