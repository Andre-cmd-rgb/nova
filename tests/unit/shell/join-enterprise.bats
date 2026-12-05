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
uuid=0b6d2a54-5c1e-8d7e-9a3f-6e6f76617a10
listed='nmcli -t -f UUID,TYPE connection show'
sieved='nmcli -e no -t -f connection.uuid,connection.id,802-11-wireless.ssid connection show'
name_read='nmcli -e no -g connection.id connection show uuid'
shape='nmcli -e no -t -f 802-11-wireless-security.key-mgmt,802-1x.eap,802-1x.phase2-auth,802-1x.auth-timeout,802-1x.system-ca-certs,802-1x.domain-suffix-match,802-1x.identity,802-1x.anonymous-identity,connection.timestamp,802-1x.phase1-auth-flags,802-1x.ca-cert,802-1x.ca-path,802-1x.domain-match,802-1x.altsubject-matches,802-1x.subject-match,802-1x.phase2-ca-cert,802-1x.phase2-ca-path,802-1x.phase2-domain-suffix-match,802-1x.phase2-domain-match,802-1x.phase2-subject-match,802-1x.phase2-altsubject-matches,802-1x.phase2-autheap connection show uuid'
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
  # Where the join copies a certificate it takes, a file a profile.
  certs=$HOME/.local/share/nova/wifi-certificates
  # Root as the test sees it: in a sandbox's user namespace, as every owner
  # the namespace does not map, the overflow uid.
  NOVA_TEST_ROOT_UID=$(cat /proc/sys/kernel/overflowuid)
  export NOVA_TEST_ROOT_UID
}

teardown() { teardown_scratch; }

# <text>'s bytes in hex, as the panel sends a password (Model.passwordHex).
hex() { printf '0x%s' "$(printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n')"; }

# What the panel gives a join on stdin (Model.joinInput): the identity and
# the password, in hex, a line each.
input() { printf '%s\n%s\n' "$(hex "$1")" "$(hex "$2")"; } # identity password

# Bytes in hex as the text they are.
unhex() { printf '%b' "$(sed 's/^0x//; s/../\\x&/g' <<<"$1")"; }

# The calls the stubs noted, the uuid as U.
calls() { sed "s/$uuid/U/g" "$HOME/stub-calls"; }

# The join of <ssid> as <identity>, given <password>, as the panel asks it.
joining() { # password ssid identity argument...
  local password=$1 ssid=$2 identity=$3
  shift 3
  input "$identity" "$password" | "$join" join "$ssid" "$@"
}

# That of eduroam on wlp9s0 as ana@uni.it, checked.
checked() { # password
  joining "$1" eduroam ana@uni.it wlp9s0 check uni.it
}

# The call that makes the join's profile, for ana@uni.it: its outer
# identity anonymous@ the realm.
made() { # checks...
  local line="nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.anonymous-identity anonymous@uni.it 802-1x.auth-timeout 8"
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
kept() { grep "^$uuid" "$HOME/nmcli-profiles" | cut -f3-12; }

# Its other settings, <property>=<value> split by ";".
kept_others() { grep "^$uuid" "$HOME/nmcli-profiles" | cut -f13; }

# The prompt's history, wherever nmcli would have written it, what is left
# in the runtime dir but the lock, what is left running of a join (its
# watcher, nmcli's attempt), and a certificate's copy whose profile is gone:
# nothing, all four.
no_trace() {
  [ ! -e "$XDG_CACHE_HOME/nmcli-history" ]
  [ ! -e "$HOME/.cache/nmcli-history" ]
  [ -z "$(ls -A "$XDG_RUNTIME_DIR" | grep -vx "$lock")" ]
  [ -z "$(strays)" ]
  no_stray_copies
}

no_stray_copies() { [ -z "$(stray_copies)" ]; }

# The copies of certificates whose profiles NetworkManager has not.
stray_copies() {
  local one
  for one in "$certs"/*; do
    [[ -e $one ]] || continue
    one=${one##*/}
    grep -q "^${one%.crt}"$'\t' "$HOME/nmcli-profiles" || printf '%s\n' "$one"
  done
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
  # Before the attempt, the profiles looked through for another's to join
  # into (none: none to read), the profile made and its password set; the
  # profiles gone through once it joined (its own alone, passed over).
  [ "$(calls)" = "$listed
$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)
nmcli connection edit uuid U
$cursor_read
$up
$named
$listed
$sieved uuid U" ]
  # The identity, then the password, at nmcli's prompt, and saved; on no
  # command line.
  [ "$(sed -n 1p "$HOME/nmcli-set")" = 802-1x.identity=ana@uni.it ]
  [ "$(sed -n 3p "$HOME/nmcli-set")" = save ]
  given=$(sed -n '2s/^802-1x.password-raw=//p' "$HOME/nmcli-set")
  [ "$given" = "$(hex "  pa ss  ")" ]
  [ "$(unhex "$given")" = "  pa ss  " ]
  fails grep -q "pa ss\|$given\|ana@uni.it" "$HOME/stub-calls"
  [[ ";$(kept_others);" == *";802-1x.identity=ana@uni.it;"* ]]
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
  [ "$(unhex "$(sed -n '2s/^802-1x.password-raw=//p' "$HOME/nmcli-set")")" = "   " ]
  rm "$HOME/nmcli-set"
  run checked $'two\nlines'
  [ "$status" -eq 0 ]
  [ "$(unhex "$(sed -n '2s/^802-1x.password-raw=//p' "$HOME/nmcli-set")")" = $'two\nlines' ]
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
  [ "$(calls | sed -n 2p)" = "$(made)" ]
}

@test "checked, the server's domain is needed: the system's trust alone is no check; with none, and no profile of anything else's to stand in, 15, nothing made" {
  run joining secret eduroam ana wlp9s0 check
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/stub-calls" ]
  run joining secret eduroam ana wlp9s0 check ''
  [ "$status" -eq 15 ]
  [ "$(calls)" = "$listed" ]
  eventually no_trace
}

