#!/usr/bin/env bats

# A display on a discrete card nova-power takes off the bus (the ThinkPad P1
# Gen 4i's, fact 62): the udev rules that run nova-power when one is plugged
# in or out, and that give the card's node to the seat once nova-power has
# found one, read the same files nova-power writes. The two that run it
# follow the policy by its own record, not by a model's name.

load ../test_helper

POWER=$REPO_ROOT/src/power/bin/nova-power
NO_SEAT=$REPO_ROOT/src/power/udev/72-nova-dgpu-no-seat.rules
PLUG=$REPO_ROOT/src/power/udev/99-nova-power.rules

setup() { setup_scratch; }

teardown() { teardown_scratch; }

# A file's rules as udev reads them: comments out, continued lines joined.
rules() { sed -e '/^#/d' -e ':a' -e '/\\$/{N;s/\\\n *//;ba}' "$1" | sed '/^$/d'; }

# nova-power's default for one of its /run paths: the file root uses.
power_path() {
  sed -nE -e "s|^$1=\\\$\\{$1:-(/run/[^}]*)\\}$|\\1|p" -e "s|^$1=(/run/[^ ]*)$|\\1|p" "$POWER"
}

@test "the rules: udev reads them" {
  command -v udevadm >/dev/null || needs udevadm
  udevadm verify --help >/dev/null 2>&1 || needs "udevadm verify (systemd 253 or later)"
  run udevadm verify --no-style "$NO_SEAT" "$PLUG"
  [ "$status" -eq 0 ]
}

@test "the card's node is the seat's only while nova-power's record of a display on it is there" {
  local record
  record=$(power_path DGPU_DISPLAY)
  [ "$record" = /run/nova-power.dgpu-display ]
  run rules "$NO_SEAT"
  [ "${#lines[@]}" -eq 1 ]
  [[ ${lines[0]} == *'ATTRS{vendor}=="0x10de"'* ]]
  [[ ${lines[0]} == *"TEST!=\"$record\""*'TAG-="seat", TAG-="master-of-seat"' ]]
}

@test "a display plugged into or out of the card runs the GPU policy, and nova-power's own change does not" {
  local line event
  event=$(power_path DGPU_EVENT)
  [ "$event" = /run/nova-power.dgpu-event ]
  line=$(rules "$PLUG" | grep 'SUBSYSTEM=="drm"' | grep 'nova-power-gpu\.service')
  [[ $line == 'ACTION=="change", '* ]]
  [[ $line == *'ENV{HOTPLUG}=="1"'* ]]
  [[ $line == *'ATTRS{vendor}=="0x10de"'* ]]
  [[ $line == *"TEST==\"$(power_path POWER_SOURCE_STATE)\""* ]]
  [[ $line == *"RUN+=\"/usr/bin/touch $event\", RUN+=\"/usr/bin/systemctl --no-block start nova-power-gpu.service\"" ]]
  grep -qx 'ExecStart=/usr/lib/nova/bin/nova-power gpu-auto' "$REPO_ROOT/src/power/systemd/nova-power-gpu.service"
  # The seat's change is a trigger, which sets no HOTPLUG.
  grep -q 'udevadm trigger --settle --action=change "$card"' "$POWER"
}

@test "anything plugged into USB-C has the card come back to look, through the file nova-power reads" {
  local line look
  look=$(power_path DGPU_LOOK)
  [ "$look" = /run/nova-power.look ]
  line=$(rules "$PLUG" | grep 'SUBSYSTEM=="typec"')
  [[ $line == 'ACTION=="add", '* ]]
  [[ $line == *'ENV{DEVTYPE}=="typec_partner"'* ]]
  [[ $line == *"TEST==\"$(power_path POWER_SOURCE_STATE)\""* ]]
  [[ $line == *'RUN+="/usr/lib/nova/bin/nova-power look $devpath", RUN+="/usr/bin/systemctl --no-block start nova-power-gpu.service"' ]]
  # Which puts the device down for the look, with the event.
  sed -n '/^gpu_look_note() {/,/^}$/p' "$POWER" | grep -qxF '  printf '"'"'%s\n'"'"' "$1" >>"$DGPU_LOOK"'
  sed -n '/^gpu_look_note() {/,/^}$/p' "$POWER" | grep -qxF '  : >"$DGPU_EVENT"'
  sed -n '/^look)$/,/^  ;;$/p' "$POWER" | grep -q 'gpu_look_note "${2:-}" || die'
}

