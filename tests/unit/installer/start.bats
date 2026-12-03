#!/usr/bin/env bats

# The stick's first console: the Wi-Fi networks as iwd lists them, and joining
# one from its screen.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_INSTALLER_SHARE="$REPO_ROOT/installer"
  export NOVA_IWD_DIR="$SCRATCH/iwd"
  # No network interfaces but the tests' own, never this computer's.
  export NOVA_NET_DIR="$SCRATCH/net"
  mkdir -p "$NOVA_NET_DIR"
  # shellcheck source=/dev/null
  source "$REPO_ROOT/installer/iso/airootfs/usr/local/bin/nova-install-start"
  sleep() { :; }
  rfkill() { :; }
  # Never this computer's logind: the command runs, and what it was held
  # with is written down.
  systemd-inhibit() {
    echo "systemd-inhibit $*" >>"$SCRATCH/inhibited"
    while (($#)) && [[ $1 == --* ]]; do shift; done
    (($# == 0)) || "$@"
  }
}

teardown() { teardown_scratch; }

# What `iwctl station wlan0 get-networks` prints, colours and all.
IWCTL_LIST=$'\n'$'\e[1;90m                               Available networks                             \e[0m\n'\
$'--------------------------------------------------------------------------------\n'\
$'\e[1;90m      Network name                      Security            Signal\e[0m\n'\
$'--------------------------------------------------------------------------------\n'\
$'  \e[1;90m> \e[0m  Home  Wi-Fi                       psk                 \e[1;90m****\e[0m\n'\
$'      Cafe                              open                \e[1;90m***\e[0m*\n'\
$'      eduroam                           8021x               **\n'

@test "wifi_networks: names with spaces, the joined one marked, enterprise ones left out" {
  iwctl() { printf '%s' "$IWCTL_LIST"; }
  run wifi_networks wlan0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'Home  Wi-Fi\tpsk' ]
  [ "${lines[1]}" = $'Cafe\topen' ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "connect_wifi: a network picked from the list, joined with its password, which is never an argument" {
  iwctl() {
    case "$*" in
      *get-networks*) printf '%s' "$IWCTL_LIST" ;;
      *connect*) echo "$*" >>"$SCRATCH/joined" ;;
    esac
  }
  wait_online() { :; }
  stub_gum 0 hunter22
  connect_wifi wlan0 2>/dev/null
  [ "$(cat "$SCRATCH/joined")" = "--dont-ask station wlan0 connect Home  Wi-Fi" ]
  [ "$(cat "$NOVA_IWD_DIR/Home  Wi-Fi.psk")" = "$(printf '[Security]\nPassphrase=hunter22')" ]
  [ "$(stat -c %a "$NOVA_IWD_DIR/Home  Wi-Fi.psk")" = 600 ]
  grep -q 'Cafe  (open)' "$GUM_LOG"
}

@test "connect_wifi: a wrong password asks again; going on without a network is a choice" {
  iwctl() {
    case "$*" in
      *get-networks*) printf '%s' "$IWCTL_LIST" ;;
      *connect*) return 1 ;;
    esac
  }
  stub_gum 0 wrong none
  run connect_wifi wlan0
  [ "$status" -eq 1 ]
  [[ $output == *"Couldn't connect to Home  Wi-Fi."* ]]
  [ "$(gum_replies_left)" = 0 ]
  [ -z "$(ls -A "$NOVA_IWD_DIR")" ]
}

@test "connect_wifi: an open network needs no password, a hidden one is joined by name" {
  iwctl() {
    case "$*" in
      *get-networks*) printf '%s' "$IWCTL_LIST" ;;
      *connect*) echo "$*" >>"$SCRATCH/joined" ;;
    esac
  }
  wait_online() { :; }
  stub_gum 1
  connect_wifi wlan0 2>/dev/null
  stub_gum hidden Attic secret
  connect_wifi wlan0 2>/dev/null
  [ "$(sed -n 1p "$SCRATCH/joined")" = "--dont-ask station wlan0 connect Cafe" ]
  [ "$(sed -n 2p "$SCRATCH/joined")" = "--dont-ask station wlan0 connect-hidden Attic" ]
  [ "$(cat "$NOVA_IWD_DIR/Attic.psk")" = "$(printf '[Security]\nPassphrase=secret\n\n[Settings]\nHidden=true')" ]
}

@test "iwd_name: a plain name as it is, any other in hex" {
  [ "$(iwd_name "Home Net_2-g")" = "Home Net_2-g" ]
  [ "$(iwd_name "A=B")" = "=413d42" ]
}

