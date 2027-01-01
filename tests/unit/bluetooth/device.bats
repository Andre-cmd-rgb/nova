#!/usr/bin/env bats

# nova-bluetooth-device, from the Bluetooth panel: a pairing or a connection
# that fails says so in a notification, since nobody reads its stderr.
# bluetoothctl and the notification are stubs that log; the switch that has
# nova-sessiond's agent ask the pairing's questions is in a scratch runtime
# folder.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" STATE="$SCRATCH/state" NOVA_BLUETOOTH_POLL=0
  export XDG_RUNTIME_DIR="$SCRATCH/run" HYPRLAND_INSTANCE_SIGNATURE=test-session
  mkdir -p "$SCRATCH/bin" "$XDG_RUNTIME_DIR"
  : >"$STATE"
  # Powered and pairable; pair answers with $PAIR, connect with $CONNECT, and
  # info reports the link once a connect succeeded.
  cat >"$SCRATCH/bin/bluetoothctl" <<'STUB'
#!/bin/bash
echo "bluetoothctl $*" >>"$CALLS"
case $1 in
  show) printf 'Powered: yes\nPairable: yes\n' ;;
  pair)
    # What the agent is told while bluetoothctl pairs.
    cat "$XDG_RUNTIME_DIR/nova/bluetooth-pairing" >"$SCRATCH/switch" 2>/dev/null || true
    # A no on the card, and the agent takes the switch away.
    [[ -z ${NO:-} ]] || rm "$XDG_RUNTIME_DIR/nova/bluetooth-pairing"
    if [[ -n ${SLOW:-} ]]; then
      sleep 1
      grep -q "$2" "$XDG_RUNTIME_DIR/nova/bluetooth-pairing" || echo "lost $2" >>"$CALLS"
    fi
    echo "${PAIR_OUT:-}"
    exit "${PAIR:-0}"
    ;;
  connect) [[ ${CONNECT:-0} != 0 ]] || echo connected >"$STATE"; exit "${CONNECT:-0}" ;;
  info) printf '\tAlias: HD 450SE\n\tConnected: %s\n' "$(grep -q connected "$STATE" && echo yes || echo no)" ;;
esac
STUB
  printf '#!/bin/bash\necho "notify $*" >>"$CALLS"\n' >"$SCRATCH/bin/nova-notification-send"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

device() { "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" "$@" 00:1B:66:AA:BB:CC; }

@test "a pairing that works pairs, connects and says nothing" {
  run device pair
  [ "$status" -eq 0 ]
  grep -qx 'bluetoothctl connect 00:1B:66:AA:BB:CC' "$CALLS"
  fails grep -q '^notify' "$CALLS"
  # The agent was told this session and this device while it paired, and
  # is told no more once it is done.
  [ "$(cat "$SCRATCH/switch")" = "$(printf 'test-session\n00:1B:66:AA:BB:CC')" ]
  [ ! -e "$XDG_RUNTIME_DIR/nova/bluetooth-pairing" ]
}

@test "a refused pairing is named, and nothing is connected after it" {
  PAIR=1 PAIR_OUT='Failed to pair: org.bluez.Error.AuthenticationFailed' run device pair
  [ "$status" -eq 1 ]
  grep -q '^notify .*Could not pair with HD 450SE' "$CALLS"
  grep -q 'pairing mode' "$CALLS"
  fails grep -q 'bluetoothctl connect' "$CALLS"
  # The agent stops asking with the attempt.
  [ ! -e "$XDG_RUNTIME_DIR/nova/bluetooth-pairing" ]
}

@test "a pairing turned down on the card says nothing more" {
  # BlueZ's words for a no to a code to compare, and to one to type.
  for why in AuthenticationFailed AuthenticationCanceled; do
    : >"$CALLS"
    NO=1 PAIR=1 PAIR_OUT="Failed to pair: org.bluez.Error.$why" run device pair
    [ "$status" -eq 1 ]
    fails grep -q '^notify' "$CALLS"
    fails grep -q 'bluetoothctl connect' "$CALLS"
  done
}

@test "a pairing turned down on the other device is named" {
  # Its words for a device that hangs up, and for one that says no.
  for why in AuthenticationCanceled AuthenticationRejected; do
    : >"$CALLS"
    PAIR=1 PAIR_OUT="Failed to pair: org.bluez.Error.$why" run device pair
    [ "$status" -eq 1 ]
    grep -q '^notify .*Could not pair with HD 450SE' "$CALLS"
  done
}

@test "a device picked while another pairs waits for its turn" {
  for device in 00:1B:66:AA:BB:CC 00:1B:66:AA:BB:DD; do
    SLOW=1 "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" pair "$device" &
  done
  wait
  [ "$(grep -c '^bluetoothctl pair' "$CALLS")" -eq 2 ]
  # The agent had each one's name for as long as it paired.
  fails grep '^lost' "$CALLS"
}

@test "a device paired already is connected, not reported" {
  PAIR=1 PAIR_OUT='Failed to pair: org.bluez.Error.AlreadyExists' run device pair
  [ "$status" -eq 0 ]
  fails grep -q '^notify' "$CALLS"
}

@test "a connection that does not come up is named" {
  CONNECT=1 run device connect
  [ "$status" -eq 1 ]
  grep -q '^notify .*Could not connect to HD 450SE' "$CALLS"
}

@test "for the menu, what went wrong comes in two lines and no notification" {
  CONNECT=1 run "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" --quiet connect 00:1B:66:AA:BB:CC
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = 'Could not connect to HD 450SE' ]
  fails grep -q '^notify' "$CALLS"
  # Turned down by the user, there is nothing to say.
  NO=1 PAIR=1 PAIR_OUT='Failed to pair: org.bluez.Error.AuthenticationFailed' \
    run "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" --quiet pair 00:1B:66:AA:BB:CC
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "a menu closed meanwhile leaves the word to a notification" {
  exec {gone}> >(:)
  sleep 0.2
  CONNECT=1 fails "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" --quiet connect 00:1B:66:AA:BB:CC 2>&"$gone"
  exec {gone}>&-
  grep -q '^notify .*Could not connect to HD 450SE' "$CALLS"
}

@test "disconnect drops the link; forget drops it and removes the device" {
  device disconnect
  [ "$(cat "$CALLS")" = 'bluetoothctl disconnect 00:1B:66:AA:BB:CC' ]
  : >"$CALLS"
  device forget
  [ "$(grep -v show "$CALLS")" = $'bluetoothctl disconnect 00:1B:66:AA:BB:CC\nbluetoothctl remove 00:1B:66:AA:BB:CC' ]
}

@test "anything but an action and an address is refused" {
  run "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" connect not-an-address
  [ "$status" -eq 2 ]
  run "$REPO_ROOT/src/cli/bin/nova-bluetooth-device" rename 00:1B:66:AA:BB:CC
  [ "$status" -eq 2 ]
  [ ! -s "$CALLS" ]
}
