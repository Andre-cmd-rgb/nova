#!/usr/bin/env bats

# nova-dns: whose DNS servers the network in use has, and the ones chosen set
# in its profile alone. nmcli is a stub: $SCRATCH/dns has the profile's
# servers, $SCRATCH/methods how it gets its addresses; what is set is noted
# in $CALLS.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls"
  mkdir -p "$SCRATCH/bin"
  printf 'auto\nauto\n' >"$SCRATCH/methods"
  printf '\n\n' >"$SCRATCH/dns"
  printf 'iface\twlan0\ntype\twifi\n' >"$SCRATCH/link"
  # shellcheck disable=SC2016 # expanded by the stub
  printf '#!/bin/bash\ncat "$SCRATCH/link"\n' >"$SCRATCH/bin/nova-network-status"
  cat >"$SCRATCH/bin/nmcli" <<'STUB'
#!/bin/bash
[[ $1 == -e ]] && shift 2
case "$*" in
  "-g GENERAL.CON-UUID device show wlan0") echo u-home ;;
  "-g ipv4.dns,ipv6.dns connection show uuid u-home") cat "$SCRATCH/dns" ;;
  "-g ipv4.method,ipv6.method connection show uuid u-home") cat "$SCRATCH/methods" ;;
  "connection modify uuid u-home "*) printf '%s\n' "${@:5}" >>"$CALLS" ;;
  "device reapply wlan0") echo reapply >>"$CALLS"; [[ ! -e $SCRATCH/no-reapply ]] ;;
  *) echo "nmcli $*" >>"$CALLS" ;;
esac
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

dns() { "$REPO_ROOT/src/cli/bin/nova-dns" "$@"; }

@test "the provider is told by the servers the network has" {
  [ "$(dns)" = DHCP ]
  printf '1.1.1.1#cloudflare-dns.com,1.0.0.1#cloudflare-dns.com\n\n' >"$SCRATCH/dns"
  [ "$(dns)" = Cloudflare ]
  printf '\n2001:4860:4860::8888\n' >"$SCRATCH/dns"
  [ "$(dns)" = Google ]
  printf '192.168.1.53\n\n' >"$SCRATCH/dns"
  [ "$(dns)" = Custom ]
}

@test "a provider's servers go in this network's profile, and it takes them as it is" {
  dns Cloudflare
  grep -qx '1.1.1.1#cloudflare-dns.com 1.0.0.1#cloudflare-dns.com' "$CALLS"
  grep -qx '2606:4700:4700::1111#cloudflare-dns.com 2606:4700:4700::1001#cloudflare-dns.com' "$CALLS"
  [ "$(grep -A1 -x 'ipv4.ignore-auto-dns' "$CALLS" | tail -n 1)" = yes ]
  [ "$(grep -A1 -x 'connection.dns-over-tls' "$CALLS" | tail -n 1)" = opportunistic ]
  [ "$(tail -n 1 "$CALLS")" = reapply ]
}

@test "the network's own servers come back" {
  dns DHCP
  [ "$(cat "$CALLS")" = $'ipv4.dns\n\nipv4.ignore-auto-dns\nno\nipv6.dns\n\nipv6.ignore-auto-dns\nno\nconnection.dns-over-tls\ndefault\nreapply' ]
}

@test "servers typed are sorted by family, and a family that is off gets none" {
  printf 'auto\ndisabled\n' >"$SCRATCH/methods"
  dns Custom 192.0.2.1 2001:db8::1
  grep -qx '192.0.2.1' "$CALLS"
  fails grep -q '^ipv6' "$CALLS"
}

@test "what is no address is refused, and nothing changed" {
  local server
  for server in example.org 1.2.3 '1.1.1.1;reboot' --help 1.1.1.1:53; do
    run dns Custom "$server"
    [ "$status" -eq 1 ]
    [[ $output == *'nothing was changed'* ]]
  done
  run dns Custom
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
}

@test "a network whose address is set by hand keeps its servers" {
  printf 'manual\nauto\n' >"$SCRATCH/methods"
  run dns DHCP
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "a link that cannot take them as it is comes up again" {
  touch "$SCRATCH/no-reapply"
  dns Google
  [ "$(tail -n 1 "$CALLS")" = 'nmcli connection up uuid u-home ifname wlan0' ]
}

@test "offline there is no network to set them for" {
  : >"$SCRATCH/link"
  [ "$(dns)" = DHCP ]
  run dns Google
  [ "$status" -eq 1 ]
  [[ $output == *'connect to a network first'* ]]
}