@test "a certificate wpa_supplicant refused for this network, on this card, in this attempt: the server could not be confirmed, and the profile is taken away" {
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "wlp9s0: CTRL-EVENT-EAP-STARTED EAP authentication started" "$cert_error" "wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 10 ]
  [ "$(calls | tail -n 5)" = "$cursor_read
$up
$lines_read
nmcli connection delete uuid U
$listed" ]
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

@test "joined, Nova's earlier profiles for the network go, rc.15's among them; no one else's: a VPN's, a passphrase's, another method's that checks nothing, another name's" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  novas 2222bbbb-0000-4000-8000-000000000002 eduroam-guest eduroam-guest
  profile 3333cccc-0000-4000-8000-000000000003 vpn eduroam '' '' '' '' '' '' '' '' yes
  profile 4444dddd-0000-4000-8000-000000000004 wireguard eduroam '' '' '' '' '' '' '' '' yes
  profile 5555eeee-0000-4000-8000-000000000005 802-11-wireless eduroam eduroam wpa-psk '' '' '' '' '' '' yes
  profile 7777aaaa-0000-4000-8000-000000000007 802-11-wireless eduroam eduroam wpa-eap ttls pap 8 '' yes '' yes
  novas 8888bbbb-0000-4000-8000-000000000008 'eduroam 1' eduroam
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
  # Only the Wi-Fi profiles are read, all of their names and SSIDs in one
  # call, and only those for the network one by one ('eduroam 1' is one).
  fails grep -q "uuid 3333\|uuid 4444" "$HOME/stub-calls"
  grep -qx "$sieved uuid 1111aaaa-0000-4000-8000-000000000001 uuid 2222bbbb-0000-4000-8000-000000000002 uuid 5555eeee-0000-4000-8000-000000000005 uuid 7777aaaa-0000-4000-8000-000000000007 uuid 8888bbbb-0000-4000-8000-000000000008" "$HOME/stub-calls"
  fails grep -q "$shape 2222\|$name_read 2222" "$HOME/stub-calls"
  grep -qx "$shape 8888bbbb-0000-4000-8000-000000000008" "$HOME/stub-calls"
  [ "$(left | cut -f1 | sort | tr '\n' ' ')" = "2222bbbb-0000-4000-8000-000000000002 3333cccc-0000-4000-8000-000000000003 4444dddd-0000-4000-8000-000000000004 5555eeee-0000-4000-8000-000000000005 7777aaaa-0000-4000-8000-000000000007 8888bbbb-0000-4000-8000-000000000008 U " ]
}

# An eduroam installer's profile for the network (CAT's, geteduroam's): its
# school's certificate, a file in the user's own config dir, the server's
# name, TTLS with PAP, the identity and outer identity it was given ("" for
# none), and when NetworkManager used it last.
p6=6666ffff-0000-4000-8000-000000000006
ca=''
installer() { # [identity [outer identity]]
  local identity=${1-old@uni.it} outer=${2-anon@uni.it} others
  ca=$HOME/.config/cat_installer/ca.pem
  mkdir -p "${ca%/*}"
  printf 'a certificate\n' >"$ca"
  others="802-1x.altsubject-matches=DNS:radius.uni.it;connection.timestamp=1700000000"
  [[ -z $identity ]] || others+=";802-1x.identity=$identity"
  [[ -z $outer ]] || others+=";802-1x.anonymous-identity=$outer"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$ca" no '' yes "$others"
}

# The call that makes Nova's own profile for ana@uni.it with the
# installer's checks, methods and outer identity.
made_from_installer() {
  printf '%s\n' "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap ttls 802-1x.phase2-auth pap 802-1x.anonymous-identity anon@uni.it 802-1x.auth-timeout 8 802-1x.ca-cert $certs/U.crt 802-1x.altsubject-matches DNS:radius.uni.it"
}

# Whether a folder above <path> has the sticky bit, as /tmp has (the tests
# are there unless TMPDIR says otherwise; CI's is a folder of its own): a
# folder of certificates below one checks too little. A case that a folder
# of them checks too little for another reason shows nothing there, as it
# would check too little all the same: such a case is left out there, or
# its test skipped.
sticky_above() { # path
  local p=$1
  while [[ $p == */* && $p != / ]]; do
    p=${p%/*} p=${p:-/}
    [[ ! -k $p ]] || return 0
  done
  return 1
}

# Whether the installer's profile was only ever read: never edited,
# joined, changed or deleted.
only_read() { fails grep -q "connection \(edit\|up\|modify\|delete\) uuid $p6" "$HOME/stub-calls"; }

@test "a profile of anything else's that holds the server to its name (an installer's): the join makes Nova's own with its checks, its methods and its outer identity, whatever was asked; that profile is never changed" {
  for how in check unchecked; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls" "$HOME/nmcli-set"
    novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
    installer
    before=$(grep "^$p6" "$HOME/nmcli-profiles")
    asked=("$how")
    [[ $how != check ]] || asked+=(other.it)
    run joining "  pa ss  " eduroam ana@uni.it wlp9s0 "${asked[@]}"
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made_from_installer)" ]
    [ "$(cat "$HOME/nmcli-set")" = "802-1x.identity=ana@uni.it
802-1x.password-raw=$(hex "  pa ss  ")
save" ]
    grep -qx "nmcli --wait 90 connection up uuid $uuid ifname wlp9s0" "$HOME/stub-calls"
    only_read
    [ "$(grep "^$p6" "$HOME/nmcli-profiles")" = "$before" ]
    # Nova's own, named as the network, with autoconnect; its earlier one
    # gone.
    [ "$(left | LC_ALL=C sort)" = "$(printf '%s\teduroam (uni)\nU\teduroam' "$p6")" ]
    [ "$(kept)" = "$(printf '%s\t' eduroam eduroam wpa-eap ttls pap 8 "$certs/$uuid.crt" '' '')yes" ]
    cmp "$ca" "$certs/$uuid.crt"
  done
  eventually no_trace
}

@test "the TLS versions a profile of anything else's allows are taken with its checks, as a number: its phase1-auth-flags as nmcli writes them, a number with its names, or the names; none, none; never its leave to pass a certificate out of its dates, nor a bit or a name of no TLS version" {
  for given in '0x5 (tls-1-0-disable, tls-1-2-disable)|0x5' 'tls-1-0-disable, tls-1-1-disable|0x3' \
    '0x0 (none)|' 'none|' '0xd (tls-1-0-disable, tls-1-2-disable, tls-disable-time-checks)|0x5' \
    '0x8 (tls-disable-time-checks)|' 'tls-disable-time-checks, tls-1-0-disable|0x1' 'tls-disable-time-checks|' \
    '0x18 (tls-disable-time-checks, tls-1-3-disable)|0x10' '13|0x5' '0x120 (tls-1-0-enable, tls-1-3-enable)|0x120' \
    'tls-1-2-enable, tls-1-3-disable|0x90' '0x20d|0x5' 'tls-1-1-disable, tls-made-up|0x2' 'made-up|'; do
    IFS='|' read -r flags taken <<<"$given"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    installer
    sed -i "s/\$/;802-1x.phase1-auth-flags=$flags/" "$HOME/nmcli-profiles"
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made_from_installer)${taken:+ 802-1x.phase1-auth-flags $taken}" ]
  done
}

@test "the checks taken are those of the identity's realm, a profile's identity's or its outer identity's: another school's would send the identity elsewhere; of several, the one NetworkManager used last; an identity of no realm, the user's or the profile's, none" {
  installer
  # Another realm's: Nova's own check, against the domain.
  run joining secret eduroam bob@corp.it wlp9s0 check corp.it
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.anonymous-identity anonymous@corp.it 802-1x.auth-timeout 8 802-1x.system-ca-certs yes 802-1x.domain-suffix-match corp.it" ]
  # With no domain to check against, nothing: an identity of another realm,
  # or of none.
  for who in bob@corp.it bob; do
    rm -f "$HOME/stub-calls"
    run joining secret eduroam "$who" wlp9s0 check ''
    [ "$status" -eq 15 ]
    fails grep -q "connection add" "$HOME/stub-calls"
  done
  # The outer identity's realm alone, or the identity's alone: in capitals
  # too, the same realm.
  for given in "'' anon@uni.it" "old@uni.it ''"; do
    eval "set -- $given"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    installer "$1" "$2"
    run joining secret eduroam ana@Uni.IT wlp9s0 check ''
    [ "$status" -eq 0 ]
    grep -q "^nmcli connection add .* 802-1x.eap ttls .* 802-1x.ca-cert $certs/$uuid.crt 802-1x.altsubject-matches DNS:radius.uni.it$" "$HOME/stub-calls"
    # An identity or outer identity the profile has not is no realm "".
    run joining secret eduroam bob wlp9s0 check ''
    [ "$status" -eq 15 ]
  done
  # Nor is one of no realm ("anonymous", as some guides give): an identity
  # of none takes nothing from it.
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  installer old@uni.it anonymous
  run "$join" look eduroam </dev/null
  [ "$output" = saved:uni.it ]
  run joining secret eduroam bob wlp9s0 check ''
  [ "$status" -eq 15 ]
  fails grep -q "connection add" "$HOME/stub-calls"
  run joining secret eduroam bob wlp9s0 check uni.it
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity anonymous 802-1x.auth-timeout 8 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it" ]
  # Of two, the newer.
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  installer
  profile 9999aaaa-0000-4000-8000-000000000009 802-11-wireless 'eduroam (guide)' eduroam wpa-eap peap mschapv2 0 '' yes uni.it yes '802-1x.identity=old@uni.it;connection.timestamp=1800000000'
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity anonymous 802-1x.auth-timeout 8 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it" ]
}

@test "a profile of anything else's that checks too little counts for nothing, and the look says so: an authority alone (the system's bundle as a file, a folder, a school's own, beside the system's or not), a subject-match, a server named by an email address or a URI, a public suffix, a list with one, a name without an authority" {
  printf 'a certificate\n' >"$HOME/ca.pem"
  # Its certificate, system CAs, domain-suffix-match and other settings.
  cases=(
    "/etc/ssl/certs/ca-certificates.crt|no||"
    "|no||802-1x.ca-path=/etc/ssl/certs"
    "$HOME/ca.pem|no||"
    "$HOME/ca.pem|yes||"
    "|yes||802-1x.subject-match=radius.uni.it"
    "$HOME/ca.pem|no||802-1x.subject-match=/CN=radius.uni.it"
    "|yes|ac.uk|"
    "|yes|uni.it;co.uk|"
    "|yes||802-1x.altsubject-matches=EMAIL:radius@uni.it"
    "|yes||802-1x.altsubject-matches=URI:https://radius.uni.it"
    "|yes||802-1x.altsubject-matches=DNS:radius.uni.it,EMAIL:x@gmail.com"
    "|yes||802-1x.altsubject-matches=DNS:co.uk"
    "|yes||802-1x.altsubject-matches=dns:radius.uni.it"
    "|yes||802-1x.domain-match=co.uk"
    "|yes||802-1x.domain-match=radius.uni.it<SEMI>github.io"
    "|yes||802-1x.domain-match=10.0.0.1"
    "|no|uni.it|"
    "|no||802-1x.domain-match=radius.uni.it"
  )
  for one in "${cases[@]}"; do
    IFS='|' read -r cert system domain others <<<"$one"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile 7777aaaa-0000-4000-8000-000000000007 802-11-wireless 'eduroam (guide)' eduroam wpa-eap peap mschapv2 0 "$cert" "$system" "$domain" yes "802-1x.identity=old@uni.it${others:+;$others}"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 15 ]
    [ "$(left | cut -f1 | LC_ALL=C sort | tr '\n' ' ')" = "7777aaaa-0000-4000-8000-000000000007 U " ]
  done
}

@test "a server is held to its name by domain-match or by the DNS names of altsubject-matches, every one its own (no public suffix), or by a domain-suffix-match so; a weak match beside one takes nothing away" {
  for others in 802-1x.domain-match=radius.uni.it '802-1x.domain-match=radius.uni.it<SEMI>radius2.uni.it' \
    802-1x.altsubject-matches=DNS:radius.uni.it,DNS:radius2.uni.it '802-1x.altsubject-matches=DNS:radius.uni.it, DNS:radius2.uni.it' \
    '802-1x.altsubject-matches=EMAIL:x@gmail.com;802-1x.domain-match=radius.uni.it' \
    '802-1x.domain-match=co.uk;802-1x.domain-suffix-match=uni.it'; do
    rm -f "$HOME/nmcli-profiles"
    profile 7777aaaa-0000-4000-8000-000000000007 802-11-wireless 'eduroam (guide)' eduroam wpa-eap peap mschapv2 0 '' yes '' yes "802-1x.identity=old@uni.it;$others"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = saved:uni.it ]
  done
}

@test "a certificate taken from another's profile is copied into a file of Nova's own, the user's alone, by the profile's uuid: the other's file changed or gone changes nothing; the copy goes with its profile, and once a profile forgotten elsewhere is gone" {
  installer
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "$(made_from_installer)" ]
  cmp "$ca" "$certs/$uuid.crt"
  [ "$(stat -c %a "$certs/$uuid.crt")" = 600 ]
  [ "$(stat -c %a "$certs")" = 700 ]
  # The other's file changed, or gone: Nova's is as it was.
  printf 'another\n' >"$ca"
  rm "$ca"
  [ "$(cat "$certs/$uuid.crt")" = "a certificate" ]
  # A profile of Nova's forgotten in the panel (NetworkManager's alone):
  # its copy goes at the next join; one of a profile still there, and a file
  # not named as a copy of Nova's, stay.
  sed -i "s/^$uuid\t/1111aaaa-0000-8000-8000-6e6f76610001\t/" "$HOME/nmcli-profiles"
  mv "$certs/$uuid.crt" "$certs/1111aaaa-0000-8000-8000-6e6f76610001.crt"
  printf 'x\n' >"$certs/2222aaaa-0000-8000-8000-6e6f76610002.crt"
  printf 'x\n' >"$certs/notes.crt"
  run joining secret corp bob@corp.it wlp9s0 check corp.it
  [ "$status" -eq 0 ]
  [ "$(ls "$certs")" = "1111aaaa-0000-8000-8000-6e6f76610001.crt
notes.crt" ]
  # A join that fails takes its copy with its profile.
  rm -f "$certs"/*
  installer
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$cert_error" >"$HOME/journal"
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 13 ]
  [ -z "$(ls -A "$certs")" ]
  # A folder there already that others can read is made the user's alone.
  chmod 755 "$certs"
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls" "$HOME/nmcli-up-exit" "$HOME/journal"
  installer
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$certs")" = 700 ]
  eventually no_trace
}

@test "a certificate that could not be copied is said so, and nothing is joined" {
  installer
  mkdir -p "$certs/$uuid.crt"
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 1 ]
  [ "$output" = "join-enterprise: the certificate could not be copied ($(realpath "$ca"))" ]
  fails grep -q 'connection add' "$HOME/stub-calls"
  rmdir "$certs/$uuid.crt"
  eventually no_trace
}

@test "a certificate of root's, the system's bundle as school guides give it, is taken by its path, where its links lead, never copied: no one else can change it, and a copy would go on trusting an authority the system has since dropped" {
  bundle=/etc/ssl/certs/ca-certificates.crt
  [ -s "$bundle" ]
  profile "$p6" 802-11-wireless 'eduroam (guide)' eduroam wpa-eap ttls pap 0 "$bundle" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  run "$join" look eduroam </dev/null
  [ "$output" = saved:uni.it ]
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  calls | grep 'connection add' | grep -q " 802-1x.auth-timeout 8 802-1x.ca-cert $(realpath "$bundle") 802-1x.altsubject-matches DNS:radius.uni.it$"
  [ -z "$(ls -A "$certs" 2>/dev/null)" ]
  only_read
}

@test "a certificate, or a folder of them, reached by a link in a folder others can change is named in Nova's profile where the links lead: that link could be pointed elsewhere after the join, at a certificate of anyone's" {
  bundle=/etc/ssl/certs/ca-certificates.crt
  [ -s "$bundle" ]
  mkdir -m 700 "$HOME/own"
  mkdir -m 777 "$HOME/open"
  ln -s "$HOME/open/bundle" "$HOME/own/bundle"
  ln -s "$bundle" "$HOME/open/bundle"
  ln -s "$HOME/open/certs" "$HOME/own/certs"
  ln -s "${bundle%/*}" "$HOME/open/certs"
  for given in "$HOME/own/bundle||802-1x.ca-cert $(realpath "$bundle")" \
    "|802-1x.ca-path=$HOME/own/certs;|802-1x.ca-path $(realpath "${bundle%/*}")"; do
    IFS='|' read -r cert others taken <<<"$given"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes "${others}802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 0 ]
    calls | grep 'connection add' | grep -q " 802-1x.auth-timeout 8 $taken 802-1x.altsubject-matches DNS:radius.uni.it$"
  done
  [ -z "$(ls -A "$certs" 2>/dev/null)" ]
}

@test "the tests' NOVA_TEST_ROOT_UID counts only where no uid is root's, as in their sandbox: where root's is mapped, as in a session, a file of the uid it names is no one's to trust" {
  source <(sed -n '/^root_unmapped() {/,/^}/p' "$join")
  # A session's map, the whole range from 0; one that maps root among
  # others; the tests' sandbox's (bwrap's, unshare -c's), the user alone;
  # several ranges, none from 0; one with nothing in it; none.
  printf '         0          0 4294967295\n' >"$SCRATCH/session"
  printf '      1000       1000          1\n         0     100000      65536\n' >"$SCRATCH/root-too"
  printf '      1000       1000          1\n' >"$SCRATCH/user"
  printf '      1000       1000          1\n    100000     100000      65536\n' >"$SCRATCH/users"
  : >"$SCRATCH/empty"
  fails root_unmapped "$SCRATCH/session"
  fails root_unmapped "$SCRATCH/root-too"
  root_unmapped "$SCRATCH/user"
  root_unmapped "$SCRATCH/users"
  fails root_unmapped "$SCRATCH/empty"
  fails root_unmapped "$SCRATCH/gone"
  # The script asks its own namespace's. Where the tests run with root's
  # uid mapped (a session), and not as root, a file of the user's named by
  # the variable is still the user's own: copied, not taken by its path.
  if ! root_unmapped /proc/self/uid_map && (($(id -u) != 0)); then
    installer
    NOVA_TEST_ROOT_UID=$(id -u)
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made_from_installer)" ]
    NOVA_TEST_ROOT_UID=$(cat /proc/sys/kernel/overflowuid)
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  fi
  # In a namespace that maps the user alone, as the tests' sandbox does,
  # root's own files show as the overflow uid, and are root's by it.
  unshare -c true 2>/dev/null || skip "no user namespaces here (unshare -c)"
  bundle=/etc/ssl/certs/ca-certificates.crt
  [ -s "$bundle" ]
  profile "$p6" 802-11-wireless 'eduroam (guide)' eduroam wpa-eap ttls pap 0 "$bundle" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  [ "$(unshare -c stat -L -c %u "$bundle")" = "$NOVA_TEST_ROOT_UID" ]
  run unshare -c "$join" look eduroam </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = saved:uni.it ]
}

@test "nmcli refusing to make the profile leaves no copy of the certificate behind" {
  installer
  echo 1 >"$HOME/nmcli-add-exit"
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$certs")" ]
  eventually no_trace
}

@test "a certificate, or a folder of them, that someone other than root and the user could change checks too little: writable by others, or in a folder that is, as written or where its links lead; one in /tmp, the user's own, is theirs" {
  dir=$HOME/cat
  mkdir -p "$dir" "$HOME/open" "$HOME/sticky"
  cases=(
    "666|755|ca"
    "644|777|ca"
    "644|775|ca"
    "644|755|link"
    "644|755|folder-open"
  )
  # A name in the folder is looked at only for Nova's profile, which names
  # the folder (no sticky folder above it).
  sticky_above "$HOME" || cases+=("644|755|folder-member")
  for one in "${cases[@]}"; do
    IFS='|' read -r file folder how <<<"$one"
    rm -rf "$dir" "$HOME/nmcli-profiles" "$HOME/stub-calls"
    mkdir -m "$folder" "$dir"
    printf 'a certificate\n' >"$dir/ca.pem"
    chmod "$file" "$dir/ca.pem"
    cert=$dir/ca.pem others=''
    case $how in
      link) chmod 777 "$HOME/open"; ln -sfn "$dir/ca.pem" "$HOME/open/ca.pem"; cert=$HOME/open/ca.pem ;;
      folder-open) chmod 777 "$dir"; cert='' others="802-1x.ca-path=$dir;" ;;
      folder-member) chmod 666 "$dir/ca.pem"; cert='' others="802-1x.ca-path=$dir;" ;;
    esac
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes "${others}802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 15 ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  done
  # Kept so, a folder of them is taken by its path (the user's own where
  # no folder above it has the sticky bit), and a file in a folder with
  # the sticky bit (as /tmp is) is the user's own, copied.
  chmod 755 "$dir" "$HOME/open"
  chmod 644 "$dir/ca.pem"
  chmod 1777 "$HOME/sticky"
  printf 'a certificate\n' >"$HOME/sticky/ca.pem"
  given=()
  sticky_above "$dir" || given+=("|802-1x.ca-path=$dir;|802-1x.ca-path $(realpath "$dir")")
  given+=("|802-1x.ca-path=/etc/ssl/certs;|802-1x.ca-path $(realpath /etc/ssl/certs)" "$HOME/sticky/ca.pem||802-1x.ca-cert $certs/U.crt"
    "$HOME/open/ca.pem||802-1x.ca-cert $certs/U.crt")
  for one in "${given[@]}"; do
    IFS='|' read -r cert others taken <<<"$one"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes "${others}802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$output" = saved:uni.it ]
    run joining secret eduroam ana@uni.it wlp9s0 check ''
    [ "$status" -eq 0 ]
    calls | grep 'connection add' | grep -q " 802-1x.auth-timeout 8 $taken 802-1x.altsubject-matches DNS:radius.uni.it$"
  done
  cmp "$HOME/open/ca.pem" "$certs/$uuid.crt"
}

@test "a folder of certificates with the sticky bit (/var/tmp, one of the user's at 1777), or below one, checks too little: anyone can add a certificate to it, which NetworkManager would trust at every sign-in" {
  mkdir -m 1777 "$HOME/shared"
  chmod 1777 "$HOME/shared"
  mkdir -m 755 "$HOME/shared/certs"
  printf 'a certificate\n' >"$HOME/shared/certs/ca.pem"
  folders=("$HOME/shared" "$HOME/shared/certs")
  [[ ! -k /var/tmp ]] || folders+=(/var/tmp)
  for folder in "${folders[@]}"; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=$folder;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  done
}

@test "a certificate of root's in a folder with the sticky bit (/tmp), or below one, is copied as the user's are, never taken by its path: once it is gone, as /tmp's files go after 10 days, anyone could make a file of its name; one in a folder anyone can write to, the sticky bit aside, checks too little" {
  unshare -c true 2>/dev/null || skip "no user namespaces here (unshare -c)"
  # The user's own files stand in for root's: the tests name the user's uid
  # as root's too, which counts where no uid is root's (unshare -c).
  NOVA_TEST_ROOT_UID="$NOVA_TEST_ROOT_UID $(id -u)"
  mkdir -m 1777 "$HOME/tmp"
  chmod 1777 "$HOME/tmp"
  mkdir -m 755 "$HOME/tmp/dl" "$HOME/etc"
  for file in "$HOME/tmp/uni-ca.pem" "$HOME/tmp/dl/uni-ca.pem" "$HOME/etc/uni-ca.pem"; do printf 'a certificate\n' >"$file"; done
  given=("$HOME/tmp/uni-ca.pem|$certs/U.crt" "$HOME/tmp/dl/uni-ca.pem|$certs/U.crt")
  # Taken by its path where no folder above it has the sticky bit.
  sticky_above "$HOME" || given+=("$HOME/etc/uni-ca.pem|$(realpath "$HOME/etc/uni-ca.pem")")
  input ana@uni.it secret >"$SCRATCH/in"
  for one in "${given[@]}"; do
    IFS='|' read -r cert taken <<<"$one"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
    run unshare -c "$join" join eduroam wlp9s0 check '' <"$SCRATCH/in"
    [ "$status" -eq 0 ]
    calls | grep 'connection add' | grep -q " 802-1x.auth-timeout 8 802-1x.ca-cert $taken 802-1x.altsubject-matches DNS:radius.uni.it$"
  done
  # Neither copied nor taken in a folder anyone can write to that has no
  # sticky bit: anyone could rename it away and put theirs in its place.
  mkdir -m 777 "$HOME/open"
  chmod 777 "$HOME/open"
  printf 'a certificate\n' >"$HOME/open/uni-ca.pem"
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls" "$certs/$uuid.crt"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$HOME/open/uni-ca.pem" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  run unshare -c "$join" look eduroam </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = unchecked ]
  run unshare -c "$join" join eduroam wlp9s0 check uni.it <"$SCRATCH/in"
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  [ ! -e "$certs/$uuid.crt" ]
  eventually no_trace
}

@test "the check of a certificate of root's, as it runs where no user namespace can be made (CI's container): one in a folder with the sticky bit, or below one, or on a FUSE, network or kernel's filesystem, is copied, never taken by its path; one below no such folder is taken by its path" {
  # The script's own check, the user's uid counted as root's: the user's
  # files stand in for root's, with no namespace to map them.
  source <(sed -n '/^roots=" 0 "$/p; /^root_unmapped() {/,/^}/p; /^\[\[ ! \${NOVA_TEST_ROOT_UID-}/p; /^kept() {/,/^}/p; /^by_root() {/,/^}/p; /^found() {/,/^}/p; /^certs_kept() {/,/^}/p' "$join")
  roots+="$(id -u) "
  declare -A field
  mkdir -m 1777 "$HOME/tmp"
  chmod 1777 "$HOME/tmp"
  mkdir -m 755 "$HOME/tmp/dl" "$HOME/etc"
  for file in "$HOME/tmp/uni-ca.pem" "$HOME/tmp/dl/uni-ca.pem" "$HOME/etc/uni-ca.pem"; do printf 'a certificate\n' >"$file"; done
  for cert in "$HOME/tmp/uni-ca.pem" "$HOME/tmp/dl/uni-ca.pem"; do
    field=([802-1x.ca-cert]=$cert)
    found
    [ "$ca_real" = "$(realpath -e "$cert")" ]
    by_root "$ca_real"
    [ "$ca_by_path" = 0 ]
    # And it is kept, to copy.
    certs_kept
  done
  # Taken by its path where no folder above it has the sticky bit.
  if ! sticky_above "$HOME"; then
    field=([802-1x.ca-cert]=$HOME/etc/uni-ca.pem)
    found
    [ "$ca_by_path" = 1 ]
    # But not on a filesystem whose owners are what a program or a server
    # says (the user's sshfs, an NFS share), or one of the kernel's
    # mounted elsewhere, as stat -f says they are: copied.
    mkdir -m 755 "$HOME/fuse" "$HOME/kernel" "$HOME/nfs"
    printf 'a certificate\n' >"$HOME/fuse/uni-ca.pem"
    printf 'a certificate\n' >"$HOME/kernel/uni-ca.pem"
    printf 'a certificate\n' >"$HOME/nfs/uni-ca.pem"
    cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
[[ " \$* " == *' -f '* ]] || exec /usr/bin/stat "\$@"
paths=() seen=0
for arg; do
  if ((seen)); then paths+=("\$arg"); elif [[ \$arg == -- ]]; then seen=1; fi
done
for path in "\${paths[@]}"; do
  case \$path in
    "$HOME/fuse" | "$HOME/fuse/"*) echo fuse ;;
    "$HOME/kernel" | "$HOME/kernel/"*) echo proc ;;
    "$HOME/nfs" | "$HOME/nfs/"*) echo nfs ;;
    *) /usr/bin/stat -f -c %T -- "\$path" || exit 1 ;;
  esac
done
STAT
    chmod 755 "$SCRATCH/bin/stat"
    # This shell found stat before: it is to look for it again.
    hash -r
    for cert in "$HOME/fuse/uni-ca.pem" "$HOME/kernel/uni-ca.pem" "$HOME/nfs/uni-ca.pem"; do
      field=([802-1x.ca-cert]=$cert)
      found
      by_root "$ca_real"
      [ "$ca_by_path" = 0 ]
      certs_kept
    done
  fi
}

@test "a folder of certificates with a name in it that leads through a folder others can change, followed a step at a time (a link's target read whole), or to nothing there yet, or into /proc, /sys or /dev, checks too little: that step could be pointed, or that name made, at a certificate of anyone's" {
  if sticky_above "$HOME"; then
    # CI gives the tests a TMPDIR not below /tmp (ci.yml), and there a test
    # fails rather than skips (needs): a skip would pass what never ran.
    needs "a home with no folder with the sticky bit above it (a TMPDIR not below /tmp)"
  fi
  c=$(find /etc/ssl/certs -maxdepth 1 -name '*.0' | head -n 1)
  [ -n "$c" ]
  mkdir -m 777 "$HOME/open"
  chmod 777 "$HOME/open"
  ln -s "$c" "$HOME/open/step"
  # The user's own folders, below one with the sticky bit or one anyone can
  # write to: that one's owner can rename them away and put others there.
  mkdir -m 1777 "$HOME/sticky"
  chmod 1777 "$HOME/sticky"
  mkdir -m 755 "$HOME/sticky/own" "$HOME/open/own" "$HOME/open/f" "$HOME/good"
  ln -s "$c" "$HOME/sticky/own/step"
  ln -s "$c" "$HOME/open/own/step"
  cp "$c" "$HOME/good/c.pem"
  # A link whose target ends in a line break, a name in the user's own
  # folder that leads on into the open one: read without the line break,
  # the way would end at good/c.pem.
  ln -s "$HOME/good/c.pem"$'\n' "$HOME/good/hop"
  ln -s "$HOME/open/step" "$HOME/good/c.pem"$'\n'
  for how in through relative later below-sticky below-open back line-break proc dev sys; do
    rm -rf "$HOME/cadir" "$HOME/nmcli-profiles" "$HOME/stub-calls"
    mkdir -m 700 "$HOME/cadir"
    case $how in
      through) ln -s "$HOME/open/step" "$HOME/cadir/${c##*/}" ;;
      relative) ln -s ../open/step "$HOME/cadir/${c##*/}" ;;
      later) ln -s "$HOME/open/later.pem" "$HOME/cadir/${c##*/}" ;;
      below-sticky) ln -s "$HOME/sticky/own/step" "$HOME/cadir/${c##*/}" ;;
      below-open) ln -s "$HOME/open/own/step" "$HOME/cadir/${c##*/}" ;;
      # Into a folder of the open one, and back out of it by "..": once it
      # is a link, ".." leads wherever that link does.
      back) ln -s "$HOME/open/f/../../good/c.pem" "$HOME/cadir/${c##*/}" ;;
      line-break) ln -s "$HOME/good/hop" "$HOME/cadir/${c##*/}" ;;
      # Each process's own root: the system's for NetworkManager too, but
      # what /proc/self leads to is whoever reads it.
      proc) ln -s "/proc/self/root$c" "$HOME/cadir/${c##*/}" ;;
      # A terminal not there yet: anyone who opens one gets that name.
      dev) ln -s /dev/pts/987654 "$HOME/cadir/${c##*/}" ;;
      sys) ln -s /sys/nova-test-none.pem "$HOME/cadir/${c##*/}" ;;
    esac
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=$HOME/cadir;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
  done
  # Straight to the system's: kept; and the system's own folder of them,
  # whose names lead into root's folders.
  rm -f "$HOME/cadir/${c##*/}" "$HOME/nmcli-profiles"
  ln -s "$c" "$HOME/cadir/${c##*/}"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=$HOME/cadir;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
  run "$join" look eduroam </dev/null
  [ "$output" = saved:uni.it ]
  rm -f "$HOME/nmcli-profiles"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=/etc/ssl/certs;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
  run "$join" look eduroam </dev/null
  [ "$output" = saved:uni.it ]
}

