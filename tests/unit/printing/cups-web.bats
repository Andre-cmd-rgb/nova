#!/usr/bin/env bats

# nova-cups-web: CUPS's web pages off in cupsd.conf, every other line of it
# as it was, once, so pages turned back on by hand stay on; a cupsd running
# is asked to read its configuration again, and nothing is asked of one that
# does not run.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_CUPSD_CONF=$SCRATCH/cupsd.conf NOVA_STATE_DIR=$SCRATCH/state
  export CALLS=$SCRATCH/calls
  helper=$REPO_ROOT/data/printing/bin/nova-cups-web
  mkdir -p "$SCRATCH/bin"
  # is-active answers yes while $SCRATCH/cupsd-runs exists.
  cat >"$SCRATCH/bin/systemctl" <<'STUB'
#!/bin/bash
echo "systemctl $*" >>"$CALLS"
[[ $1 != is-active ]] || [[ -e ${CALLS%/*}/cupsd-runs ]]
STUB
  chmod +x "$SCRATCH/bin/systemctl"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# Arch's cupsd.conf, cut short, with an admin's own edit in it.
arch_conf() {
  printf '%s\n' 'LogLevel debug' 'Listen localhost:631' 'Browsing Yes' '# WebInterface: the web pages.' \
    'WebInterface Yes' 'IdleExitTimeout 60' '<Location />' '  Order allow,deny' '</Location>' >"$NOVA_CUPSD_CONF"
}

@test "Arch's WebInterface Yes becomes No, every other line as it was, the marker left" {
  arch_conf
  chmod 640 "$NOVA_CUPSD_CONF"
  "$helper"
  [ "$(cat "$NOVA_CUPSD_CONF")" = "$(printf '%s\n' 'LogLevel debug' 'Listen localhost:631' 'Browsing Yes' \
    '# WebInterface: the web pages.' 'WebInterface No' 'IdleExitTimeout 60' '<Location />' '  Order allow,deny' '</Location>')" ]
  [ "$(stat -c %a "$NOVA_CUPSD_CONF")" = 640 ]
  [ -e "$NOVA_STATE_DIR/cups-web-off" ]
}

@test "once: pages turned back on afterwards stay on" {
  arch_conf
  "$helper"
  sed -i 's/^WebInterface No$/WebInterface Yes/' "$NOVA_CUPSD_CONF"
  cp "$NOVA_CUPSD_CONF" "$SCRATCH/turned-back-on"
  "$helper"
  cmp "$SCRATCH/turned-back-on" "$NOVA_CUPSD_CONF"
}

@test "any case, indented, or said twice: every line says No; none at all gets one" {
  printf '%s\n' '  webinterface on' 'LogLevel warn' 'WEBINTERFACE yes' >"$NOVA_CUPSD_CONF"
  "$helper"
  [ "$(cat "$NOVA_CUPSD_CONF")" = "$(printf '%s\n' 'WebInterface No' 'LogLevel warn' 'WebInterface No')" ]
  rm "$NOVA_STATE_DIR/cups-web-off"
  printf 'LogLevel warn\n' >"$NOVA_CUPSD_CONF"
  "$helper"
  [ "$(grep -v '^#' "$NOVA_CUPSD_CONF" | grep -v '^$')" = "$(printf '%s\n' 'LogLevel warn' 'WebInterface No')" ]
}

@test "a cupsd running reads its configuration again; none running is left alone" {
  arch_conf
  "$helper"
  [ "$(cat "$CALLS")" = "systemctl is-active --quiet cups.service" ]
  rm "$NOVA_STATE_DIR/cups-web-off" "$CALLS"
  touch "$SCRATCH/cupsd-runs"
  "$helper"
  grep -qx "systemctl kill --kill-whom=main --signal=SIGHUP cups.service" "$CALLS"
}

@test "a symlinked cupsd.conf stays a link, its target edited" {
  arch_conf
  mv "$NOVA_CUPSD_CONF" "$SCRATCH/real.conf"
  chmod 640 "$SCRATCH/real.conf"
  ln -s real.conf "$NOVA_CUPSD_CONF"
  "$helper"
  [ -L "$NOVA_CUPSD_CONF" ]
  [ "$(readlink "$NOVA_CUPSD_CONF")" = real.conf ]
  grep -qx 'WebInterface No' "$SCRATCH/real.conf"
  ! grep -qx 'WebInterface Yes' "$SCRATCH/real.conf"
  [ "$(stat -c %a "$SCRATCH/real.conf")" = 640 ]
}

@test "no cupsd.conf yet: nothing written, nothing marked" {
  "$helper"
  [ ! -e "$NOVA_CUPSD_CONF" ]
  [ ! -e "$NOVA_STATE_DIR/cups-web-off" ]
}

@test "the hook runs it after every transaction with nova or cups" {
  hook=$REPO_ROOT/data/printing/hooks/50-nova-cups-web.hook
  grep -qx 'Target = nova' "$hook"
  grep -qx 'Target = cups' "$hook"
  grep -qx 'When = PostTransaction' "$hook"
  grep -qx 'Exec = /usr/lib/nova/bin/nova-cups-web' "$hook"
}

@test "cups.socket also listens on localhost:631, the addresses of Arch's Listen localhost:631, and is installed" {
  conf=$REPO_ROOT/data/printing/systemd/cups-socket.conf
  [ "$(grep -v '^#' "$conf")" = "$(printf '%s\n' '[Socket]' 'ListenStream=127.0.0.1:631' 'ListenStream=[::1]:631')" ]
  grep -q 'cups-socket.conf.*cups.socket.d/10-nova.conf' "$REPO_ROOT/data/printing/install.mk"
}
