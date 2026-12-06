#!/usr/bin/env bats

# nova-keyring-migrate against a real gnome-keyring, on a D-Bus session of
# its own and a scratch home: a keyring stored without a password moves into
# the password-encrypted login keyring.

load ../test_helper

setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-account --bins --example secret-lookup)
  fi
}

setup() {
  setup_scratch
  MIGRATE=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-keyring-migrate
  LOOKUP=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/examples/secret-lookup
  [[ -x $MIGRATE && -x $LOOKUP ]] || needs "cargo, to build nova-keyring-migrate and secret-lookup"
  export HOME=$SCRATCH/home
  export XDG_DATA_HOME=$HOME/.local/share XDG_STATE_HOME=$HOME/.local/state XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$XDG_DATA_HOME/keyrings" "$XDG_STATE_HOME/nova"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  # What an app finds: the default keyring's alias, and each Chrome item with
  # the folder it is in and its secret. Asked as an app asks, a property of
  # the service first (src/account/examples/secret-lookup.rs, and libsecret's
  # secret-tool): gnome-keyring now and then refuses a method that is a
  # client's first message, and busctl's one call always is.
  cat >"$SCRATCH/lookup" <<EOF
#!/bin/bash
"$LOOKUP" application chrome || exit
secret-tool search --all application chrome | sed -n 's/^secret = /secret: /p'
EOF
  chmod +x "$SCRATCH/lookup"
}

teardown() { teardown_scratch; }

# A keyring stored without a password: plain text, holding Chrome's key.
passwordless_keyring() {
  cat >"$XDG_DATA_HOME/keyrings/Default_keyring.keyring" <<'EOF'
[keyring]
display-name=Default keyring
ctime=0
mtime=0
lock-on-idle=false
lock-after=false

[1]
item-type=0
display-name=Chrome Safe Storage
secret=chrome-key
mtime=0
ctime=0

[1:attribute0]
name=application
type=string
value=chrome
EOF
  echo Default_keyring >"$XDG_DATA_HOME/keyrings/default"
}

# A session as the lock screen leaves it at the first unlock: the login keyring
# open with the password. Then the migration, and what an app finds after it.
first_unlock() {
  dbus-run-session -- bash -c '
    printf "a login password" | gnome-keyring-daemon --login >/dev/null 2>&1
    gnome-keyring-daemon --start --components=secrets >/dev/null 2>&1
    if [[ -n ${BEFORE:-} ]]; then "$BEFORE" || exit; fi
    "$1" || exit
    "$2"' _ "$MIGRATE" "$SCRATCH/lookup"
}

@test "the passwordless keyring, locked until asked, moves into the login keyring and is gone" {
  passwordless_keyring
  : >"$XDG_STATE_HOME/nova/keyring-migrate-pending"
  run first_unlock
  [ "$status" -eq 0 ]
  [[ $output == *"moved 1 secrets from 'Default_keyring' into login"* ]]
  [[ $output == *"default: /org/freedesktop/secrets/collection/login"* ]]
  [[ $output == *"item: /org/freedesktop/secrets/collection/login/"*"secret: chrome-key"* ]]
  [ ! -e "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" ]
  [ ! -e "$XDG_STATE_HOME/nova/keyring-migrate-pending" ]
}

@test "without the marker, the keyring is left as it is" {
  passwordless_keyring
  run first_unlock
  [ "$status" -eq 0 ]
  [[ $output != *moved* ]]
  [ -e "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" ]
}

# The login keyring the default already, with a Chrome key newer than the
# passwordless keyring's: the newer one is the one Chrome's passwords need.
@test "a secret the login keyring has, newer than the moved one's, is kept" {
  passwordless_keyring
  echo login >"$XDG_DATA_HOME/keyrings/default"
  cat >"$SCRATCH/newer" <<'EOF'
#!/bin/bash
printf newer-key | secret-tool store --label='Chrome Safe Storage' application chrome
EOF
  chmod +x "$SCRATCH/newer"
  : >"$XDG_STATE_HOME/nova/keyring-migrate-pending"
  BEFORE=$SCRATCH/newer run first_unlock
  [ "$status" -eq 0 ]
  [[ $output == *"moved 0 secrets"* ]]
  [[ $output == *"kept login's own 1"* ]]
  [[ $output == *"item: /org/freedesktop/secrets/collection/login/"*"secret: newer-key"* ]]
  [[ $output != *"chrome-key"* ]]
  [ ! -e "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" ]
}

# The login keyring the default, without the secret: nothing newer to keep,
# so the moved one is all there is of it.
@test "a secret the login keyring lacks moves, though login is the default" {
  passwordless_keyring
  echo login >"$XDG_DATA_HOME/keyrings/default"
  : >"$XDG_STATE_HOME/nova/keyring-migrate-pending"
  run first_unlock
  [ "$status" -eq 0 ]
  [[ $output == *"moved 1 secrets from 'Default_keyring' into login"* ]]
  [[ $output != *"kept login's own"* ]]
  [[ $output == *"item: /org/freedesktop/secrets/collection/login/"*"secret: chrome-key"* ]]
  [ ! -e "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" ]
}

# gnome-keyring names a keyring's object after its file, every byte but
# letters and digits escaped.
@test "a keyring named with a space and an accent is found and moved" {
  passwordless_keyring
  mv "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" "$XDG_DATA_HOME/keyrings/clé 1.keyring"
  echo 'clé 1' >"$XDG_DATA_HOME/keyrings/default"
  echo 'clé 1' >"$XDG_STATE_HOME/nova/keyring-migrate-pending"
  run first_unlock
  [ "$status" -eq 0 ]
  [[ $output == *"moved 1 secrets from 'clé 1' into login"* ]]
  [ ! -e "$XDG_DATA_HOME/keyrings/clé 1.keyring" ]
}

@test "a marker naming a keyring that is not there is let go, and nothing moves" {
  passwordless_keyring
  echo Other_keyring >"$XDG_STATE_HOME/nova/keyring-migrate-pending"
  run first_unlock
  [ "$status" -eq 0 ]
  [[ $output == *"no keyring 'Other_keyring', nothing to move"* ]]
  [ ! -e "$XDG_STATE_HOME/nova/keyring-migrate-pending" ]
  [ -e "$XDG_DATA_HOME/keyrings/Default_keyring.keyring" ]
}

# --check-login, as nova-session-first-unlock asks after the first unlock: in
# the session the lock screen leaves, the login keyring open; then in a later
# one whose gnome-keyring had no password, where that keyring stays locked.
@test "--check-login passes for an open login keyring, and fails for a locked one" {
  run dbus-run-session -- bash -c '
    printf "a login password" | gnome-keyring-daemon --login >/dev/null 2>&1
    gnome-keyring-daemon --start --components=secrets >/dev/null 2>&1
    "$1" --check-login' _ "$MIGRATE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -e "$XDG_DATA_HOME/keyrings/login.keyring" ]
  export XDG_RUNTIME_DIR=$SCRATCH/run-later
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  run dbus-run-session -- bash -c '
    gnome-keyring-daemon --start --components=secrets >/dev/null 2>&1
    "$1" --check-login' _ "$MIGRATE"
  [ "$status" -eq 1 ]
  [ "$output" = "nova-keyring-migrate: the login keyring is locked" ]
}
