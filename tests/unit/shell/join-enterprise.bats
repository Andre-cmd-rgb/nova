#!/usr/bin/env bats

# The network panel's enterprise join (panels/network/bin/join-enterprise):
# the server checked unless the user chose otherwise, the password handed
# to nmcli exactly, on no command line and into no file, the profile kept
# from NetworkManager until it is ready, wpa_supplicant's own lines of this
# attempt and this card telling a server not confirmed from a wrong
# password, the earlier enterprise profiles for the network gone once it
# joins, and a join the panel stops cleaned up. nmcli, journalctl and
# uuidgen are the QML tests' stubs (tests/qml/stubs), which note each call
# in $HOME/stub-calls; the nmcli one reads its edit prompt as the real one
# does, notes what each set gave in $HOME/nmcli-set, and writes the
# prompt's history where the real one does. Nothing of NetworkManager's,
# and no journal of the machine's, is reached.

load ../test_helper

join=$REPO_ROOT/src/shell/plugins/panels/network/bin/join-enterprise
uuid=0b6d2a54-5c1e-4d7e-9a3f-2f1c8e4b7a10
listed='nmcli -t -f UUID,TYPE connection show'
cursor_read='journalctl -q -n 1 --show-cursor -o cat'
lines_read='journalctl -q -o cat --after-cursor s=stub;i=1 _SYSTEMD_UNIT=wpa_supplicant.service _UID=0'
cert_error="wlp9s0: CTRL-EVENT-EAP-TLS-CERT-ERROR reason=9 depth=0 subject='/CN=radius.other.it' err='Domain suffix mismatch'"
refused="wlp9s0: EAP-MSCHAPV2: failure message: 'E=691 R=0 V=3' (retry not allowed, error 691)"

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_RUNTIME_DIR=$SCRATCH/run XDG_CACHE_HOME=$SCRATCH/cache
  mkdir -p "$HOME/.cache" "$SCRATCH/bin" "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME"
  chmod 700 "$XDG_RUNTIME_DIR"
  for tool in nmcli journalctl uuidgen; do install -m 755 "$REPO_ROOT/tests/qml/stubs/$tool" "$SCRATCH/bin/$tool"; done
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

# <text>'s bytes in hex, as the panel sends a password (Model.passwordHex).
hex() { printf '0x%s' "$(printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n')"; }

# Bytes in hex as the text they are.
unhex() { printf '%b' "$(sed 's/^0x//; s/../\\x&/g' <<<"$1")"; }

# The calls the stubs noted, the uuid as U.
calls() { sed "s/$uuid/U/g" "$HOME/stub-calls"; }

# The join, given <password> as the panel gives it.
joining() { # password argument...
  local password=$1
  shift
  hex "$password" | "$join" "$@"
}

# That of eduroam on wlp9s0 as ana@uni.it, checked.
checked() { # password
  joining "$1" eduroam ana@uni.it wlp9s0 check uni.it
}

