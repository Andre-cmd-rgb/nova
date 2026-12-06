#!/usr/bin/env bats

# systemd's measurements into the TPM's PCRs run only with nova.tpm2 on the
# kernel command line, as the TPM key setup does: they are for secrets sealed
# to the TPM, which Nova seals none of, and three are on the way to the
# desktop (the P1's notes, fact 66). Read from an installed tree, against the
# units this machine's systemd ships.

load ../test_helper

setup() {
  setup_scratch
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-systemd >/dev/null
}

teardown() { teardown_scratch; }

# The condition the installed drop-ins put on a unit, one per line.
conditions() { # unit
  cat "$SCRATCH/root/usr/lib/systemd/system/$1.d/"*.conf 2>/dev/null |
    sed -n 's/^ConditionKernelCommandLine=//p'
}

@test "every measurement systemd ships waits for nova.tpm2" {
  local unit units=() missing=()
  for unit in /usr/lib/systemd/system/systemd-pcr*.service; do
    grep -qx 'ConditionSecurity=measured-os' "$unit" 2>/dev/null && units+=("${unit##*/}")
  done
  ((${#units[@]})) || needs "systemd's units"
  for unit in "${units[@]}"; do
    [ "$(conditions "$unit")" = nova.tpm2 ] || missing+=("$unit")
  done
  echo "without the condition: ${missing[*]}"
  [ "${#missing[@]}" -eq 0 ]
}

# mkinitcpio's add_systemd_unit takes <unit>.d/*.conf into the image with
# each unit, the exact name only: the initramfs' measurements are skipped too.
@test "the initramfs' measurements have their drop-ins by their own names" {
  local unit
  for unit in systemd-pcrphase-initrd.service systemd-pcrosseparator.service systemd-pcrnvdone.service; do
    [ "$(conditions "$unit")" = nova.tpm2 ]
  done
}

@test "the TPM's own units are left as systemd ships them" {
  [ -z "$(conditions systemd-tpm2-clear.service)" ]
  [ -z "$(conditions systemd-pcrextend@.service)" ]
}