@test "a folder of certificates, or a name in one, on a filesystem of the kernel's (proc, sysfs, devpts) mounted elsewhere than /proc, /sys and /dev, or on a FUSE one (sshfs) or a network one (NFS, SMB), checks too little: what is there is each process's own, or anyone's, and a FUSE or network one's owners are what its program or server says" {
  if sticky_above "$HOME"; then
    needs "a home with no folder with the sticky bit above it (a TMPDIR not below /tmp)"
  fi
  c=$(find /etc/ssl/certs -maxdepth 1 -name '*.0' | head -n 1)
  [ -n "$c" ]
  mkdir -m 755 "$HOME/remote" "$HOME/kernel" "$HOME/devices" "$HOME/nfs" "$HOME/cifs" "$HOME/smb2" "$HOME/local" "$HOME/via"
  for dir in remote kernel devices nfs cifs smb2 local; do cp "$c" "$HOME/$dir/c.pem"; done
  # A name in a folder of the user's own that leads onto the FUSE one.
  ln -s "$HOME/remote/c.pem" "$HOME/via/c.pem"
  # As stat reads them: the user's sshfs, arch-chroot's /mnt/proc, a
  # devpts elsewhere, NFS and SMB shares (named nfs, cifs and smb2).
  cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
[[ " \$* " == *' -f '* ]] || exec /usr/bin/stat "\$@"
paths=() seen=0
for arg; do
  if ((seen)); then paths+=("\$arg"); elif [[ \$arg == -- ]]; then seen=1; fi
done
for path in "\${paths[@]}"; do
  case \$path in
    "$HOME/remote" | "$HOME/remote/"*) echo fuse ;;
    "$HOME/kernel" | "$HOME/kernel/"*) echo proc ;;
    "$HOME/devices" | "$HOME/devices/"*) echo devpts ;;
    "$HOME/nfs" | "$HOME/nfs/"*) echo nfs ;;
    "$HOME/cifs" | "$HOME/cifs/"*) echo cifs ;;
    "$HOME/smb2" | "$HOME/smb2/"*) echo smb2 ;;
    *) /usr/bin/stat -f -c %T -- "\$path" || exit 1 ;;
  esac
