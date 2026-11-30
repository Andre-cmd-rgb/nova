#!/usr/bin/env bats

# The network panel's enterprise join (panels/network/bin/join-enterprise):
# the server checked unless the user chose otherwise, the password handed
# to nmcli exactly, on no command line and into no file, the profile kept
# from NetworkManager until it is ready, wpa_supplicant's own lines of this
# attempt, this card and this network telling a server not confirmed from
# a wrong password, Nova's earlier profiles for the network gone once it
# joins and no one else's, and a join stopped or killed leaving nothing
# behind. nmcli, journalctl and uuidgen are the QML tests' stubs
# (tests/qml/stubs), which note each call in $HOME/stub-calls; the nmcli
# one keeps NetworkManager's profiles in $HOME/nmcli-profiles, reads its
# edit prompt as the real one does, notes what each set gave in
# $HOME/nmcli-set, and writes the prompt's history where the real one does.
# Nothing of NetworkManager's, and no journal of the machine's, is reached.

load ../test_helper

join=$REPO_ROOT/src/shell/plugins/panels/network/bin/join-enterprise
uuid=0b6d2a54-5c1e-4d7e-9a3f-2f1c8e4b7a10
listed='nmcli -t -f UUID,TYPE connection show'
name_read='nmcli -e no -g connection.id connection show uuid'
shape='nmcli -e no -t -f 802-11-wireless-security.key-mgmt,802-1x.eap,802-1x.phase2-auth,802-1x.auth-timeout,802-1x.system-ca-certs,802-1x.domain-suffix-match,802-1x.ca-cert,802-1x.ca-path,802-1x.domain-match,802-1x.altsubject-matches,802-1x.subject-match,802-1x.anonymous-identity,802-1x.phase2-ca-cert,802-1x.phase2-ca-path,802-1x.phase2-domain-suffix-match,802-1x.phase2-domain-match,802-1x.phase2-subject-match,802-1x.phase2-altsubject-matches connection show uuid'
lock=nova-join-enterprise.lock
cursor_read='journalctl -q -n 1 --show-cursor -o cat'
lines_read='journalctl -q -o cat --after-cursor s=stub;i=1 _SYSTEMD_UNIT=wpa_supplicant.service _UID=0'
up='nmcli --wait 90 connection up uuid U ifname wlp9s0'
named='nmcli connection modify uuid U connection.id eduroam connection.autoconnect yes'
trying="wlp9s0: SME: Trying to authenticate with 00:11:22:33:44:55 (SSID='eduroam' freq=5180 MHz)"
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
  local line="nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity ana@uni.it 802-1x.auth-timeout 8"
  (($# == 0)) || line="$line $*"
  printf '%s\n' "$line"
}

# A profile NetworkManager has, in the stub's columns: uuid, type, name,
# SSID, key management, EAP method, inner method, sign-in timeout, CA
# certificate, system CAs, domain, autoconnect, and any other settings
# (<property>=<value>;...).
profile() { local IFS=$'\t'; printf '%s\n' "$*" >>"$HOME/nmcli-profiles"; }

# One of Nova's, as its joins make them: <uuid> <name> <SSID> [system CAs
# [other settings]].
novas() { profile "$1" 802-11-wireless "$2" "$3" wpa-eap peap mschapv2 8 '' "${4:-no}" '' yes ${5:+"$5"}; }

# The profiles left, uuid and name, the new one's uuid as U.
left() { cut -f1,3 "$HOME/nmcli-profiles" | sed "s/$uuid/U/"; }

none_left() { [ -z "$(left)" ]; }

# The join's profile, as NetworkManager keeps it: name, SSID, key
# management, EAP and inner methods, sign-in timeout, CA certificate,
# system CAs, domain, autoconnect.
kept() { grep "^$uuid" "$HOME/nmcli-profiles" | cut -f3-; }

# The prompt's history, wherever nmcli would have written it, what is left
# in the runtime dir but the lock, and what is left running of a join (its
# watcher, nmcli's attempt): nothing, all three.
no_trace() {
  [ ! -e "$XDG_CACHE_HOME/nmcli-history" ]
  [ ! -e "$HOME/.cache/nmcli-history" ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR" | grep -vx "$lock")" ]
  [ -z "$(strays)" ]
}

# The processes of this test's joins still running, by the home they were
# given: a watcher, an attempt, a sleep of any.
strays() {
  local proc
  for proc in /proc/[0-9]*; do
    tr '\0' '\n' <"$proc/environ" 2>/dev/null | grep -qx "HOME=$HOME" || continue
    tr '\0' ' ' <"$proc/cmdline" 2>/dev/null | grep -E '^sleep |watching|connection up' || true
  done
}

# The watcher of the join <pid>: its child that is not nmcli's attempt.
watcher_of() { # pid
  local child
  for child in $(pgrep -P "$1"); do
    tr '\0' ' ' <"/proc/$child/cmdline" 2>/dev/null | grep -q "connection up" || echo "$child"
  done
}

# Waits up to 5 s for <command> to hold.
eventually() {
  for _ in $(seq 50); do "$@" && return 0; sleep 0.1; done
  "$@"
}

@test "a checked join: the server checked against the domain, the password exactly through nmcli's prompt, then named as the network, with autoconnect" {
  run checked "  pa ss  "
  [ "$status" -eq 0 ]
  # Nothing asked of NetworkManager before the attempt but the profile and
  # its password; the profiles gone through once it joined.
  [ "$(calls)" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)
nmcli connection edit uuid U
$cursor_read
$up
$named
$listed" ]
  [ "$(sed -n 2p "$HOME/nmcli-set")" = save ]
  given=$(sed -n '1s/^802-1x.password-raw=//p' "$HOME/nmcli-set")
  [ "$given" = "$(hex "  pa ss  ")" ]
  [ "$(unhex "$given")" = "  pa ss  " ]
  fails grep -q "pa ss\|$given" "$HOME/stub-calls"
  [ "$(kept)" = "$(printf '%s\t' eduroam eduroam wpa-eap peap mschapv2 8 '' yes uni.it)yes" ]
}

@test "the password reaches no file: nmcli's prompt keeps no history of it, and nothing is left behind" {
  run checked secret
  [ "$status" -eq 0 ]
  eventually no_trace
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$cert_error" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  eventually no_trace
  unset XDG_CACHE_HOME
  run checked secret
  eventually no_trace
  # Only in the stub's note of what NetworkManager was given.
  fails grep -rq --exclude=nmcli-set "$(hex secret)" "$SCRATCH"
}

@test "nmcli's prompt is given /dev/null for its cache, where no history can be, and no readline keys of the user's" {
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/nmcli-edit-env")" = "XDG_CACHE_HOME=/dev/null
INPUTRC=/dev/null" ]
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
  [ -z "$(left)" ]
  eventually no_trace
  rm "$HOME/nmcli-set-refused" "$HOME/stub-calls"
  touch "$HOME/nmcli-save-refused"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | tail -n 2)" = "nmcli connection edit uuid U
nmcli connection delete uuid U" ]
}