made() { # checks...
  local line="nmcli connection add type wifi con-name eduroam ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity ana@uni.it 802-1x.auth-timeout 8"
  (($# == 0)) || line="$line $*"
  printf '%s\n' "$line"
}

# A profile NetworkManager has: uuid, type, SSID, key management.
profile() { printf '%s\t%s\t%s\t%s\n' "$@" >>"$HOME/nmcli-profiles"; }

# The prompt's history, wherever nmcli would have written it, and what is
# left in the runtime dir: nothing, both.
no_trace() {
  [ ! -e "$XDG_CACHE_HOME/nmcli-history" ]
  [ ! -e "$HOME/.cache/nmcli-history" ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "a checked join: the server checked against the domain, the password exactly through nmcli's prompt, autoconnect on once it has joined" {
  run checked "  pa ss  "
  [ "$status" -eq 0 ]
  [ "$(calls)" = "$listed
$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)
nmcli connection edit uuid U
$cursor_read
nmcli --wait 25 connection up uuid U ifname wlp9s0
nmcli connection modify uuid U connection.autoconnect yes" ]
  [ "$(sed -n 2p "$HOME/nmcli-set")" = save ]
  given=$(sed -n '1s/^802-1x.password-raw=//p' "$HOME/nmcli-set")
  [ "$given" = "$(hex "  pa ss  ")" ]
  [ "$(unhex "$given")" = "  pa ss  " ]
  fails grep -q "pa ss\|$given" "$HOME/stub-calls"
}

@test "the password reaches no file: nmcli's prompt keeps no history of it, and nothing is left behind" {
  run checked secret
  [ "$status" -eq 0 ]
  no_trace
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$cert_error" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  no_trace
  unset XDG_CACHE_HOME
  run checked secret
  no_trace
  # Only in the stub's note of what NetworkManager was given.
  fails grep -rq --exclude=nmcli-set "$(hex secret)" "$SCRATCH"
}

@test "the stub keeps the prompt's history where nmcli does, so that the test above would see it" {
  printf 'set 802-1x.password-raw 0x61\nsave\nquit\n' | "$SCRATCH/bin/nmcli" connection edit uuid U
  grep -qx '0=set 802-1x.password-raw 0x61' "$XDG_CACHE_HOME/nmcli-history"
  rm "$XDG_CACHE_HOME/nmcli-history"
  printf 'set 802-1x.password-raw 0x61\nsave\nquit\n' | XDG_CACHE_HOME='' "$SCRATCH/bin/nmcli" connection edit uuid U
  grep -qx '0=set 802-1x.password-raw 0x61' "$HOME/.cache/nmcli-history"
}

@test "a password of spaces alone, and one with a line break in it, reach nmcli exactly" {
  run checked "   "
  [ "$status" -eq 0 ]
  [ "$(unhex "$(sed -n '1s/^802-1x.password-raw=//p' "$HOME/nmcli-set")")" = "   " ]
  rm "$HOME/nmcli-set"
  run checked $'two\nlines'
  [ "$status" -eq 0 ]
  [ "$(unhex "$(sed -n '1s/^802-1x.password-raw=//p' "$HOME/nmcli-set")")" = $'two\nlines' ]
}

@test "the stub reads nmcli's prompt as nmcli does: a password set as text would lose its spaces, and one of spaces alone would take the next line" {
  run bash -c "printf 'set 802-1x.password   pa ss  \nset 802-1x.password    \nsave\nquit\n' | '$SCRATCH/bin/nmcli' connection edit uuid U"
  # The save taken for the password, nothing was saved.
  [ "$status" -eq 1 ]
  [ "$(cat "$HOME/nmcli-set")" = "802-1x.password=pa ss
802-1x.password=save" ]
}

@test "a password nmcli's prompt refused, or a profile it would not save: nothing joined, the profile taken away" {
  touch "$HOME/nmcli-set-refused"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | tail -n 2)" = "nmcli connection edit uuid U
nmcli connection delete uuid U" ]
  no_trace
  rm "$HOME/nmcli-set-refused" "$HOME/stub-calls"
  touch "$HOME/nmcli-save-refused"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | tail -n 2)" = "nmcli connection edit uuid U
nmcli connection delete uuid U" ]
}

@test "unchecked: no trust, no domain" {
  joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$(calls | sed -n 2p)" = "$(made)" ]
}

@test "checked with no realm: the system's trust alone" {
  joining secret eduroam ana@uni.it wlp9s0 check
  [ "$(calls | sed -n 2p)" = "$(made 802-1x.system-ca-certs yes)" ]
}

@test "a certificate wpa_supplicant refused on this card, in this attempt: the server could not be confirmed, the profile is taken away, and autoconnect never turned on" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started" "$cert_error" "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  [ "$(calls | tail -n 4)" = "$cursor_read
nmcli --wait 25 connection up uuid U ifname wlp9s0
$lines_read
nmcli connection delete uuid U" ]
  fails grep -q "connection modify" "$HOME/stub-calls"
  # By journald's own fields: never by a process name, which any process
  # can take.
  fails grep -q _COMM "$HOME/stub-calls"
}

@test "another card's certificate error is no part of this join" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "${cert_error/wlp9s0/wlp2s0}" "wlp9s00: ${cert_error#wlp9s0: }" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 1 ]
}

@test "a join without the check is never told the server could not be confirmed" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$cert_error" >"$HOME/journal"
  run joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$status" -eq 1 ]
}

@test "a password the server refused is told, and so it is when a certificate error came in the same attempt" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$refused" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 11 ]
  printf '%s\n' "$cert_error" "$refused" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 11 ]
}