done
STAT
  chmod 755 "$SCRATCH/bin/stat"
  for one in remote kernel devices nfs cifs smb2 via local; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=$HOME/$one;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    if [[ $one == local ]]; then
      [ "$output" = saved:uni.it ]
    else
      [ "$output" = unchecked ]
    fi
  done
  # Joined, the FUSE one is not named in Nova's profile.
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 '' no '' yes "802-1x.ca-path=$HOME/remote;802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
  run joining secret eduroam ana@uni.it wlp9s0 check uni.it
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
}

@test "a path the certificate check found that is gone when it looks at its owner and mode, as another account can make one go for that moment, is not kept: the profile counts for nothing, and nothing of that account's is copied" {
  c=$(find /etc/ssl/certs -maxdepth 1 -name '*.0' | head -n 1)
  [ -n "$c" ]
  mkdir -m 777 "$HOME/open"
  chmod 777 "$HOME/open"
  printf 'a certificate\n' >"$HOME/open/ca.pem"
  mkdir -m 700 "$HOME/cadir"
  ln -s "$HOME/open/later.pem" "$HOME/cadir/${c##*/}"
  : >"$HOME/open/later.pem"
  # The other account, which can write to that folder, moves it away while
  # stat looks at what the check found, back after, and puts a certificate
  # of its own in it.
  cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
if [[ \$* == *'%u %a %F'* ]]; then
  /usr/bin/mv -- "$HOME/open" "$HOME/open.away"
  /usr/bin/stat "\$@"
  status=\$?
  /usr/bin/mv -- "$HOME/open.away" "$HOME/open"
  printf 'EVIL\\n' >"$HOME/open/ca.pem"
  exit \$status
fi
exec /usr/bin/stat "\$@"
STAT
  chmod 755 "$SCRATCH/bin/stat"
  for others in '' "802-1x.ca-path=$HOME/cadir;"; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    cert=$HOME/open/ca.pem
    [[ -z $others ]] || cert=''
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes "${others}802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
    [ -z "$(ls -A "$certs" 2>/dev/null)" ]
  done
}