@test "unchecked: no trust, no domain" {
  joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$(calls | sed -n 1p)" = "$(made)" ]
}

@test "checked, the server's domain is needed: the system's trust alone is no check, and nothing is done without one" {
  run joining secret eduroam ana wlp9s0 check
  [ "$status" -eq 2 ]
  run joining secret eduroam ana wlp9s0 check ''
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/stub-calls" ]
}

@test "a certificate wpa_supplicant refused for this network, on this card, in this attempt: the server could not be confirmed, and the profile is taken away" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started" "$cert_error" "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  [ "$(calls | tail -n 4)" = "$cursor_read
$up
$lines_read
nmcli connection delete uuid U" ]
  [ -z "$(left)" ]
  fails grep -q "connection modify" "$HOME/stub-calls"
  # By journald's own fields: never by a process name, which any process
  # can take.
  fails grep -q _COMM "$HOME/stub-calls"
}

@test "another card's certificate error is no part of this join" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "${trying/wlp9s0/wlp2s0}" "${cert_error/wlp9s0/wlp2s0}" "wlp9s00: ${cert_error#wlp9s0: }" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 1 ]
}

@test "another network's certificate error on the same card is no part of this join, before this network's line or after another's" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "${trying/eduroam/corp}" "$cert_error" "$trying" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 1 ]
  printf '%s\n' "$trying" "wlp9s0: Trying to associate with 66:77:88:99:aa:bb (SSID='corp' freq=2412 MHz)" "$cert_error" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 1 ]
  # With no line for trying this network at all, none counts.
  printf '%s\n' "$cert_error" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 1 ]
  # Each of wpa_supplicant's three lines for trying a network.
  for line in "$trying" "wlp9s0: Trying to associate with 00:11:22:33:44:55 (SSID='eduroam' freq=5180 MHz)" "wlp9s0: Trying to associate with SSID 'eduroam'"; do
    printf '%s\n' "${trying/eduroam/corp}" "$line" "$cert_error" >"$HOME/journal"
    run checked secret
    [ "$status" -eq 10 ]
  done
}

