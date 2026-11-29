#!/usr/bin/env bats

# The network panel's enterprise join (panels/network/bin/join-enterprise):
# the server checked unless the user chose otherwise, the password handed
# to nmcli exactly and on no command line, wpa_supplicant's own lines of
# this attempt and this card telling a server not confirmed from a wrong
# password, the earlier profiles named after the network gone once it
# joins, and a join the panel stops cleaned up. nmcli, journalctl and
# uuidgen are the QML tests' stubs (tests/qml/stubs), which note each call
# in $HOME/stub-calls; the nmcli one reads its edit prompt as the real one
# does, and notes what each set gave in $HOME/nmcli-set. Nothing of
# NetworkManager's, and no journal of the machine's, is reached.

load ../test_helper

join=$REPO_ROOT/src/shell/plugins/panels/network/bin/join-enterprise
uuid=0b6d2a54-5c1e-4d7e-9a3f-2f1c8e4b7a10
cursor_read='journalctl -q -n 1 --show-cursor -o cat'
lines_read='journalctl -q -o cat --after-cursor s=stub;i=1 _SYSTEMD_UNIT=wpa_supplicant.service _UID=0'
cert_error="wlp9s0: CTRL-EVENT-EAP-TLS-CERT-ERROR reason=9 depth=0 subject='/CN=radius.other.it' err='Domain suffix mismatch'"
refused="wlp9s0: EAP-MSCHAPV2: failure message: 'E=691 R=0 V=3' (retry not allowed, error 691)"

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  mkdir -p "$HOME" "$SCRATCH/bin"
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
  local line="nmcli connection add type wifi con-name eduroam ssid eduroam connection.uuid U wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity ana@uni.it 802-1x.auth-timeout 8"
  (($# == 0)) || line="$line $*"
  printf '%s\n' "$line"
}

@test "a checked join: the server checked against the domain, the password exactly through nmcli's prompt, and the earlier profile named after the network gone once it joins" {
  printf '%s\n' "1111aaaa-0000-4000-8000-000000000001:eduroam" "2222bbbb-0000-4000-8000-000000000002:eduroam-guest" >"$HOME/nmcli-profiles"
  run checked "  pa ss  "
  [ "$status" -eq 0 ]
  [ "$(calls)" = "nmcli -t -f UUID,NAME connection show
$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)
nmcli connection edit uuid U
$cursor_read
nmcli --wait 25 connection up uuid U ifname wlp9s0
nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
  [ "$(sed -n 2p "$HOME/nmcli-set")" = save ]
  given=$(sed -n '1s/^802-1x.password-raw=//p' "$HOME/nmcli-set")
  [ "$given" = "$(hex "  pa ss  ")" ]
  [ "$(unhex "$given")" = "  pa ss  " ]
  fails grep -q "pa ss\|$given" "$HOME/stub-calls"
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
  printf 'set 802-1x.password   pa ss  \nset 802-1x.password    \nsave\nquit\n' | "$SCRATCH/bin/nmcli" connection edit uuid U
  [ "$(cat "$HOME/nmcli-set")" = "802-1x.password=pa ss
802-1x.password=save" ]
}

@test "unchecked: no trust, no domain" {
  joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$(calls | sed -n 2p)" = "$(made)" ]
}

@test "checked with no realm: the system's trust alone" {
  joining secret eduroam ana@uni.it wlp9s0 check
  [ "$(calls | sed -n 2p)" = "$(made 802-1x.system-ca-certs yes)" ]
}

@test "a certificate wpa_supplicant refused on this card, in this attempt: the server could not be confirmed, and the profile is taken away" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started" "$cert_error" "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  [ "$(calls | tail -n 4)" = "$cursor_read
nmcli --wait 25 connection up uuid U ifname wlp9s0
$lines_read
nmcli connection delete uuid U" ]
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
}

@test "an earlier profile is found by its name as nmcli -t writes it, with : and \\ in it" {
  printf '%s\n' 'aaaa0000-0000-4000-8000-000000000001:a\:b\\c' 'bbbb0000-0000-4000-8000-000000000002:a\:b' >"$HOME/nmcli-profiles"
  joining secret 'a:b\c' ana@uni.it wlp9s0 check uni.it
  [ "$(calls | tail -n 1)" = "nmcli connection delete uuid aaaa0000-0000-4000-8000-000000000001" ]
  [ "$(calls | grep -c 'connection delete')" -eq 1 ]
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