@test "a path the certificate check found where links lead that is a link when it looks at its owner and mode, as another account can swap a folder or file of its own for a link to a good one for that moment, is not kept: nothing of that account's is copied" {
  # A folder of the user's with the sticky bit that another account can
  # write to (1770, its group's): that account cannot touch the user's
  # files there, but can swap its own folder (A, 0777, its certificate in
  # it) or file (f.pem, 0666) for a link to a good one, and back.
  mkdir -m 1770 "$HOME/shared"
  chmod 1770 "$HOME/shared"
  mkdir -m 755 "$HOME/good"
  printf 'GOOD\n' >"$HOME/good/ca.pem"
  mkdir -m 777 "$HOME/shared/A"
  chmod 777 "$HOME/shared/A"
  printf 'EVIL\n' >"$HOME/shared/A/ca.pem"
  printf 'EVIL\n' >"$HOME/shared/f.pem"
  chmod 666 "$HOME/shared/f.pem"
  ln -s "$HOME/good" "$HOME/shared/A.lnk"
  ln -s "$HOME/good/ca.pem" "$HOME/shared/f.lnk"
  # The other account swaps them while stat looks at what the check found,
  # and back after.
  cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
if [[ \$* == *'%u %a %F'* ]]; then
  /usr/bin/mv -T --exchange -- "$HOME/shared/A" "$HOME/shared/A.lnk" &&
    /usr/bin/mv -T --exchange -- "$HOME/shared/f.pem" "$HOME/shared/f.lnk" && echo swapped >>"$SCRATCH/swaps"
  /usr/bin/stat "\$@"
  status=\$?
  /usr/bin/mv -T --exchange -- "$HOME/shared/A" "$HOME/shared/A.lnk"
  /usr/bin/mv -T --exchange -- "$HOME/shared/f.pem" "$HOME/shared/f.lnk"
  exit \$status
fi
exec /usr/bin/stat "\$@"
STAT
  chmod 755 "$SCRATCH/bin/stat"
  for cert in "$HOME/shared/A/ca.pem" "$HOME/shared/f.pem"; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls" "$SCRATCH/swaps"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = unchecked ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
    [ -z "$(ls -A "$certs" 2>/dev/null)" ]
    # The swap was made.
    [ -s "$SCRATCH/swaps" ]
  done
  [ ! -L "$HOME/shared/A" ]
  [ -d "$HOME/shared/A" ]
}

@test "a certificate is checked where it was found to lead: one whose way the other account swaps for a link to a good one after it was found, and back once it is read, is not kept, and nothing of that account's is copied" {
  mkdir -m 1770 "$HOME/shared"
  chmod 1770 "$HOME/shared"
  mkdir -m 755 "$HOME/good"
  printf 'GOOD\n' >"$HOME/good/ca.pem"
  mkdir -m 777 "$HOME/shared/A"
  chmod 777 "$HOME/shared/A"
  printf 'EVIL\n' >"$HOME/shared/A/ca.pem"
  ln -s "$HOME/good" "$HOME/shared/A.lnk"
  # A back in its place, where a stand-in left it swapped.
  unswap() {
    if [[ -e $SCRATCH/swapped ]]; then
      /usr/bin/mv -T --exchange -- "$HOME/shared/A" "$HOME/shared/A.lnk"
      rm -f "$SCRATCH/swapped"
    fi
  }
  # Found first as it is; then, from the next look on, swapped for the
  # link, and back once the check has read it through its links.
  cat >"$SCRATCH/bin/realpath" <<REALPATH
#!/bin/bash
n=\$((\$(/usr/bin/cat "$SCRATCH/realpaths" 2>/dev/null || echo 0) + 1))
echo "\$n" >"$SCRATCH/realpaths"
if ((n >= 2)) && [[ ! -e $SCRATCH/swapped ]]; then
  /usr/bin/mv -T --exchange -- "$HOME/shared/A" "$HOME/shared/A.lnk" && : >"$SCRATCH/swapped" && echo swapped >>"$SCRATCH/swaps"
fi
exec /usr/bin/realpath "\$@"
REALPATH
  cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
if [[ \$* == *'%u %a %F'* && " \$* " == *' -L '* && -e $SCRATCH/swapped ]]; then
  /usr/bin/stat "\$@"
  status=\$?
  /usr/bin/mv -T --exchange -- "$HOME/shared/A" "$HOME/shared/A.lnk" && /usr/bin/rm -f -- "$SCRATCH/swapped"
  exit \$status
fi
exec /usr/bin/stat "\$@"
STAT
  chmod 755 "$SCRATCH/bin/realpath" "$SCRATCH/bin/stat"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$HOME/shared/A/ca.pem" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  rm -f "$SCRATCH/realpaths"
  run "$join" look eduroam </dev/null
  unswap
  [ "$status" -eq 0 ]
  [ "$output" = unchecked ]
  rm -f "$SCRATCH/realpaths" "$HOME/stub-calls"
  run joining secret eduroam ana@uni.it wlp9s0 check uni.it
  unswap
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  [ -z "$(ls -A "$certs" 2>/dev/null)" ]
  # The swap was made.
  [ -s "$SCRATCH/swaps" ]
  [ ! -L "$HOME/shared/A" ]
}

