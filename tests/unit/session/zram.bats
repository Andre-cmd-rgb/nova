#!/usr/bin/env bats

# Swap on zram, sized by memory (data/systemd/zram-generator.conf.d): as large
# as memory up to 16 GiB, where it squeezes a 16 GB laptop most, and no
# larger, as zram's table costs kernel memory for every page of the device.
# The size is zram-generator's own reading of Nova's file, against a /proc of
# the test's own (ZRAM_GENERATOR_ROOT).

load ../test_helper

setup() {
  setup_scratch
  install -Dm644 "$REPO_ROOT/data/systemd/zram-generator.conf.d/10-nova.conf" \
    "$SCRATCH/root/usr/lib/systemd/zram-generator.conf.d/10-nova.conf"
  mkdir -p "$SCRATCH/root/proc"
  : >"$SCRATCH/root/proc/cmdline"
}

teardown() { teardown_scratch; }

# The device's size in MiB for a computer with this much memory, in kB as
# /proc/meminfo has it.
zram_for() { # MemTotal-kB
  printf 'MemTotal:       %s kB\n' "$1" >"$SCRATCH/root/proc/meminfo"
  rm -rf "$SCRATCH/units"
  mkdir -p "$SCRATCH/units"/{normal,early,late}
  RUST_LOG=debug ZRAM_GENERATOR_ROOT=$SCRATCH/root /usr/lib/systemd/system-generators/zram-generator \
    "$SCRATCH/units/normal" "$SCRATCH/units/early" "$SCRATCH/units/late" 2>&1 |
    sed -n 's|.*/dev/zram0 with \([0-9]*\)MB.*|\1|p'
}

@test "zram: as large as memory up to 16 GiB, and 16 GiB above" {
  [ "$(zram_for 3999744)" = 3906 ]    # the install test's 4 GB
  [ "$(zram_for 15625000)" = 15258 ]  # a 16 GB laptop, less the GPU's share
  [ "$(zram_for 16777216)" = 16384 ]  # 16 GiB exactly
  [ "$(zram_for 32555100)" = 16384 ]  # the ThinkPad P1's 32 GB
  [ "$(zram_for 65000000)" = 16384 ]
}

@test "zram: zstd, ahead of the swap file" {
  zram_for 15625000 >/dev/null
  grep -qx 'Priority=100' "$SCRATCH/units/normal/dev-zram0.swap"
  grep -qx 'compression-algorithm = zstd' "$REPO_ROOT/data/systemd/zram-generator.conf.d/10-nova.conf"
}
