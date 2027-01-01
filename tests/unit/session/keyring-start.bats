#!/usr/bin/env bats

# nova-keyring-start opens the store this computer has: KWallet when the
# login started it, gnome-keyring when that is the one installed, KWallet by
# name when nothing else would start it.

load ../test_helper

setup() {
  setup_scratch
  export CALLS=$SCRATCH/calls NOVA_DBUS_SERVICES=$SCRATCH/services NOVA_KWALLET_INIT=$SCRATCH/pam_kwallet_init
  unset PAM_KWALLET5_LOGIN
  mkdir -p "$SCRATCH/bin" "$NOVA_DBUS_SERVICES"
  printf '#!/bin/bash\necho "busctl ${*: -4}" >>"$CALLS"\n' >"$SCRATCH/bin/busctl"
  # kwallet-pam's own, as it is.
  cat >"$NOVA_KWALLET_INIT" <<'STUB'
#!/bin/sh
env | socat STDIN UNIX-CONNECT:$PAM_KWALLET5_LOGIN
STUB
  printf '#!/bin/bash\necho "gdbus $*" >>"$CALLS"\nexit 1\n' >"$SCRATCH/bin/gdbus"
  chmod +x "$SCRATCH/bin/"* "$NOVA_KWALLET_INIT"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  [[ -z ${wallet:-} ]] || kill "$wallet" 2>/dev/null || true
  teardown_scratch
}

start() { "$REPO_ROOT/src/account/nova-keyring-start"; }
has() { : >"$NOVA_DBUS_SERVICES/$1.service"; }

# ksecretd as pam_kwallet5 leaves it: waiting for the session's environment.
waiting_wallet() {
  socat -u "UNIX-LISTEN:$XDG_RUNTIME_DIR/kwallet5.socket" "CREATE:$SCRATCH/environment" &
  wallet=$!
  for _ in $(seq 100); do
    [[ -S $XDG_RUNTIME_DIR/kwallet5.socket ]] && return
    sleep 0.05
  done
  return 1
}

@test "KWallet, started by the login, is given the session's environment" {
  waiting_wallet
  has org.kde.secretservicecompat
  WAYLAND_DISPLAY=wayland-nova run start
  [ "$status" -eq 0 ]
  wait "$wallet"
  grep -qx 'WAYLAND_DISPLAY=wayland-nova' "$SCRATCH/environment"
  [ ! -e "$CALLS" ]
}

@test "where gnome-keyring is too, KWallet is waited for, and one that never comes holds up nothing" {
  waiting_wallet
  has org.kde.secretservicecompat
  has org.freedesktop.secrets
  run start
  [ "$status" -eq 0 ]
  wait "$wallet"
  [ "$(cat "$CALLS")" = "gdbus wait --session --timeout 5 org.kde.secretservicecompat" ]
}

@test "gnome-keyring is left to D-Bus, and KWallet beside it is not started" {
  has org.kde.secretservicecompat
  has org.freedesktop.secrets
  run start
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS" ]
}

@test "KWallet, when it is the only one, is started, also where an old login's socket was left" {
  has org.kde.secretservicecompat
  waiting_wallet
  kill -KILL "$wallet"
  wait "$wallet" || true
  [ -S "$XDG_RUNTIME_DIR/kwallet5.socket" ]
  run start
  [ "$status" -eq 0 ]
  grep -qx 'busctl StartServiceByName su org.kde.secretservicecompat 0' "$CALLS"
}

@test "a computer with no store says what is missing, and the session goes on" {
  run start
  [ "$status" -eq 0 ]
  [[ $output == *"no password store is installed"* ]]
}

# The first of the list that is installed is the one. KWallet's is on every
# computer with an app of KDE's, whichever store the login opened.
@test "Flatpak apps are sent to the store the others use" {
  grep -qx 'org.freedesktop.impl.portal.Secret=gnome-keyring;kwallet' "$REPO_ROOT/data/session/portals/nova-portals.conf"
}