# A Thunderbolt dock's video can come up only once bolt has authorised the
# dock, after its USB-C plug's look found nothing: the authorisation is a
# look of its own. A trigger's "change" carries no AUTHORIZED, so it is none.
@test "a Thunderbolt device authorised has the card look again" {
  local line
  line=$(rules "$PLUG" | grep 'SUBSYSTEM=="thunderbolt"')
  [[ $line == 'ACTION=="change", '* ]]
  [[ $line == *'ENV{DEVTYPE}=="thunderbolt_device"'* ]]
  [[ $line == *'ENV{AUTHORIZED}=="1"'* ]]
  [[ $line == *"TEST==\"$(power_path POWER_SOURCE_STATE)\""* ]]
  [[ $line == *'RUN+="/usr/lib/nova/bin/nova-power look $devpath", RUN+="/usr/bin/systemctl --no-block start nova-power-gpu.service"' ]]
}

# A monitor nobody drives can drop its hotplug signal in its standby: the
# card stays while what the display came on is plugged in, and its unplug,
# a USB-C partner's or a Thunderbolt device's going, is an event, while
# nova-power has such a record.
@test "what a display came on, unplugged, has the GPU's run look again" {
  local line devices
  devices=$(power_path DGPU_DEVICES)
  [ "$devices" = /run/nova-power.dgpu-devices ]
  line=$(rules "$PLUG" | grep '^ACTION=="remove"')
  [[ $line == *'SUBSYSTEM=="typec|thunderbolt"'* ]]
  [[ $line == *'ENV{DEVTYPE}=="typec_partner|thunderbolt_device"'* ]]
  [[ $line == *"TEST==\"$devices\""* ]]
  [[ $line == *"RUN+=\"/usr/bin/touch $(power_path DGPU_EVENT)\", RUN+=\"/usr/bin/systemctl --no-block start nova-power-gpu.service\"" ]]
  [[ $line != *'[dmi/id]'* ]]
}

# A plug that lands while the GPU's run goes had its start merged into that
# run by systemd, and was lost (recheck163): the run takes the event's file
# as it starts, and the path unit runs it again while the file is there,
# after a run too. Enabled wherever the power units are, on the same model.
@test "an event that lands during a run is the next run's: the path unit runs it while the file is there" {
  local path=$REPO_ROOT/src/power/systemd/nova-power-gpu.path
  grep -qx "PathExists=$(power_path DGPU_EVENT)" "$path"
  grep -qx 'Unit=nova-power-gpu.service' "$path"
  [ "$(grep -c '^Path' "$path")" -eq 1 ]
  grep -q 'multi-user.target:nova-power-gpu.path' "$REPO_ROOT/src/power/install.mk"
  grep -qF '$(POWER_SRC)/systemd/*.path' "$REPO_ROOT/src/power/install.mk"
  [ "$(grep '^ConditionFirmware=' "$path")" = "$(grep '^ConditionFirmware=' "$REPO_ROOT/src/power/systemd/nova-power-gpu.service")" ]
  grep -qx 'ConditionPathExists=!/etc/nova/portable' "$path"
  # The run takes it first, every time: a file left would start it again
  # and again.
  grep -qx '  gpu_auto' "$POWER"
  sed -n '/^gpu_auto() {$/,/^}$/p' "$POWER" | grep -qx '    rm -f "$DGPU_EVENT"'
}

# The policy's record of the side it applied, which only a run of the policy
# writes, and the policy runs only where its units start (the model is theirs
# to name, and the seat rule's, which udev applies before any run).
@test "the display's rules run where the policy has run, and name no model" {
  local record lines_for_displays
  record=$(power_path POWER_SOURCE_STATE)
  [ "$record" = /run/nova-power.source ]
  # The GPU's: what starts its run. A display that comes or goes also runs
  # `nova-power display-changed`, for a desk's input on USB, which is the
  # policy's own and names the P1 as the charger rules do.
  lines_for_displays=$(rules "$PLUG" | grep -E 'SUBSYSTEM=="(drm|typec|thunderbolt|typec\|thunderbolt)"' | grep 'nova-power-gpu\.service')
  [ "$(wc -l <<<"$lines_for_displays")" -eq 4 ]
  [[ $lines_for_displays != *'[dmi/id]'* ]]
  # Written only by a run of the policy, which refuses on any other machine.
  grep -qF 'printf '"'"'%s\n'"'"' "$1" >"$POWER_SOURCE_STATE.tmp"' "$POWER"
  grep -qx '  policy_machine ||' "$POWER"
}

@test "the seat rule is for the P1 the GPU policy's units start on" {
  local unit_fields rule_fields
  rule_fields=$(cat "$NO_SEAT" | grep -o 'ATTR{\[dmi/id\][a-z_]*}=="[^"]*"' |
    sed -E 's/ATTR\{\[dmi\/id\]([a-z_]*)\}=="(.*)"/\1=\2/' | sort -u)
  unit_fields=$(sed -nE 's/^ConditionFirmware=smbios-field\(([a-z_]+) \$?= "(.*)"\)$/\1=\2/p' \
    "$REPO_ROOT/src/power/systemd/nova-power-gpu.service")
  [ "$rule_fields" = "$unit_fields" ]
}