@test "a network's name is read as wpa_supplicant writes it: bytes beyond ASCII, \" and \\ escaped" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "wlp9s0: SME: Trying to authenticate with 00:11:22:33:44:55 (SSID='caf\\xc3\\xa9 \\\"x\\\\y\\\"' freq=5180 MHz)" "$cert_error" >"$HOME/journal"
  run joining secret 'café "x\y"' ana@uni.it wlp9s0 check uni.it
  [ "$status" -eq 10 ]
  run joining secret 'café "x\z"' ana@uni.it wlp9s0 check uni.it
  [ "$status" -eq 1 ]
}

@test "lines journald writes late are waited for, once" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '\n' >"$HOME/journal"
  printf '%s\n' "$trying" "$cert_error" >"$HOME/journal-later"
  run checked secret
  [ "$status" -eq 10 ]
  [ "$(calls | grep -c -- --after-cursor)" -eq 2 ]
}

@test "a join without the check is never told the server could not be confirmed" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$cert_error" >"$HOME/journal"
  run joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$status" -eq 1 ]
}

@test "a password the server refused is told, and so it is when a certificate error came in the same attempt" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$refused" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 11 ]
  printf '%s\n' "$trying" "$cert_error" "$refused" >"$HOME/journal"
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
  [ -z "$(left)" ]
}

@test "given up waiting while NetworkManager is past the sign-in, at the addresses: the profile stays, joined, NetworkManager's to finish" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  echo 3 >"$HOME/nmcli-up-exit"
  printf '%s\n' "GENERAL.STATE:70 (connecting (getting IP configuration))" "GENERAL.CON-UUID:$uuid" >"$HOME/nmcli-device"
  run checked secret
  [ "$status" -eq 3 ]
  [ "$(left)" = "$(printf 'U\teduroam')" ]
  [ "$(kept | cut -f10)" = yes ]
  [ "$(calls | grep 'device show')" = "nmcli -e no -t -f GENERAL.STATE,GENERAL.CON-UUID device show wlp9s0" ]
  # Still signing in, or on another profile (by its uuid, whatever its
  # name): taken away.
  printf '%s\n' "GENERAL.STATE:60 (connecting (need authentication))" "GENERAL.CON-UUID:$uuid" >"$HOME/nmcli-device"
  rm "$HOME/nmcli-profiles"
  run checked secret
  [ "$status" -eq 3 ]
  [ -z "$(left)" ]
  printf '%s\n' "GENERAL.STATE:70 (connecting (getting IP configuration))" "GENERAL.CONNECTION:eduroam (joining)" "GENERAL.CON-UUID:1111aaaa-0000-4000-8000-000000000001" >"$HOME/nmcli-device"
  run checked secret
  [ "$status" -eq 3 ]
  [ -z "$(left)" ]
}

