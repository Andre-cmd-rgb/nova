#!/usr/bin/env bats
# Facts about the hardware kept in more than one file, where one file cannot
# use another's: a package's scriptlet that may be installed without Nova's
# helpers, the installer on the stick, nova doctor beside nova-hw-packages,
# the session's Lua. Each copy says where the others are; this keeps them
# alike, so a change to one fails here until every one has it.

load ../test_helper

words() { tr -s ' \t' '\n' | sed '/^$/d' | sort; }

# x86-64-v3's CPU flags: the installer picks linux-nova by them, the nova
# package's hook refuses linux-nova without them, and linux-nova's own
# scriptlet warns without them.
@test "x86-64-v3's flags are one list in the installer, the boot hook and linux-nova's scriptlet" {
  local installer hook scriptlet
  installer=$(sed -n '/^cpu_has_x86_64_v3() {/,/^}/s/^  for f in \(.*\); do$/\1/p' "$REPO_ROOT/installer/install-machine.bash" | words)
  hook=$(sed -n 's/^required=(\(.*\))$/\1/p' "$REPO_ROOT/data/boot/bin/nova-boot-cpu-check" | words)
  scriptlet=$(sed -n 's/^  for f in \(.*\); do$/\1/p' "$REPO_ROOT/packaging/linux-nova/linux-nova.install" | words)
  [ -n "$installer" ]
  [ "$installer" = "$hook" ]
  [ "$installer" = "$scriptlet" ]
  # psABI's x86-64-v3, beyond v2 (which every CPU with AVX2 has): AVX, AVX2,
  # BMI1, BMI2, F16C, FMA, LZCNT (the kernel's abm), MOVBE and XSAVE.
  [ "$installer" = "$(words <<<'avx avx2 bmi1 bmi2 f16c fma abm movbe xsave')" ]
}

# An Intel MIPI camera: nova-hw-packages installs its packages by its device
# id, and nova doctor looks for its video device and those packages.
@test "the Intel camera's device ids and packages are one list in nova-hw-packages and nova doctor" {
  local file ids=() packages=()
  for file in "$REPO_ROOT/data/hardware/bin/nova-hw-packages" "$REPO_ROOT/src/cli/bin/nova-doctor"; do
    ids+=("$(sed -n 's/^IPU_IDS="\(.*\)"$/\1/p' "$file" | words)")
    packages+=("$(sed -n 's/^CAMERA_IPU=(\(.*\))$/\1/p' "$file" | words)")
  done
  [ -n "${ids[0]}" ] && [ -n "${packages[0]}" ]
  [ "${ids[0]}" = "${ids[1]}" ]
  [ "${packages[0]}" = "${packages[1]}" ]
  # And nova doctor names no camera package but through its list.
  fails grep -qE 'pacman -[ST] [^"$]*libcamera' "$REPO_ROOT/src/cli/bin/nova-doctor"
}

# Which NVIDIA cards NVIDIA's open modules drive: from Turing on. The
# installer's drivers, nova doctor's advice and the session's video decoding
# split the cards there.
@test "Turing's first device id is one in nova-hw-packages, nova doctor and the session's gpu.lua" {
  local packages doctor lua
  packages=$(sed -n 's/^TURING=\(0x[0-9a-f]*\)$/\1/p' "$REPO_ROOT/data/hardware/bin/nova-hw-packages")
  doctor=$(sed -n 's/^TURING=\(0x[0-9a-f]*\)$/\1/p' "$REPO_ROOT/src/cli/bin/nova-doctor")
  lua=$(sed -n 's/^ *if id >= \(0x[0-9a-f]*\) then$/\1/p' "$REPO_ROOT/data/hypr/gpu.lua")
  [ -n "$packages" ]
  [ "$packages" = "$doctor" ]
  [ "$packages" = "$lua" ]
  # nova doctor compares by the name alone.
  fails grep -q "$packages" <(grep -v '^TURING=\|^#' "$REPO_ROOT/src/cli/bin/nova-doctor")
}
