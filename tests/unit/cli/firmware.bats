#!/usr/bin/env bats

# nova-firmware-job: fwupd's updates for Settings → Software update, and its
# state file. fwupdmgr is the test's own: one device, whose update writes a
# quarter and waits until that is seen in the file.

load ../test_helper

setup() {
  setup_scratch
  export XDG_RUNTIME_DIR="$SCRATCH/run" PATH="$SCRATCH/bin:$PATH" CALLS="$SCRATCH/calls"
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  job="$REPO_ROOT/src/cli/bin/nova-firmware-job"
  state="$XDG_RUNTIME_DIR/nova/firmware.json"
  cat >"$SCRATCH/bin/fwupdmgr" <<'STUB'
#!/bin/bash
echo "$*" >>"$CALLS"
case $1 in
  refresh) exit "${REFRESH_STATUS:-0}" ;;
  get-updates)
    jq -cn --argjson flags "${FLAGS:-[]}" '{Devices: [{DeviceId: "abc123", Name: "System Firmware", Version: "1.0", Flags: $flags,
      Releases: [{Version: "2.0", Summary: "Security\nfixes"}]}, {DeviceId: "none", Name: "Nothing new"}]}'
    exit "${CHECK_STATUS:-0}" ;;
  get-devices) jq -cn --arg state "${UPDATE_STATE:-success}" '{Devices: [{DeviceId: "abc123", Flags: [], UpdateState: $state}]}' ;;
  --assume-yes)
    printf 'Writing: 25%%\r'
    for ((n = 0; n < 100; n++)); do
      ! jq -e '.running and .devices[0] == (.devices[0] | .progress = 25 | .status = "installing")' "$XDG_RUNTIME_DIR/nova/firmware.json" >/dev/null || { touch "$XDG_RUNTIME_DIR/seen"; break; }
      sleep 0.05
    done
    printf 'Writing: 100%%\n'
    [[ -z ${INSTALL_STATUS:-} ]] || echo "The battery is too low."
    exit "${INSTALL_STATUS:-0}" ;;
esac
STUB
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"$CALLS"\n' >"$SCRATCH/bin/systemd-run"
  # No unit runs.
  printf '#!/bin/bash\nexit 3\n' >"$SCRATCH/bin/systemctl"
  chmod +x "$SCRATCH/bin/"*
}

teardown() { teardown_scratch; }

@test "the work is a unit's, which goes on when Settings closes" {
  "$job" check
  "$job" install abc123
  [ "$(cat "$CALLS")" = "$(printf '%s\n' "--user --quiet --unit=nova-firmware-update --collect -- $job run check" \
    "--user --quiet --unit=nova-firmware-update --collect -- $job run install abc123")" ]
}

@test "a check lists what can be updated, offline too" {
  [ "$("$job" status)" = '{}' ]
  REFRESH_STATUS=1 FLAGS='["updatable","needs-reboot"]' run "$job" run check
  [ "$status" -eq 0 ]
  [ "$(jq -c . "$state")" = '{"devices":[{"id":"abc123","name":"System Firmware","current":"1.0","version":"2.0","summary":"Security fixes","needsReboot":true,"status":"available","progress":0}],"reboot":false,"running":false,"action":"check","error":"","checked":true}' ]
}

@test "fwupd's exit 2 is nothing to update; any other failure leaves the check to be made again" {
  CHECK_STATUS=2 "$job" run check
  [ "$(jq -c '[.devices, .checked, .running]' "$state")" = '[[],true,false]' ]
  mv "$state" "$SCRATCH/old"
  CHECK_STATUS=1 run "$job" run check
  [ "$status" -eq 1 ]
  [ "$(jq -c '[.checked, .running]' "$state")" = '[null,false]' ]
}

@test "an install says how far it is, and whether a restart finishes it" {
  "$job" run check
  "$job" run install abc123
  [ -e "$XDG_RUNTIME_DIR/seen" ]
  grep -qx -- '--assume-yes --no-reboot-check --no-unreported-check update abc123' "$CALLS"
  [ "$(jq -c '[.devices[0].status, .devices[0].progress, .reboot, .running]' "$state")" = '["installed",100,false,false]' ]
  # Written at the next start, as fwupd says it of the device afterwards.
  "$job" run check
  UPDATE_STATE=pending "$job" run install abc123
  [ "$(jq .reboot "$state")" = true ]
}

@test "a failure keeps fwupd's last words, and can be tried again" {
  "$job" run check
  INSTALL_STATUS=1 run "$job" run install abc123
  [ "$status" -eq 1 ]
  [ "$(jq -c '[.devices[0].status, .error, .reboot, .running]' "$state")" = '["failed","The battery is too low.",false,false]' ]
  "$job" run install abc123
  [ "$(jq -c '[.devices[0].status, .error]' "$state")" = '["installed",""]' ]
}

@test "a device the check did not list never reaches fwupd" {
  "$job" run check
  local id
  for id in def456 --help; do
    run "$job" run install "$id"
    [ "$status" -ne 0 ]
  done
  fails grep -q assume-yes "$CALLS"
  [ "$(jq .running "$state")" = false ]
}

@test "a job cut off is said as it is looked at again" {
  "$job" run check
  jq '.running = true' "$state" >"$SCRATCH/state"
  mv "$SCRATCH/state" "$state"
  run "$job" status
  [ "$(jq -c '[.running, .error]' <<<"$output")" = '[false,"The firmware update stopped."]' ]
}
