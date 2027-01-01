#!/usr/bin/env bats

# nova-network-band, the band Settings' Wi-Fi page shows and keeps: nmcli is a
# stub, wlan0 connected to $SCRATCH/ssid on the band of the line with a * in
# $SCRATCH/scan, through a profile whose band is $SCRATCH/band.

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls"
  mkdir -p "$SCRATCH/bin"
  printf '%s\n' ' :2412 MHz:Home' '*:5180 MHz:Home' ' :5955 MHz:Neighbour' ' :2437 MHz:Café:5G' >"$SCRATCH/scan"
  echo Home >"$SCRATCH/ssid"
  echo >"$SCRATCH/band"
  printf '%s\n' 'u-vpn:wireguard:wg0' 'u-home:802-11-wireless:wlan0' >"$SCRATCH/active"
  cat >"$SCRATCH/bin/nmcli" <<'STUB'
#!/bin/bash
[[ $1 == -e ]] && shift 2
case "$*" in
  "-g UUID,TYPE,DEVICE connection show --active") cat "$SCRATCH/active" ;;
  "-g 802-11-wireless.ssid,802-11-wireless.band connection show uuid u-home") cat "$SCRATCH/ssid" "$SCRATCH/band" ;;
  "-g IN-USE,FREQ,SSID device wifi list ifname wlan0 --rescan no") cat "$SCRATCH/scan" ;;
  "connection modify uuid u-home 802-11-wireless.band "*) echo "modify ${6:-}" >>"$CALLS"; echo "${6:-}" >"$SCRATCH/band" ;;
  "connection up uuid u-home") echo "up $(cat "$SCRATCH/band")" >>"$CALLS"; [[ ! -e $SCRATCH/up-fails-on-$(cat "$SCRATCH/band") ]] ;;
  *) echo "unexpected nmcli $*" >>"$CALLS"; exit 1 ;;
esac
STUB
  chmod +x "$SCRATCH/bin/nmcli"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

band() { "$REPO_ROOT/src/cli/bin/nova-network-band" "$@"; }

@test "the band in use, the bands the network answers on, and the one kept" {
  echo a >"$SCRATCH/band"
  run band
  [ "$status" -eq 0 ]
  [ "$output" = $'band\t5\navailable\t2.4 5\nselected\t5' ]
}

@test "a network with colons in its name is matched whole" {
  echo 'Café:5G' >"$SCRATCH/ssid"
  sed -i 's/^\*/ /; s/^ \(:2437\)/*\1/' "$SCRATCH/scan"
  run band
  [ "$output" = $'band\t2.4\navailable\t2.4\nselected\tauto' ]
}

@test "no Wi-Fi connected: nothing to say, and nothing to keep" {
  echo 'u-wire:802-3-ethernet:enp1s0' >"$SCRATCH/active"
  run band
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run band 5
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "a band the network does not answer on is refused" {
  run band 6
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "a band is kept and the connection brought up on it; auto lets it go" {
  band 2.4
  [ "$(cat "$CALLS")" = $'modify bg\nup bg' ]
  : >"$CALLS"
  band auto
  [ "$(cat "$CALLS")" = $'modify \nup ' ]
}

@test "the band already kept is left as it is" {
  echo a >"$SCRATCH/band"
  band 5
  [ ! -e "$CALLS" ]
}

@test "a connection that does not come up on the new band gets the old one back" {
  echo a >"$SCRATCH/band"
  touch "$SCRATCH/up-fails-on-bg"
  run band 2.4
  [ "$status" -eq 1 ]
  [ "$(cat "$CALLS")" = $'modify bg\nup bg\nmodify a\nup a' ]
}

@test "anything else is refused" {
  for args in 3 "5 6" auto6; do
    # shellcheck disable=SC2086 # the words of each case
    run band $args
    [ "$status" -eq 2 ]
  done
  [ ! -e "$CALLS" ]
}