@test "nmcli giving up waiting is its own code; nothing in the journal is a plain failure" {
  echo 3 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 3 ]
  echo 4 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | grep -c 'connection delete')" -eq 2 ]
}

@test "a profile nmcli would not make: nothing more is asked, and no journal read" {
  echo 2 >"$HOME/nmcli-add-exit"
  run checked secret
  [ "$status" -eq 1 ]
  fails grep -q "connection edit\|connection up\|journalctl" "$HOME/stub-calls"
  no_trace
}

@test "joined, the earlier enterprise profiles for the network go: Wi-Fi ones for its SSID, whatever their names, never a VPN, another network's or a passphrase's" {
  profile 1111aaaa-0000-4000-8000-000000000001 802-11-wireless eduroam wpa-eap
  profile 2222bbbb-0000-4000-8000-000000000002 802-11-wireless eduroam-guest wpa-eap
  profile 3333cccc-0000-4000-8000-000000000003 vpn '' ''
  profile 4444dddd-0000-4000-8000-000000000004 wireguard '' ''
  profile 5555eeee-0000-4000-8000-000000000005 802-11-wireless eduroam wpa-psk
  profile 6666ffff-0000-4000-8000-000000000006 802-11-wireless eduroam wpa-eap-suite-b-192
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001
nmcli connection delete uuid 6666ffff-0000-4000-8000-000000000006" ]
  # Only Wi-Fi profiles are asked for their SSID.
  fails grep -q "show uuid 3333\|show uuid 4444" "$HOME/stub-calls"
}

@test "an earlier profile's SSID is read as it is, with : and \\ in it" {
  profile aaaa0000-0000-4000-8000-000000000001 802-11-wireless 'a:b\c' wpa-eap
  profile bbbb0000-0000-4000-8000-000000000002 802-11-wireless 'a:b' wpa-eap
  joining secret 'a:b\c' ana@uni.it wlp9s0 check uni.it
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid aaaa0000-0000-4000-8000-000000000001" ]
}

@test "a join that fails leaves the earlier profiles, and so does one whose autoconnect nmcli would not turn on" {
  profile 1111aaaa-0000-4000-8000-000000000001 802-11-wireless eduroam wpa-eap
  echo 4 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 1 ]
  fails grep -q "delete uuid 1111" "$HOME/stub-calls"
  echo 0 >"$HOME/nmcli-up-exit"
  echo 1 >"$HOME/nmcli-modify-exit"
  run checked secret
  [ "$status" -eq 0 ]
  fails grep -q "delete uuid 1111" "$HOME/stub-calls"
}

@test "stopped while it waits for NetworkManager, the join ends at once and takes its profile away" {
  echo 30 >"$HOME/nmcli-up-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  pid=$!
  for _ in $(seq 100); do grep -q "connection up" "$HOME/stub-calls" 2>/dev/null && break; sleep 0.05; done
  kill -TERM "$pid"
  start=$SECONDS
  status=0
  wait "$pid" || status=$?
  ((SECONDS - start < 5))
  [ "$status" -eq 1 ]
  [ "$(calls | tail -n 1)" = "nmcli connection delete uuid U" ]
  no_trace
}

@test "stopped once it has joined, the join lets it go by: the profile stays, and comes back by itself" {
  profile 1111aaaa-0000-4000-8000-000000000001 802-11-wireless eduroam wpa-eap
  echo 1 >"$HOME/nmcli-modify-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  pid=$!
  for _ in $(seq 100); do grep -q "connection modify" "$HOME/stub-calls" 2>/dev/null && break; sleep 0.05; done
  kill -TERM "$pid"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 0 ]
  [ "$(calls | tail -n 2)" = "nmcli connection modify uuid U connection.autoconnect yes
nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
  no_trace
}

@test "asked wrongly: no password in hex, no mode, or a mode it does not know, and nothing is done" {
  run bash -c "printf 'secret\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it wlp9s0"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it wlp9s0 maybe"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it '' check"
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/stub-calls" ]
}

@test "hex is hex in every locale: letters beyond ASCII are no digits" {
  for locale in C.UTF-8 en_US.UTF-8 C; do
    run env LC_ALL="$locale" bash -c "printf '0x\303\241\303\251\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
    [ "$status" -eq 2 ]
    run env LC_ALL="$locale" bash -c "printf '0x6G\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$HOME/stub-calls" ]
}