@test "a certificate, or a folder of them, that leads nowhere the user can see, below a folder another account owns or anyone can write to, one with the sticky bit too, as written or where the user's links lead, checks too little: that account can put one there, which NetworkManager would read (/tmp's, once a restart empties it); below the user's own, it counts for nothing" {
  if sticky_above "$HOME"; then
    needs "a home with no folder with the sticky bit above it (a TMPDIR not below /tmp)"
  fi
  mkdir -m 777 "$HOME/open"
  chmod 777 "$HOME/open"
  mkdir -m 1777 "$HOME/sticky"
  chmod 1777 "$HOME/sticky"
  mkdir -m 700 "$HOME/other"
  mkdir -m 755 "$HOME/mine"
  # The user's links: into the other account's home, to nothing the user
  # can see there; and to nothing yet in a folder of the user's own.
  ln -s "$HOME/other/certs" "$HOME/mine/link"
  ln -s "$HOME/other/ca.pem" "$HOME/mine/to-other.pem"
  ln -s "$HOME/mine/later.pem" "$HOME/mine/to-mine.pem"
  # As the check reads it, $HOME/other is another account's (its home,
  # 0700: the user sees nothing in it).
  cat >"$SCRATCH/bin/stat" <<STAT
#!/bin/bash
[[ \$* == *'%u %a %F'* ]] || exec /usr/bin/stat "\$@"
opts=() paths=() seen=0
for arg; do
  if ((seen)); then paths+=("\$arg"); elif [[ \$arg == -- ]]; then seen=1; else opts+=("\$arg"); fi
done
status=0
for path in "\${paths[@]}"; do
  if [[ \$path == "$HOME/other" ]]; then
    /usr/bin/stat "\${opts[@]}" -- "\$path" | /usr/bin/sed 's/^[0-9]*/4242/'
  else
    /usr/bin/stat "\${opts[@]}" -- "\$path" || status=1
  fi
done
exit \$status
STAT
  chmod 755 "$SCRATCH/bin/stat"
  for one in "$HOME/open/later.pem||unchecked" "|802-1x.ca-path=$HOME/open/later;|unchecked" \
    "$HOME/sticky/later.pem||unchecked" "|802-1x.ca-path=$HOME/sticky/later;|unchecked" \
    "$HOME/other/ca.pem||unchecked" "|802-1x.ca-path=$HOME/other/certs;|unchecked" \
    "$HOME/mine/link/ca.pem||unchecked" "$HOME/mine/to-other.pem||unchecked" "|802-1x.ca-path=$HOME/mine/link;|unchecked" \
    "$HOME/mine/gone.pem||" "$HOME/mine/to-mine.pem||" "|802-1x.ca-path=$HOME/mine/gone;|"; do
    IFS='|' read -r cert others said <<<"$one"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes "${others}802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = "$said" ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  done
}

@test "a profile of anything else's whose certificate cannot be taken by its path (one only root can read, one NetworkManager keeps as bytes, one with nothing in it, a file of the kernel's, one to copy over 1 MB) counts for nothing; a PKCS#11 one is taken as it is" {
  : >"$SCRATCH/empty.pem"
  head -c 1048577 /dev/zero >"$SCRATCH/big.pem"
  for cert in '<hidden>' "$SCRATCH/gone.pem" "$SCRATCH" "$SCRATCH/empty.pem" /proc/self/environ "$SCRATCH/big.pem"; do
    said=''
    # One not there below a folder with the sticky bit (the tests' /tmp,
    # outside CI) checks too little: anyone could put one there once the
    # folders between are gone.
    if [[ $cert == "$SCRATCH/gone.pem" ]] && sticky_above "$SCRATCH"; then said=unchecked; fi
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$cert" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ "$output" = "$said" ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  done
  # 1 MB itself is copied.
  head -c 1048576 /dev/zero >"$SCRATCH/big.pem"
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 "$SCRATCH/big.pem" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  cmp "$SCRATCH/big.pem" "$certs/$uuid.crt"
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls pap 0 'pkcs11:token=uni' no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.identity=old@uni.it'
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  grep -q "^nmcli connection add .* 802-1x.ca-cert pkcs11:token=uni 802-1x.altsubject-matches DNS:radius.uni.it$" "$HOME/stub-calls"
}

@test "a profile of anything else's that signs in by no password, or by a certificate inside its tunnel, is none to take from" {
  printf 'a certificate\n' >"$HOME/ca.pem"
  # Its methods, and inner method in EAP.
  for method in "tls||" "ttls|tls|" "peap||802-1x.phase2-autheap=tls;" "ttls||802-1x.phase2-autheap=tls;"; do
    IFS='|' read -r eap inner autheap <<<"$method"
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap "$eap" "$inner" 0 "$HOME/ca.pem" no uni.it yes "${autheap}802-1x.identity=old@uni.it"
    run "$join" look eduroam </dev/null
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    run joining secret eduroam ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  done
  # With a password inside (TTLS with EAP-MSCHAPv2), taken.
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
  profile "$p6" 802-11-wireless 'eduroam (uni)' eduroam wpa-eap ttls '' 0 "$HOME/ca.pem" no uni.it yes "802-1x.phase2-autheap=mschapv2;802-1x.identity=old@uni.it"
  run joining secret eduroam ana@uni.it wlp9s0 check ''
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "nmcli connection add type wifi con-name eduroam (joining) ssid eduroam connection.uuid U connection.autoconnect no wifi-sec.key-mgmt wpa-eap 802-1x.eap ttls 802-1x.phase2-autheap mschapv2 802-1x.identity anonymous 802-1x.auth-timeout 8 802-1x.ca-cert $certs/U.crt 802-1x.domain-suffix-match uni.it" ]
}

@test "a server the checks taken from another's profile did not confirm is 13, whatever was asked: none weaker offered; Nova's profile goes, the other stays" {
  installer
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$cert_error" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 13 ]
  run joining secret eduroam ana@uni.it wlp9s0 unchecked
  [ "$status" -eq 13 ]
  [ "$(left | cut -f1)" = "$p6" ]
  [ "$(calls | grep -c 'connection delete uuid U')" -eq 2 ]
  only_read
  eventually no_trace
}

