#!/usr/bin/env bats

# nova-network-status, the line the bar's network widget reads, against stubs
# of ip, nmcli and iw, and a /sys of the test's own (NOVA_SYS): a Wi-Fi card
# there, wltest0, and a wired device, entest0. Until 2026-12-05 the Wi-Fi tests
# took this computer's card, and skipped where there was none, as in CI.

load ../test_helper

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/bin" "$SCRATCH/sys/class/net/wltest0/wireless" "$SCRATCH/sys/class/net/entest0"
  echo 1000 >"$SCRATCH/sys/class/net/entest0/speed"
  echo full >"$SCRATCH/sys/class/net/entest0/duplex"
  export NOVA_SYS="$SCRATCH/sys" PATH="$SCRATCH/bin:$PATH"
  wifi=wltest0
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

route_via() { # device
  stub ip "[[ \$1 == route ]] && echo '1.1.1.1 via 192.168.1.1 dev $1 src 192.168.1.42 uid 1000'"
}

status() { "$REPO_ROOT/src/cli/bin/nova-network-status" "$@"; }

@test "a network whose name has a backslash and a colon is named whole" {
  route_via "$wifi"
  # -e no leaves the values as they are; -t would escape the : and the \.
  stub nmcli 'case "$*" in
    "-e no -g GENERAL.STATE,GENERAL.CONNECTION dev show "*) printf "100 (connected)\nCaf\\\\e:Gast\n" ;;
    *"dev wifi list"*) printf " :100\n*:77\n :55\n" ;;
  esac'
  stub iw 'printf "Connected to 00:11:22:33:44:55 (on x)\n\tSSID: Caf\\\\e:Gast\n\tfreq: 5745.0\n\tsignal: -60 dBm\n"'
  run status
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'wifi\tCaf\\e:Gast\t77\t5745.0')" ]
}

@test "Wi-Fi that is not connected yet is disconnected" {
  route_via "$wifi"
  stub nmcli 'printf "30 (disconnected)\n\n"'
  stub iw 'exit 1'
  run status
  [ "$output" = "$(printf 'disconnected\t\t\t')" ]
}

@test "a route through a wired device is ethernet, and none is disconnected" {
  route_via entest0
  run status
  [ "$output" = "$(printf 'ethernet\tentest0\t\t')" ]
  route_via lo
  run status
  [ "$output" = "$(printf 'ethernet\tlo\t\t')" ]
  stub ip 'exit 2'
  run status
  [ "$output" = "$(printf 'disconnected\t\t\t')" ]
}

@test "with no route out the verbose reading fails" {
  stub ip 'exit 2'
  run status --verbose
  [ "$status" -eq 1 ]
  run status --bogus
  [ "$status" -eq 2 ]
}

@test "a card iw says is not connected has no link to tell" {
  route_via "$wifi"
  stub iw 'echo "Not connected."'
  run status --verbose
  [ "$status" -eq 0 ]
  [[ $output == *$'type\twifi'* ]]
  [[ $output != *ssid* ]]
}

@test "a wired device's speed and duplex are its folder's in /sys" {
  route_via entest0
  run status --verbose
  [ "$status" -eq 0 ]
  [[ $output == *$'iface\tentest0\n'*$'type\tethernet\nspeed\t1000\nduplex\tfull' ]]
}
