#!/usr/bin/env bats

# nova-network-status, for Settings' Wi-Fi page: the link the computer is
# online through. ip is a stub that prints $SCRATCH/routes and, for a device,
# an address, nmcli one that has its DNS servers; /sys is a folder of the
# test's.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_SYS="$SCRATCH/sys"
  mkdir -p "$SCRATCH/bin" "$NOVA_SYS"/class/net/{wlan0/phy80211,wlan0/device,enp1s0/device,wg0}
  cat >"$SCRATCH/bin/ip" <<'STUB'
#!/bin/bash
case "$*" in
  "-4 route show default") cat "$SCRATCH/routes" ;;
  "-6 route show default") cat "$SCRATCH/routes6" 2>/dev/null ;;
  "-4 -o address show dev "*) echo "3: $6    inet 192.168.1.5/24 brd 192.168.1.255 scope global dynamic $6" ;;
  "-6 -o address show dev "*) echo "3: $6    inet6 2001:db8::5/64 scope global dynamic" ;;
esac
STUB
  cat >"$SCRATCH/bin/nmcli" <<'STUB'
#!/bin/bash
[[ "$*" == "-e no -g IP4.DNS,IP6.DNS device show "* ]] && printf '192.168.1.1 | 9.9.9.9#dns.quad9.net\n2001:db8::53\n'
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

status_of() { "$REPO_ROOT/src/cli/bin/nova-network-status" --verbose; }

@test "the link, its address, its gateway and its DNS servers" {
  echo 'default via 192.168.1.1 dev wlan0 proto dhcp src 192.168.1.5 metric 600' >"$SCRATCH/routes"
  run status_of
  [ "$output" = $'iface\twlan0\ntype\twifi\nip\t192.168.1.5\ngateway\t192.168.1.1\ndns\t192.168.1.1 9.9.9.9 2001:db8::53' ]
}

@test "a cable, whose route comes first" {
  printf '%s\n' 'default via 10.0.0.1 dev enp1s0 metric 100' 'default via 192.168.1.1 dev wlan0 metric 600' >"$SCRATCH/routes"
  run status_of
  [[ $output == $'iface\tenp1s0\ntype\tethernet\n'* ]]
}

@test "a VPN is no link of its own: what it runs over is" {
  printf '%s\n' 'default dev wg0 proto static scope link metric 50' 'default via 192.168.1.1 dev wlan0 metric 600' >"$SCRATCH/routes"
  run status_of
  [[ $output == $'iface\twlan0\ntype\twifi\n'* ]]
}

@test "on IPv6 alone, its address" {
  : >"$SCRATCH/routes"
  echo 'default via fe80::1 dev wlan0 proto ra metric 600' >"$SCRATCH/routes6"
  run status_of
  [[ $output == *$'ip\t2001:db8::5\ngateway\tfe80::1\n'* ]]
}

@test "offline there is nothing to say" {
  : >"$SCRATCH/routes"
  run status_of
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