# nova-power runs as root, from udev and systemd: a record named by the
# environment would be a file root reads and writes, and the seat's tag and
# the desktop's start go by these. As root, its own in /run alone; a test,
# which is never root, names its own by their NOVA_ names, as for the
# configuration (power-status.bats has status read one).
@test "the display's files: root's own as root, a test's only by their NOVA_ names" {
  local name
  for name in DGPU_DISPLAY DGPU_LOOK DGPU_HELD DGPU_EVENT DGPU_UNSETTLED DGPU_DEVICES; do
    [[ $(power_path "$name") == /run/nova-power.* ]]
    grep -qxF "((EUID == 0)) || $name=\${NOVA_$name:-\$$name}" "$POWER"
  done
  fails grep -nE '\$\{DGPU_[A-Z_]*:-' "$POWER"
}

# The desktop that started with the card for a display holds it until
# logout: the GPU's run comes when its compositor ends, by an event, not
# every two minutes all session (recheck163). The wait is nova-power's own
# command, a template's instance for the PID, enabled by nothing.
@test "a card the desktop holds is tried again when the desktop ends, not on a clock" {
  local unit=$REPO_ROOT/src/power/systemd/nova-power-gpu-logout@.service
  grep -qx 'ExecStart=/usr/lib/nova/bin/nova-power gpu-wait %i' "$unit"
  fails grep -q '^Type=oneshot' "$unit"
  fails grep -q '^\[Install\]' "$unit"
  fails grep -q 'nova-power-gpu-logout' "$REPO_ROOT/src/power/install.mk"
  [ "$(grep '^ConditionFirmware=' "$unit")" = "$(grep '^ConditionFirmware=' "$REPO_ROOT/src/power/systemd/nova-power-gpu.service")" ]
  sed -n '/^gpu_retry_at_logout() {/,/^}$/p' "$POWER" | grep -qF 'systemctl start --no-block "nova-power-gpu-logout@$1.service"'
  sed -n '/^gpu_wait() {/,/^}$/p' "$POWER" | grep -qxF '  waitpid --exited "$1" >/dev/null 2>&1 || return 1'
  sed -n '/^gpu-wait)$/,/^  ;;$/p' "$POWER" | grep -q 'gpu_wait "${2:-}" || die'
}

# nova-power's look at the card's connectors, as root, run here by its own
# functions: as_root and the card's readiness answered yes, fuser a stub that
# names a holder of the card's display node when HOLDER is set. A probe is
# "detect" written into a connector's status, as the kernel takes it.
connectors_looked_at() {
  local bin=$SCRATCH/bin card=$SCRATCH/sys/0000:01:00.0/drm/card0
  mkdir -p "$bin" "$card/card0-DP-5" "$card/card0-HDMI-A-2" "$SCRATCH/dev/dri"
  : >"$SCRATCH/dev/dri/card0"
  printf '#!/bin/bash\n[[ -z ${HOLDER:-} ]] || echo "$HOLDER"\n' >"$bin/fuser"
  chmod +x "$bin/fuser"
  echo connected >"$card/card0-DP-5/status"
  printf '\x00\xff\xff\xff\xff\xff\xff\x00' >"$card/card0-DP-5/edid"
  echo disconnected >"$card/card0-HDMI-A-2/status"
  (
    PATH=$bin:$PATH SYS_PCI=$SCRATCH/sys DEV_DRI=$SCRATCH/dev/dri
    NVIDIA_PCI=0000:01:00.0 GPU_PROBE=1
    eval "$(sed -n -e '/^gpu_drm_nodes() {/,/^}$/p' -e '/^holders_of() {/,/^}$/p' \
      -e '/^gpu_connector_probe() /p' -e '/^gpu_kms_held() {/,/^}$/p' \
      -e '/^gpu_displays() {/,/^}$/p' -e '/^external_display_connected() {/,/^}$/p' "$POWER")"
    as_root() { true; }
    gpu_card_ready() { true; }
    gpu_displays
  )
}

@test "the card's connectors are asked first, unless the desktop holds its display node" {
  run connectors_looked_at
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/sys/0000:01:00.0/drm/card0/card0-DP-5/status")" = detect ]
  [ "$(cat "$SCRATCH/sys/0000:01:00.0/drm/card0/card0-HDMI-A-2/status")" = detect ]
}

# A desktop holding the card asks the connectors itself at every plug, and our
# probe, waiting behind its change of mode, held up that change's completion
# for nvidia-drm's 3 s timeout and failed sleeps (gpu_displays).
@test "a desktop holding the card's display node: its connectors read as they are, not asked" {
  HOLDER=1628 run connectors_looked_at
  [ "$status" -eq 0 ]
  [ "$output" = DP-5 ]
  [ "$(cat "$SCRATCH/sys/0000:01:00.0/drm/card0/card0-DP-5/status")" = connected ]
  [ "$(cat "$SCRATCH/sys/0000:01:00.0/drm/card0/card0-HDMI-A-2/status")" = disconnected ]
}