@test "iwd_value: a password reaches iwd as it was typed" {
  [ "$(iwd_value 'plain pass')" = 'plain pass' ]
  [ "$(iwd_value ' leading')" = '\sleading' ]
  [ "$(iwd_value 'back\slash\s')" = 'back\\slash\\s' ]
  [ "$(iwd_value $'tab\there')" = 'tab\there' ]
}

@test "iwd_to_networkmanager: the stick's networks as NetworkManager files, 600, passphrase as typed" {
  iwd_write_psk "Home Net" 'p\ss	word'
  iwd_write_psk "A=B" secret hidden
  mkdir -p "$NOVA_IWD_DIR"
  : >"$NOVA_IWD_DIR/Cafe.open"
  printf '[Security]\nPreSharedKey=abcd\n' >"$NOVA_IWD_DIR/Office.psk"
  iwd_to_networkmanager "$SCRATCH/nm"
  [ "$(stat -c %a "$SCRATCH/nm/Home Net.nmconnection")" = 600 ]
  grep -qx 'ssid=Home Net' "$SCRATCH/nm/Home Net.nmconnection"
  grep -qxF 'psk=p\\ss\tword' "$SCRATCH/nm/Home Net.nmconnection"
  grep -qx 'hidden=false' "$SCRATCH/nm/Home Net.nmconnection"
  grep -qx 'ssid=65;61;66;' "$SCRATCH/nm/=413d42.nmconnection"
  grep -qx 'id=A=B' "$SCRATCH/nm/=413d42.nmconnection"
  grep -qx 'hidden=true' "$SCRATCH/nm/=413d42.nmconnection"
  fails grep -q 'wifi-security' "$SCRATCH/nm/Cafe.nmconnection"
  # No passphrase to give NetworkManager: left for the person to join again.
  [ ! -e "$SCRATCH/nm/Office.nmconnection" ]
  grep -qx 'uuid=[0-9a-f-]\{36\}' "$SCRATCH/nm/Cafe.nmconnection"
}

@test "iwd_to_networkmanager: no networks joined, no files" {
  iwd_to_networkmanager "$SCRATCH/nm"
  [ ! -e "$SCRATCH/nm" ]
}

@test "where Nova goes: asked only with a USB disk beside the stick to put it on" {
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\n[[ $1 == --portable-disks ]] && cat "%s/portable-disks"\n' "$SCRATCH" >"$SCRATCH/bin/nova-install"
  chmod +x "$SCRATCH/bin/nova-install"
  PATH="$SCRATCH/bin:$PATH"
  : >"$SCRATCH/portable-disks"
  stub_gum
  where_nova_goes 2>/dev/null
  [ "$WHERE" = install ]
  fails grep -q 'Where should Nova go' "$GUM_LOG"
  echo /dev/sdb >"$SCRATCH/portable-disks"
  stub_gum portable
  where_nova_goes 2>/dev/null
  [ "$WHERE" = portable ]
  grep -q 'Where should Nova go' "$GUM_LOG"
  stub_gum '!1'
  fails where_nova_goes 2>/dev/null
}

@test "run_install: a stop says where the log is, but not after a computer Nova cannot go on" {
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\necho "$*" >>"%s/ran"\nexit "$(cat "%s/status")"\n' "$SCRATCH" "$SCRATCH" >"$SCRATCH/bin/nova-install"
  chmod +x "$SCRATCH/bin/nova-install"
  PATH="$SCRATCH/bin:$PATH"
  systemctl() { echo "systemctl $*" >>"$SCRATCH/ran"; }
  WHERE=install
  echo 1 >"$SCRATCH/status"
  run run_install
  [[ $output == *"The install stopped. The log is /var/log/nova-install.log."* ]]
  # Secure Boot on (3), or Ctrl+C (130): nova-install has said why.
  echo 3 >"$SCRATCH/status"
  run run_install
  [ -z "$output" ]
  echo 130 >"$SCRATCH/status"
  run run_install
  [ -z "$output" ]
  WHERE=portable
  echo 1 >"$SCRATCH/status"
  run run_install
  [[ $output == *"Nova was not put on the USB disk."* ]]
  [ "$(tail -n 1 "$SCRATCH/ran")" = --portable ]
  echo 0 >"$SCRATCH/status"
  stub_gum 0
  run_install 2>/dev/null
  [ "$(tail -n 1 "$SCRATCH/ran")" = "systemctl reboot" ]
}