@test "a profile nmcli would not make: nothing more is asked, and no journal read" {
  echo 2 >"$HOME/nmcli-add-exit"
  run checked secret
  [ "$status" -eq 1 ]
  fails grep -q "connection edit\|connection up\|journalctl" "$HOME/stub-calls"
  eventually no_trace
}

@test "joined, Nova's earlier profiles for the network go, rc.15's among them; no one else's: a VPN's, a passphrase's, an eduroam installer's, another method's, another name's" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  novas 2222bbbb-0000-4000-8000-000000000002 eduroam-guest eduroam-guest
  profile 3333cccc-0000-4000-8000-000000000003 vpn eduroam '' '' '' '' '' '' '' '' yes
  profile 4444dddd-0000-4000-8000-000000000004 wireguard eduroam '' '' '' '' '' '' '' '' yes
  profile 5555eeee-0000-4000-8000-000000000005 802-11-wireless eduroam eduroam wpa-psk '' '' '' '' '' '' yes
  profile 6666ffff-0000-4000-8000-000000000006 802-11-wireless eduroam eduroam wpa-eap peap mschapv2 0 /etc/eduroam/ca.pem no uni.it yes
  profile 7777aaaa-0000-4000-8000-000000000007 802-11-wireless eduroam eduroam wpa-eap ttls pap 8 '' yes '' yes
  novas 8888bbbb-0000-4000-8000-000000000008 'eduroam 1' eduroam
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
  # Only the Wi-Fi profiles are asked their names, and only those named as
  # the network their shape.
  fails grep -q "uuid 3333\|uuid 4444" "$HOME/stub-calls"
  fails grep -q "$shape 2222\|$shape 8888" "$HOME/stub-calls"
  grep -qx "$name_read 2222bbbb-0000-4000-8000-000000000002" "$HOME/stub-calls"
  [ "$(left | cut -f1 | sort | tr '\n' ' ')" = "2222bbbb-0000-4000-8000-000000000002 3333cccc-0000-4000-8000-000000000003 4444dddd-0000-4000-8000-000000000004 5555eeee-0000-4000-8000-000000000005 6666ffff-0000-4000-8000-000000000006 7777aaaa-0000-4000-8000-000000000007 8888bbbb-0000-4000-8000-000000000008 U " ]
}

@test "joined without the check, Nova's earlier checked profiles stay, by the system's trust or a domain; an unchecked one goes" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam yes
  novas 2222bbbb-0000-4000-8000-000000000002 eduroam eduroam no
  profile 3333cccc-0000-4000-8000-000000000003 802-11-wireless eduroam eduroam wpa-eap peap mschapv2 8 '' no uni.it yes
  run joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 2222bbbb-0000-4000-8000-000000000002" ]
}

@test "an earlier profile's name and SSID are read as they are, with : and \\ in them" {
  novas aaaa0000-0000-4000-8000-000000000001 'a:b\c' 'a:b\c'
  novas bbbb0000-0000-4000-8000-000000000002 'a:b' 'a:b'
  joining secret 'a:b\c' ana@uni.it wlp9s0 check uni.it
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid aaaa0000-0000-4000-8000-000000000001" ]
}

@test "a join that fails leaves the earlier profiles, and so does one nmcli would not name and turn autoconnect on for" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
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
  eventually test -s "$HOME/nmcli-up-pid"
  kill -TERM "$pid"
  start=$SECONDS
  status=0
  wait "$pid" || status=$?
  ((SECONDS - start < 5))
  [ "$status" -eq 1 ]
  [ "$(calls | tail -n 1)" = "nmcli connection delete uuid U" ]
  [ -z "$(left)" ]
  eventually no_trace
}