@test "the look says what the panel needs to know first: each realm whose joins take another's checks, and another's profile that checks too little; it joins nothing, reads no password, takes no lock" {
  run "$join" look eduroam </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  run "$join" look eduroam </dev/null
  [ -z "$output" ]
  profile 7777aaaa-0000-4000-8000-000000000007 802-11-wireless eduroam eduroam wpa-eap ttls pap 0 '' yes '' yes
  run "$join" look eduroam </dev/null
  [ "$output" = unchecked ]
  installer
  # An identity of no realm: none to tell.
  profile 9999aaaa-0000-4000-8000-000000000009 802-11-wireless 'eduroam (corp)' eduroam wpa-eap peap mschapv2 0 '' yes corp.it yes '802-1x.identity=bob'
  exec {held}>>"$XDG_RUNTIME_DIR/$lock"
  flock "$held"
  run "$join" look eduroam </dev/null
  exec {held}>&-
  [ "$status" -eq 0 ]
  [ "$output" = "saved:uni.it
unchecked" ]
  run "$join" look corp </dev/null
  [ -z "$output" ]
  fails grep -q "connection add\|connection edit\|connection up\|connection delete\|connection modify" "$HOME/stub-calls"
  run "$join" look </dev/null
  [ "$status" -eq 2 ]
  run "$join" look '' </dev/null
  [ "$status" -eq 2 ]
  run "$join" look eduroam corp </dev/null
  [ "$status" -eq 2 ]
}

# Whether the installer's profile is the only one left.
installer_alone() { [ "$(left | cut -f1)" = "$p6" ]; }

@test "stopped (the prompt put away), or killed outright, while it joins with another's checks: Nova's profile goes, the other stays as it was, and the lock goes" {
  installer
  before=$(grep "^$p6" "$HOME/nmcli-profiles")
  echo 30 >"$HOME/nmcli-up-sleep"
  "$join" join eduroam wlp9s0 check '' <<<"$(input ana@uni.it secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  grep -qx "nmcli --wait 90 connection up uuid $uuid ifname wlp9s0" "$HOME/stub-calls"
  kill -TERM "$pid"
  status=0
  wait "$pid" || status=$?
  [ "$status" -eq 1 ]
  installer_alone
  rm -f "$HOME/nmcli-up-pid"
  "$join" join eduroam wlp9s0 unchecked <<<"$(input ana@uni.it secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  attempt=$(cat "$HOME/nmcli-up-pid")
  kill -KILL "$pid"
  wait "$pid" || true
  eventually fails running "$attempt"
  eventually installer_alone
  # The watcher took the copy of its certificate with it.
  eventually no_stray_copies
  only_read
  [ "$(grep "^$p6" "$HOME/nmcli-profiles")" = "$before" ]
  echo 0 >"$HOME/nmcli-up-sleep"
  run checked secret
  [ "$status" -eq 0 ]
  eventually no_trace
}

@test "Nova's own profiles are told by their uuid: one with checks taken from another's is still Nova's, never taken from, and replaced once the network is joined again; one of another uuid with them is not Nova's" {
  [[ $uuid =~ ^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-6e6f7661[0-9a-f]{4}$ ]]
  ca=$HOME/ca.pem
  printf 'a certificate\n' >"$ca"
  ours=0b6d2a54-0000-8000-8000-6e6f76610001
  profile "$ours" 802-11-wireless eduroam eduroam wpa-eap ttls pap 8 "$ca" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.anonymous-identity=anon@uni.it;802-1x.identity=ana@uni.it'
  run "$join" look eduroam </dev/null
  [ -z "$output" ]
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection add')" = "$(made 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it)" ]
  grep -qx "nmcli connection delete uuid $ours" "$HOME/stub-calls"
  # Its version or its mark otherwise: anything else's.
  for theirs in 0b6d2a54-0000-4000-8000-6e6f76610001 0b6d2a54-0000-8000-8000-6e6f76620001; do
    rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls"
    profile "$theirs" 802-11-wireless eduroam eduroam wpa-eap ttls pap 8 "$ca" no '' yes '802-1x.altsubject-matches=DNS:radius.uni.it;802-1x.anonymous-identity=anon@uni.it;802-1x.identity=ana@uni.it'
    run "$join" look eduroam </dev/null
    [ "$output" = "saved:uni.it" ]
    run checked secret
    [ "$status" -eq 0 ]
    grep -q "^nmcli connection add .* 802-1x.eap ttls .* 802-1x.ca-cert $certs/$uuid.crt 802-1x.altsubject-matches DNS:radius.uni.it$" "$HOME/stub-calls"
    fails grep -q "connection delete uuid $theirs" "$HOME/stub-calls"
  done
}

eap_failure="wlp9s0: CTRL-EVENT-EAP-FAILURE EAP authentication failed"
peer_cert="wlp9s0: CTRL-EVENT-EAP-PEER-CERT depth=0 subject='/CN=radius.uni.it' hash=00"

@test "turned away before the server showed a certificate, the join tries once more without its outer identity, the server still checked; joined so, the profile keeps none" {
  # Its outer identity taken away: set to none.
  no_outer="nmcli connection modify uuid U 802-1x.anonymous-identity "
  printf '%s\n' 4 0 >"$HOME/nmcli-up-exits"
  printf '%s\n' "$trying" "$eap_failure" >"$HOME/journal"
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | sed -n '/connection edit/,$p')" = "nmcli connection edit uuid U
$cursor_read
$up
$lines_read
$lines_read
$no_outer
$cursor_read
${up/90/45}
$named
$listed
$sieved uuid U" ]
  [ "$(kept)" = "$(printf '%s\t' eduroam eduroam wpa-eap peap mschapv2 8 '' yes uni.it)yes" ]
  [[ ";$(kept_others);" == *";802-1x.anonymous-identity=;"* ]]
  # Turned away again: a failure, the profile taken away.
  rm -f "$HOME/nmcli-profiles" "$HOME/stub-calls" "$HOME/journal-read"
  printf '%s\n' 4 4 >"$HOME/nmcli-up-exits"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | grep -c 'connection up')" -eq 2 ]
  [ "$(calls | grep -c 'connection modify')" -eq 1 ]
  [ -z "$(left)" ]
  eventually no_trace
}

@test "no second try once the server showed a certificate, refused the password or was not confirmed; nor for nmcli giving up, an identity of no realm, or checks taken from another's" {
  echo 4 >"$HOME/nmcli-up-exit"
  for said in "$peer_cert|$eap_failure" "$refused|$eap_failure" "$cert_error|$eap_failure"; do
    rm -f "$HOME/stub-calls" "$HOME/journal-read"
    tr '|' '\n' <<<"$trying|$said" >"$HOME/journal"
    run checked secret
    [ "$status" -ne 0 ]
    [ "$(calls | grep -c 'connection up')" -eq 1 ]
  done
  printf '%s\n' "$trying" "$eap_failure" >"$HOME/journal"
  rm -f "$HOME/stub-calls"
  echo 3 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 3 ]
  [ "$(calls | grep -c 'connection up')" -eq 1 ]
  echo 4 >"$HOME/nmcli-up-exit"
  rm -f "$HOME/stub-calls"
  run joining secret eduroam ana wlp9s0 check uni.it
  [ "$status" -eq 1 ]
  [ "$(calls | grep -c 'connection up')" -eq 1 ]
  rm -f "$HOME/stub-calls"
  installer
  run checked secret
  [ "$status" -eq 1 ]
  [ "$(calls | grep -c 'connection up')" -eq 1 ]
  fails grep -q "connection modify" "$HOME/stub-calls"
}

@test "a network may have any name: one called look, --look or join is joined as any other, and looked at" {
  for name in look --look join; do
    rm -f "$HOME/stub-calls"
    run joining secret "$name" ana@uni.it wlp9s0 check uni.it
    [ "$status" -eq 0 ]
    grep -qx "nmcli connection modify uuid $uuid connection.id $name connection.autoconnect yes" "$HOME/stub-calls"
    run "$join" look "$name" </dev/null
    [ "$status" -eq 0 ]
  done
}

@test "the domain is checked as the panel takes one: a list, an address, a bare name or anything not a domain name is none, and nothing is done; capitals and a dot at the end are the same domain" {
  for wrong in 'a;evil.com' 'uni.it,evil.com' 'uni.it evil.com' com .x 10.0.0.1 'uni.it ' '*.uni.it' 'uni..it' '-uni.it' 'uni.it/x'; do
    run joining secret eduroam ana@uni.it wlp9s0 check "$wrong"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$HOME/stub-calls" ]
  run joining secret eduroam ana@uni.it wlp9s0 check Uni.IT.
  [ "$status" -eq 0 ]
  grep -q " 802-1x.domain-suffix-match uni.it$" "$HOME/stub-calls"
}

@test "a public suffix is no domain to check against: anyone can have a domain under one, and a certificate for it; 14, and nothing done" {
  for broad in co.uk ac.uk edu.au github.io; do
    run joining secret eduroam ana@uni.it wlp9s0 check "$broad"
    [ "$status" -eq 14 ]
  done
  [ ! -e "$HOME/stub-calls" ]
  run joining secret eduroam ana@uni.it wlp9s0 check ox.ac.uk
  [ "$status" -eq 0 ]
  # psl unable to tell, or not there: nothing done either, and said so.
  rm -f "$HOME/stub-calls"
  printf '#!/bin/bash\nexit 1\n' >"$SCRATCH/bin/psl"
  chmod +x "$SCRATCH/bin/psl"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$output" = "join-enterprise: psl (libpsl) could not tell whether uni.it is a public suffix" ]
  [ ! -e "$HOME/stub-calls" ]
  run env PATH=/nonexistent "$join" join eduroam wlp9s0 check uni.it </dev/null
  [ "$status" -eq 1 ]
  [ "$output" = "join-enterprise: psl (libpsl) is not installed: no domain can be told from a public suffix" ]
  [ ! -e "$HOME/stub-calls" ]
}

@test "the outer identity is anonymous@ the identity's realm, as eduroam's own profiles have it; with no realm, none" {
  joining secret eduroam ana@Uni.IT wlp9s0 check uni.it
  grep -q " 802-1x.anonymous-identity anonymous@uni.it 802-1x.auth-timeout 8 " "$HOME/stub-calls"
  # With none, the profile is made with a stand-in identity (NetworkManager
  # takes none with neither), and nmcli's prompt sets the real one.
  for who in ana 'UNI\ana' ana@10.0.0.1 'ana@' 'Jörg Müller'; do
    rm -f "$HOME/stub-calls" "$HOME/nmcli-profiles"
    joining secret eduroam "$who" wlp9s0 check uni.it
    grep -q "connection add .* 802-1x.identity anonymous 802-1x.auth-timeout 8 " "$HOME/stub-calls"
    fails grep -q "anonymous-identity anonymous" "$HOME/stub-calls"
    [[ ";$(kept_others);" == *";802-1x.identity=$who;"* ]]
  done
}