# The live system's logind turns the computer off at a press of the power
# button and sleeps as the lid closes. Enrolling a finger on a reader that is
# the power button touches it again and again, and the install itself writes
# the disk: neither may be cut short by the key or the lid.
@test "run_install: nova-install runs, questions and all, with the power button and the lid held off" {
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\necho "nova-install $*" >>"%s/ran"\nexit 4\n' "$SCRATCH" >"$SCRATCH/bin/nova-install"
  chmod +x "$SCRATCH/bin/nova-install"
  PATH="$SCRATCH/bin:$PATH"
  WHERE=install
  run run_install
  # Its own status comes back through the hold: a stop is said as one.
  [[ $output == *"The install stopped."* ]]
  [ "$(cat "$SCRATCH/ran")" = "nova-install " ]
  grep -q -- '--what=handle-power-key:handle-lid-switch --mode=block ' "$SCRATCH/inhibited"
  [[ $(cat "$SCRATCH/inhibited") == *" nova-install" ]]
  WHERE=portable
  run run_install
  [ "$(tail -n 1 "$SCRATCH/ran")" = "nova-install --portable" ]
  [[ $(tail -n 1 "$SCRATCH/inhibited") == *" nova-install --portable" ]]
}

@test "run_install: where logind cannot be asked, the install runs all the same" {
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/bash\necho "nova-install $*" >>"%s/ran"\n' "$SCRATCH" >"$SCRATCH/bin/nova-install"
  chmod +x "$SCRATCH/bin/nova-install"
  PATH="$SCRATCH/bin:$PATH"
  # logind is not there: systemd-inhibit fails before any command.
  systemd-inhibit() { echo "systemd-inhibit $*" >>"$SCRATCH/inhibited"; return 1; }
  ui_confirm() { return 1; }
  WHERE=install
  run run_install
  [ "$(cat "$SCRATCH/ran")" = "nova-install " ]
  [[ $output != *"The install stopped."* ]]
}

@test "get_online: nowhere for a cable, straight to Wi-Fi; a cable has three seconds, and its address is waited for" {
  mkdir -p "$NET_DIR/lo" "$NET_DIR/wlan0/device" "$NET_DIR/wlan0/wireless"
  echo 1 >"$NET_DIR/lo/carrier"
  screen() { :; }
  ui_note() { :; }
  sleep() { echo "slept $1"; }
  wifi_device() { echo wlan0; }
  connect_wifi() { echo "wifi $1"; }
  wait_online() { echo "waited $1"; return 1; }
  run get_online
  [ "$output" = "wifi wlan0" ]
  # A socket with no cable in it: a link that is down has no carrier to read.
  mkdir -p "$NET_DIR/enp1s0/device"
  run get_online
  [ "$output" = $'slept 1\nslept 1\nslept 1\nwifi wlan0' ]
  echo 1 >"$NET_DIR/enp1s0/carrier"
  run get_online
  [ "${lines[0]}" = "waited 8" ]
  [ "${lines[1]}" = "wifi wlan0" ]
  wait_online() { return 0; }
  run get_online
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "connect_wifi: a cable that came up since is taken, with no network asked for" {
  mkdir -p "$NET_DIR/enp1s0/device"
  echo 1 >"$NET_DIR/enp1s0/carrier"
  online() { return 0; }
  screen() { echo "asked"; }
  run connect_wifi wlan0
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "offline, from a stick that carries the packages: one line says Chrome comes by itself, then the install is asked for" {
  export NOVA_ANSWERS="$SCRATCH/no-answers" NOVA_OFFLINE_REPO="$SCRATCH/repo"
  mkdir -p "$NOVA_OFFLINE_REPO"
  : >"$NOVA_OFFLINE_REPO/nova-offline.db"
  ui_console_begin() { :; }
  nova-install() { echo us; }
  loadkeys() { :; }
  get_online() { return 1; }
  where_nova_goes() { echo where >>"$SCRATCH/went"; }
  run_install() { echo install >>"$SCRATCH/went"; }
  stub_gum yes
  run main
  [ "$status" -eq 0 ]
  [[ $(said "$output") == *"Chrome installs by itself once the computer is online."* ]]
  grep -q 'Install without a network?' "$GUM_LOG"
  [ "$(paste -sd' ' "$SCRATCH/went")" = "where install" ]
  # No: nothing installs.
  : >"$SCRATCH/went"
  stub_gum '!1'
  run main
  [ "$status" -eq 0 ]
  [ ! -s "$SCRATCH/went" ]
}