@test "stopped once it has joined, the join lets it go by: the profile stays, and comes back by itself" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  echo 1 >"$HOME/nmcli-modify-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  pid=$!
  eventually grep -q "connection modify" "$HOME/stub-calls"
  kill -TERM "$pid"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 0 ]
  [ "$(left)" = "$(printf 'U\teduroam')" ]
  eventually no_trace
}

@test "killed outright while it waits for NetworkManager, the join leaves nothing: nmcli's attempt dies with it, and its watcher takes the profile away" {
  echo 30 >"$HOME/nmcli-up-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  attempt=$(cat "$HOME/nmcli-up-pid")
  kill -KILL "$pid"
  wait "$pid" || true
  eventually fails running "$attempt"
  eventually none_left
  eventually no_trace
}

@test "killed outright with hangups ignored (nohup, some launchers), the watcher still hears it gone at once: it goes by no signal" {
  echo 30 >"$HOME/nmcli-up-sleep"
  (trap '' HUP && exec "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&-) &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  grep -q '^SigIgn:.*[13579bdf]$' "/proc/$pid/status"
  kill -KILL "$pid"
  wait "$pid" || true
  eventually none_left
  eventually no_trace
}

@test "a network's name with a line break in it, which nmcli writes as it is: its leftovers reaped, and Nova's earlier profile replaced" {
  novas 1111aaaa-0000-4000-8000-000000000001 'edu<NL>roam (joining)' 'edu<NL>roam'
  novas 2222bbbb-0000-4000-8000-000000000002 'edu<NL>roam' 'edu<NL>roam'
  novas 3333cccc-0000-4000-8000-000000000003 'edu' 'edu'
  run joining secret $'edu\nroam' ana@uni.it wlp9s0 check uni.it
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001
nmcli connection delete uuid 2222bbbb-0000-4000-8000-000000000002" ]
  [ "$(left | cut -f1 | tr '\n' ' ')" = "3333cccc-0000-4000-8000-000000000003 U " ]
}

@test "the leftovers of a join killed with its watcher go once the next join joins: Nova's profiles still joining, any network's; no one else's" {
  novas 1111aaaa-0000-4000-8000-000000000001 'eduroam (joining)' eduroam
  novas 2222bbbb-0000-4000-8000-000000000002 'corp (joining)' corp
  profile 3333cccc-0000-4000-8000-000000000003 802-11-wireless 'lab (joining)' lab wpa-eap peap mschapv2 0 /etc/lab.pem no '' no
  novas 4444dddd-0000-4000-8000-000000000004 'home (joining)' office
  novas 5555eeee-0000-4000-8000-000000000005 'corp: (joining)' 'corp:'
  # A join that fails leaves them, and tells so at once.
  echo 4 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 1 ]
  fails grep -q "$listed\|delete uuid [1-5]" "$HOME/stub-calls"
  echo 0 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete' | grep -v 'uuid U')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001
nmcli connection delete uuid 2222bbbb-0000-4000-8000-000000000002
nmcli connection delete uuid 5555eeee-0000-4000-8000-000000000005" ]
  [ "$(left | cut -f1 | tr '\n' ' ')" = "3333cccc-0000-4000-8000-000000000003 4444dddd-0000-4000-8000-000000000004 U " ]
  eventually no_trace
}

@test "one join at a time: one that finds another under way ends in 12, having done nothing, and leaves the other be" {
  # Held as a join holds it: the user's own lock, in their runtime dir.
  exec {held}>>"$XDG_RUNTIME_DIR/$lock"
  flock "$held"
  run checked secret
  [ "$status" -eq 12 ]
  [ ! -e "$HOME/stub-calls" ]
  exec {held}>&-
  # Another screen's panel joining while the first join waits for
  # NetworkManager: the first's profile is no leftover to it.
  echo 2 >"$HOME/nmcli-up-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  first=$!
  eventually test -s "$HOME/nmcli-up-pid"
  run joining secret corp bob@corp.it wlp9s0 check corp.it
  [ "$status" -eq 12 ]
  status=0
  wait "$first" || status=$?
  [ "$status" -eq 0 ]
  [ "$(left)" = "$(printf 'U\teduroam')" ]
  eventually no_trace
}

