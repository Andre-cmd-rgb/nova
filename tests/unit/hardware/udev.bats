#!/usr/bin/env bats

load ../test_helper

RULES="$REPO_ROOT/data/hardware/udev/80-nova-nvidia-sleep.rules"

# The rules as udev reads them: comments out, continued lines joined.
rules() { sed -e '/^#/d' -e ':a' -e '/\\$/{N;s/\\\n *//;ba}' "$RULES"; }

@test "the NVIDIA rules: udev reads them" {
  command -v udevadm >/dev/null || needs udevadm
  udevadm verify --help >/dev/null 2>&1 || needs "udevadm verify (systemd 253 or later)"
  run udevadm verify "$RULES"
  [ "$status" -eq 0 ]
}

@test "the NVIDIA rules: every line is for NVIDIA's functions on a laptop that is not the P1" {
  local line count=0
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    count=$((count + 1))
    [[ $line == *'SUBSYSTEM=="pci"'* ]]
    [[ $line == *'ATTR{vendor}=="0x10de"'* ]]
    [[ $line == *'ATTR{[dmi/id]chassis_type}=="8|9|10|14|30|31|32"'* ]]
    [[ $line == *'ATTR{[dmi/id]product_version}!="ThinkPad P1 Gen 4i"'* ]]
    [[ $line == *'TEST=="power/control"'* ]]
  done < <(rules)
  [ "$count" -eq 3 ]
}

# The rules leave the P1's card to Nova's power governor: they must name it
# by exactly the DMI fields its units start on, or a computer could have
# both or neither.
@test "the NVIDIA rules: the P1 they leave out is the one the power governor's units start on" {
  local unit rules_fields unit_fields
  rules_fields=$(rules | grep -o 'ATTR{\[dmi/id\][a-z_]*}!="[^"]*"' | sed -E 's/ATTR\{\[dmi\/id\]([a-z_]*)\}!="(.*)"/\1=\2/' | sort -u)
  [ -n "$rules_fields" ]
  for unit in nova-power.service nova-power.path nova-powerd.service nova-power-gpu.service nova-power-gpu.path nova-power-gpu-logout@.service nova-power-gpu.timer; do
    unit_fields=$(sed -nE 's/^ConditionFirmware=smbios-field\(([a-z_]+) \$?= "(.*)"\)$/\1=\2/p' "$REPO_ROOT/src/power/systemd/$unit" | sort -u)
    [ "$unit_fields" = "$rules_fields" ]
  done
}

@test "the NVIDIA rules: the card may sleep once its driver is bound, and is awake without one" {
  run rules
  [[ $output == *'ACTION=="bind"'*'ATTR{class}=="0x030000|0x030200"'*'ATTR{power/control}="auto"'* ]]
  [[ $output == *'ACTION=="unbind"'*'ATTR{class}=="0x030000|0x030200"'*'ATTR{power/control}="on"'* ]]
  [[ $output == *'ACTION=="add|bind"'*'ATTR{class}=="0x040300|0x0c0330|0x0c8000"'*'ATTR{power/control}="auto"'* ]]
}

@test "the NVIDIA rules: the chassis types are nova-hw-laptop's" {
  local types
  types=$(sed -n 's/^ *\([0-9 |]*\)) exit 0 ;;$/\1/p' "$REPO_ROOT/src/cli/bin/nova-hw-laptop" | tr -d ' ')
  [ "$types" = "8|9|10|14|30|31|32" ]
}

@test "install: the rules go where udev reads them, and not among the profiles" {
  local root=$BATS_TEST_TMPDIR/root rule
  make -s -C "$REPO_ROOT" DESTDIR="$root" install-hardware >/dev/null
  for rule in "$REPO_ROOT"/data/hardware/udev/*.rules; do
    [ -f "$root/usr/lib/udev/rules.d/${rule##*/}" ]
  done
  [ -z "$(find "$root/usr/share/nova/hardware" -name '*.rules')" ]
}

# A Thunderbolt or USB4 dock's PCIe (its USB, network and drives) is let
# through as it is plugged in only where the IOMMU fences the device in
# (docs/hardware.md, Docks and Thunderbolt); a dock's displays need none of
# it. The rule as udev reads it, and only that.
TB_RULES="$REPO_ROOT/data/hardware/udev/70-nova-thunderbolt.rules"

@test "the Thunderbolt rule: udev reads it" {
  command -v udevadm >/dev/null || needs udevadm
  udevadm verify --help >/dev/null 2>&1 || needs "udevadm verify (systemd 253 or later)"
  run udevadm verify "$TB_RULES"
  [ "$status" -eq 0 ]
}

@test "the Thunderbolt rule: a device not yet authorised, only as it comes, and only behind an IOMMU" {
  local lines
  lines=$(RULES=$TB_RULES rules | grep .)
  [ "$(wc -l <<<"$lines")" -eq 1 ]
  [[ $lines == 'ACTION=="add", '* ]]
  [[ $lines == *'SUBSYSTEM=="thunderbolt"'* ]]
  [[ $lines == *'ATTRS{iommu_dma_protection}=="1"'* ]]
  [[ $lines == *'ATTR{authorized}=="0"'* ]]
  [[ $lines == *', ATTR{authorized}="1"' ]]
  # Nothing else is set: no other level (2 is a secure key), no program run.
  [ "$(grep -oE '[^=!]=[^=]' <<<"$lines" | wc -l)" -eq 1 ]
  # The page says how to turn it off, by its name.
  grep -qF "/etc/udev/rules.d/${TB_RULES##*/}" "$REPO_ROOT/docs/hardware.md"
}

# The power policy's rules (src/power/udev): udev reads them, and a display
# connected or disconnected, a card's change event with HOTPLUG set, runs
# nova-power display-changed, which nova-power dispatches.
@test "the power rules: udev reads them, and a display that comes or goes runs display-changed" {
  local power=$REPO_ROOT/src/power/udev/99-nova-power.rules
  command -v udevadm >/dev/null || needs udevadm
  udevadm verify --help >/dev/null 2>&1 || needs "udevadm verify (systemd 253 or later)"
  run udevadm verify "$power"
  [ "$status" -eq 0 ]
  run sed -e '/^#/d' -e ':a' -e '/\\$/{N;s/\\\n *//;ba}' "$power"
  [[ $output == *'ACTION=="change", SUBSYSTEM=="drm", ENV{HOTPLUG}=="1", ATTR{[dmi/id]product_version}=="ThinkPad P1 Gen 4i", RUN+="/usr/lib/nova/bin/nova-power display-changed"'* ]]
  grep -qx 'display-changed)' "$REPO_ROOT/src/power/bin/nova-power"
}
