#!/usr/bin/env bats

# nova power run and prefer: a program on the discrete GPU, with what the
# session hides from everything else put back for it alone. The card's place
# on the bus is a folder in a scratch copy of sysfs.

load ../test_helper

setup() {
  setup_scratch
  export SYS_PCI=$SCRATCH/pci NVIDIA_PCI_CACHE=$SCRATCH/nvidia-pci
  export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json
  export __GLX_VENDOR_LIBRARY_NAME=mesa VK_LOADER_DRIVERS_DISABLE='*nvidia*' FLATPAK_GL_DRIVERS=default:host
  mkdir -p "$SYS_PCI"
  # The address the boot found, for a machine with no NVIDIA card of its own.
  echo 0000:01:00.0 >"$NVIDIA_PCI_CACHE"
  POWER=$REPO_ROOT/src/power/bin/nova-power
  SHOW='echo "${__NV_PRIME_RENDER_OFFLOAD:-}|${__GLX_VENDOR_LIBRARY_NAME:-}|${__EGL_VENDOR_LIBRARY_FILENAMES:-}|${VK_LOADER_DRIVERS_DISABLE:-}|${FLATPAK_GL_DRIVERS:-}|$*"'
}

teardown() { teardown_scratch; }

# The card at the address the boot kept, on the bus. nova-power looks for one
# in the scratch sysfs (SYS_PCI), never in this machine's.
card_on() { mkdir -p "$SYS_PCI/0000:01:00.0"; }

# A graphics card in the scratch sysfs: <address> <vendor>.
display() {
  mkdir -p "$SYS_PCI/$1"
  echo 0x030000 >"$SYS_PCI/$1/class"
  echo "$2" >"$SYS_PCI/$1/vendor"
}

@test "run: on the card, with NVIDIA's EGL and Vulkan back, and the arguments as given" {
  card_on
  run "$POWER" run bash -c "$SHOW" x 'two words'
  [ "$status" -eq 0 ]
  [ "$output" = "1|nvidia||||two words" ]
}

@test "run: with the card off the bus it says so and runs nothing" {
  run "$POWER" run touch "$SCRATCH/ran"
  [ "$status" -ne 0 ]
  [[ $output == *"off the bus"* ]]
  [ ! -e "$SCRATCH/ran" ]
}

@test "prefer: on the card while it is on the bus, else as it is" {
  run "$POWER" prefer bash -c "$SHOW" x one
  [ "$status" -eq 0 ]
  [ "$output" = "|mesa|/usr/share/glvnd/egl_vendor.d/50_mesa.json|*nvidia*|default:host|one" ]
  card_on
  run "$POWER" prefer bash -c "$SHOW" x one
  [ "$output" = "1|nvidia||||one" ]
}

@test "prefer and run need no root, and a program" {
  run "$POWER" prefer
  [ "$status" -eq 2 ]
  [[ $output == *"prefer needs a program"* ]]
  [[ $output != *root* ]]
  run "$POWER" run
  [ "$status" -eq 2 ]
  [ "$output" = "nova-power: run needs a program: nova power run <program> [args...]" ]
}

# A laptop with an AMD (or Intel Arc) card beside its integrated graphics, as
# a Framework 16's: the panel is on the integrated one, which Mesa takes
# unless told; DRI_PRIME=1 offloads to the other. A desktop's screens are on
# its discrete card, so there it runs as it is.
@test "prefer: with no NVIDIA card, a laptop's second card by Mesa's offload; a desktop's as it is" {
  rm "$NVIDIA_PCI_CACHE"
  export NOVA_LID_PATH=$SCRATCH/lid NOVA_DMI_PATH=$SCRATCH/dmi
  mkdir -p "$NOVA_LID_PATH" "$NOVA_DMI_PATH"
  printf '#!/bin/bash\nexec %q "$@"\n' "$REPO_ROOT/src/cli/bin/nova-hw-laptop" >"$SCRATCH/nova-hw-laptop"
  chmod +x "$SCRATCH/nova-hw-laptop"
  local show='echo "${DRI_PRIME:-none}|$*"'
  display 0000:c1:00.0 0x1002
  echo 10 >"$NOVA_DMI_PATH/chassis_type"
  run env PATH="$SCRATCH:$PATH" "$POWER" prefer bash -c "$show" x one
  [ "$output" = "none|one" ]
  display 0000:03:00.0 0x1002
  run env PATH="$SCRATCH:$PATH" "$POWER" prefer bash -c "$show" x one
  [ "$output" = "1|one" ]
  # The same two cards in a desktop.
  echo 3 >"$NOVA_DMI_PATH/chassis_type"
  run env PATH="$SCRATCH:$PATH" "$POWER" prefer bash -c "$show" x one
  [ "$output" = "none|one" ]
}