@test "the lock is the user's alone: the script's own file, which anyone can read and hold, is none" {
  exec {held}<"$join"
  flock "$held"
  run checked secret
  exec {held}<&-
  [ "$status" -eq 0 ]
}

@test "with no runtime dir of the user's own (unset, a link, or one others can write to), nothing is done" {
  run env -u XDG_RUNTIME_DIR bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
  [ "$status" -eq 1 ]
  ln -s "$XDG_RUNTIME_DIR" "$SCRATCH/link"
  run env XDG_RUNTIME_DIR="$SCRATCH/link" bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it wlp9s0 check uni.it"
  [ "$status" -eq 1 ]
  chmod 777 "$XDG_RUNTIME_DIR"
  run checked secret
  chmod 700 "$XDG_RUNTIME_DIR"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/stub-calls" ]
}

@test "a network whose name ends in a colon has Nova's earlier profile replaced too, and its leftovers reaped: nmcli's lines are read as they are" {
  novas 1111aaaa-0000-4000-8000-000000000001 'eduroam:' 'eduroam:'
  novas 2222bbbb-0000-4000-8000-000000000002 eduroam eduroam
  run joining secret 'eduroam:' ana@uni.it wlp9s0 check uni.it
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
}

@test "a profile of Nova's shape with a certificate or a server match of its own, given by hand or by anything else, is no longer Nova's: it stays" {
  for other in 802-1x.ca-path=/etc/ssl/uni 802-1x.domain-match=uni.it 802-1x.altsubject-matches=DNS:radius.uni.it \
    802-1x.subject-match=/CN=radius 802-1x.anonymous-identity=anonymous@uni.it 802-1x.phase2-ca-cert=/etc/uni.pem \
    802-1x.phase2-ca-path=/etc/uni 802-1x.phase2-domain-suffix-match=uni.it 802-1x.phase2-domain-match=uni.it \
    802-1x.phase2-subject-match=/CN=radius 802-1x.phase2-altsubject-matches=DNS:radius.uni.it; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam no "$other"
    run checked secret
    [ "$status" -eq 0 ]
    fails grep -q "connection delete" "$HOME/stub-calls"
  done
}

@test "a line nmcli gives that is no field is passed over" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  printf ':stray\n\n' >"$HOME/nmcli-show-extra"
  run checked secret
  [ "$status" -eq 0 ]
  fails grep -q "bad array subscript" <<<"$output"
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
}

@test "the watcher lets TERM go by: told to stop while the join runs, it leaves the join its profile, and it ends with the join" {
  echo 1 >"$HOME/nmcli-up-sleep"
  "$join" eduroam ana@uni.it wlp9s0 check uni.it <<<"$(hex secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  watcher=$(watcher_of "$pid")
  [ -n "$watcher" ]
  kill -TERM $watcher
  sleep 0.2
  running "$watcher"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 0 ]
  [ "$(left)" = "$(printf 'U\teduroam')" ]
  eventually no_trace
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
  run bash -c "printf '0x61\n' | '$join' eduroam ana@uni.it '' check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n' | '$join' eduroam ana wlp9s0 check"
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

@test "the panel waits longer for an enterprise join than nmcli does for its attempt, with time for what comes before and after" {
  wait=$(sed -n 's/.*nmcli --wait \([0-9]*\) connection up.*/\1/p' "$join")
  patience=$(sed -n 's/^var ENTERPRISE_PATIENCE = \([0-9]*\)$/\1/p' "$REPO_ROOT/src/shell/plugins/panels/network/Model.js")
  [ -n "$wait" ] && [ -n "$patience" ]
  ((patience >= (wait + 10) * 1000))
}