@test "the identity is on no command line, the script's own or any it starts, whichever way the join goes: it comes on stdin, and nmcli's prompt sets it" {
  # One no process elsewhere has.
  who="ana.$$.$RANDOM@uni.it"
  printf '%s' "$who" >"$HOME/nmcli-spy"
  # The stub's spy finds it where it is.
  bash -c 'nmcli connection show >/dev/null' "$who"
  [ -s "$HOME/nmcli-spied" ]
  rm "$HOME/nmcli-spied"
  # Checked, unchecked, refused, tried again without the outer identity,
  # with the checks of another's profile, and killed with its watcher left.
  run joining secret eduroam "$who" wlp9s0 check uni.it
  [ "$status" -eq 0 ]
  run joining secret eduroam "$who" wlp9s0 unchecked
  [ "$status" -eq 0 ]
  echo 4 >"$HOME/nmcli-up-exit"
  printf '%s\n' "$trying" "$refused" >"$HOME/journal"
  run joining secret eduroam "$who" wlp9s0 check uni.it
  [ "$status" -eq 11 ]
  printf '%s\n' 4 4 >"$HOME/nmcli-up-exits"
  printf '%s\n' "$trying" "$eap_failure" >"$HOME/journal"
  run joining secret eduroam "$who" wlp9s0 check uni.it
  [ "$status" -eq 1 ]
  [ "$(calls | grep -c 'connection up')" -ge 2 ]
  rm -f "$HOME/journal" "$HOME/nmcli-up-exits"
  echo 0 >"$HOME/nmcli-up-exit"
  installer
  run joining secret eduroam "$who" wlp9s0 check ''
  [ "$status" -eq 0 ]
  echo 30 >"$HOME/nmcli-up-sleep"
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input "$who" secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  kill -KILL "$pid"
  wait "$pid" || true
  eventually no_trace
  [ ! -e "$HOME/nmcli-spied" ]
  fails grep -qF "$who" "$HOME/stub-calls"
  grep -qx "802-1x.identity=$who" "$HOME/nmcli-set"
}

@test "Nova's earlier profile with its outer identity, anonymous@ its realm, is Nova's; one with another is not" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam no '802-1x.identity=ana@uni.it;802-1x.anonymous-identity=anonymous@uni.it'
  novas 2222bbbb-0000-4000-8000-000000000002 eduroam eduroam no '802-1x.identity=bob@uni.it;802-1x.anonymous-identity=anonymous@corp.it'
  novas 3333cccc-0000-4000-8000-000000000003 eduroam eduroam no '802-1x.identity=bob;802-1x.anonymous-identity=anonymous@'
  run checked secret
  [ "$status" -eq 0 ]
  [ "$(calls | grep 'connection delete')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001" ]
}

@test "an identity with a control character in it is none: a line break would be a command of its own at nmcli's prompt; nor is one with a NUL, or a space at either end, which the prompt would strip" {
  for who in $'ana@uni.it\nset 802-1x.ca-cert /tmp/x' $'ana\t@uni.it' ' ana@uni.it' 'ana@uni.it ' $'ana@uni.it\r'; do
    run joining secret eduroam "$who" wlp9s0 check uni.it
    [ "$status" -eq 2 ]
  done
  run bash -c "printf '0x616e6100616e61\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/stub-calls" ]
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
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  kill -TERM "$pid"
  start=$SECONDS
  status=0
  wait "$pid" || status=$?
  ((SECONDS - start < 5))
  [ "$status" -eq 1 ]
  # Its profile gone, and then the leftovers looked for.
  [ "$(calls | tail -n 2)" = "nmcli connection delete uuid U
$listed" ]
  [ -z "$(left)" ]
  eventually no_trace
}

@test "stopped once it has joined, the join lets it go by: the profile stays, and comes back by itself" {
  novas 1111aaaa-0000-4000-8000-000000000001 eduroam eduroam
  echo 1 >"$HOME/nmcli-modify-sleep"
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&- &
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
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&- &
  pid=$!
  eventually test -s "$HOME/nmcli-up-pid"
  attempt=$(cat "$HOME/nmcli-up-pid")
  # The attempt holds neither the lock (9) nor the watcher's pipe (8): were
  # it to outlive the join, the watcher would hear the join gone all the
  # same, and the next join would find the lock free.
  fails grep -qx '[89]' "$HOME/nmcli-up-fds"
  kill -KILL "$pid"
  wait "$pid" || true
  eventually fails running "$attempt"
  eventually none_left
  eventually no_trace
  # The lock went with it: the next join joins.
  echo 0 >"$HOME/nmcli-up-sleep"
  run checked secret
  [ "$status" -eq 0 ]
}

@test "killed outright with hangups ignored (nohup, some launchers), the watcher still hears it gone at once: it goes by no signal" {
  echo 30 >"$HOME/nmcli-up-sleep"
  (trap '' HUP && exec "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&-) &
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

@test "the leftovers of a join killed with its watcher go once the next join has made its attempt, however it went: Nova's profiles still joining, any network's; no one else's" {
  novas 1111aaaa-0000-4000-8000-000000000001 'eduroam (joining)' eduroam
  novas 2222bbbb-0000-4000-8000-000000000002 'corp (joining)' corp
  profile 3333cccc-0000-4000-8000-000000000003 802-11-wireless 'lab (joining)' lab wpa-eap peap mschapv2 0 /etc/lab.pem no '' no
  novas 4444dddd-0000-4000-8000-000000000004 'home (joining)' office
  novas 5555eeee-0000-4000-8000-000000000005 'corp: (joining)' 'corp:'
  # A join that fails: never before its attempt.
  echo 4 >"$HOME/nmcli-up-exit"
  run checked secret
  [ "$status" -eq 1 ]
  [ -z "$(calls | sed -n '/connection up/q; /connection delete/p')" ]
  [ "$(calls | grep 'connection delete' | grep -v 'uuid U')" = "nmcli connection delete uuid 1111aaaa-0000-4000-8000-000000000001
nmcli connection delete uuid 2222bbbb-0000-4000-8000-000000000002
nmcli connection delete uuid 5555eeee-0000-4000-8000-000000000005" ]
  [ "$(left | cut -f1 | tr '\n' ' ')" = "3333cccc-0000-4000-8000-000000000003 4444dddd-0000-4000-8000-000000000004 " ]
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
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&- &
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

@test "with no runtime dir of the user's own (unset, a link, one others can write to, or one whose mode cannot be read), nothing is done" {
  run env -u XDG_RUNTIME_DIR bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 1 ]
  ln -s "$XDG_RUNTIME_DIR" "$SCRATCH/link"
  run env XDG_RUNTIME_DIR="$SCRATCH/link" bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 1 ]
  chmod 777 "$XDG_RUNTIME_DIR"
  run checked secret
  chmod 700 "$XDG_RUNTIME_DIR"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/stub-calls" ]
  # A stat that cannot read the runtime dir's mode.
  printf '#!/bin/bash\n[[ $* != *"%%a"* ]] || exit 1\nexec /usr/bin/stat "$@"\n' >"$SCRATCH/bin/stat"
  chmod 755 "$SCRATCH/bin/stat"
  run checked secret
  [ "$status" -eq 1 ]
  [ "$output" = "join-enterprise: no runtime dir of the user's own (XDG_RUNTIME_DIR)" ]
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
    802-1x.subject-match=/CN=radius '802-1x.identity=ana@uni.it;802-1x.anonymous-identity=guest@uni.it' 802-1x.phase2-ca-cert=/etc/uni.pem \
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
  "$join" join eduroam wlp9s0 check uni.it <<<"$(input ana@uni.it secret)" 3>&- &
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

@test "asked wrongly: no identity or password in hex, no verb, no mode, or a mode it does not know, and nothing is done" {
  run bash -c "printf '0x61\n0x61\n' | '$join' eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  [[ $output == *"join-enterprise join <ssid>"* ]]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 saved"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it extra"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 unchecked uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join '' wlp9s0 unchecked"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\nsecret\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf 'ana@uni.it\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x\n0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n' | '$join' join eduroam wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0"
  [ "$status" -eq 2 ]
  [[ $output == "Usage: join-enterprise "* ]]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 maybe"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam '' check uni.it"
  [ "$status" -eq 2 ]
  run bash -c "printf '0x61\n0x61\n' | '$join' join eduroam wlp9s0 check"
  [ "$status" -eq 2 ]
  # The old shape, the identity among the arguments: no more.
  run bash -c "printf '0x61\n' | '$join' join eduroam ana@uni.it wlp9s0 check uni.it"
  [ "$status" -eq 2 ]
  [ ! -e "$HOME/stub-calls" ]
}

@test "hex is hex in every locale: letters beyond ASCII are no digits" {
  for locale in C.UTF-8 en_US.UTF-8 C; do
    for given in '0x61\n0x\303\241\303\251\n' '0x61\n0x6G\n' '0x\303\241\303\251\n0x61\n'; do
      run env LC_ALL="$locale" bash -c "printf '$given' | '$join' join eduroam wlp9s0 check uni.it"
      [ "$status" -eq 2 ]
    done
  done
  [ ! -e "$HOME/stub-calls" ]
}

@test "the panel waits longer for an enterprise join than nmcli does for its attempts, with time for what comes before and after" {
  eval "$(grep -x 'wait_for=[0-9]* again_within=[0-9]* again_for=[0-9]*' "$join")"
  patience=$(sed -n 's/^var ENTERPRISE_PATIENCE = \([0-9]*\)$/\1/p' "$REPO_ROOT/src/shell/plugins/panels/network/Model.js")
  [ -n "${wait_for:-}" ]
  [ -n "${again_within:-}" ]
  [ -n "${again_for:-}" ]
  [ -n "$patience" ]
  ((patience >= (wait_for + 10) * 1000))
  ((patience >= (again_within + again_for + 10) * 1000))
  grep -q 'nmcli --wait "$1" connection up' "$join"
  grep -qx 'try "$wait_for"' "$join"
  grep -qx '  try "$again_for"' "$join"
}
