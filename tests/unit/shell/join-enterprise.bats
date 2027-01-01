#!/usr/bin/env bats

# The network menu's two joins that Quickshell has no way to: a school's or an
# office's network (bin/join-enterprise) and one that hides its name
# (bin/join-hidden). nmcli is a stub: it notes its calls in $CALLS, what its
# editor is told in $SCRATCH/told, and has a try of the connection go as
# $SCRATCH/try.<n> says, whose wpa() gives the journal a line.

load ../test_helper

bin=$REPO_ROOT/src/shell/plugins/panels/network/bin

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls"
  mkdir "$SCRATCH/bin"
  mkfifo "$SCRATCH/journal"
  # Ends with the try that writes to it.
  # shellcheck disable=SC2016 # expanded by the stub
  printf '#!/bin/bash\nexec cat "$SCRATCH/journal"\n' >"$SCRATCH/bin/journalctl"
  cat >"$SCRATCH/bin/nmcli" <<'STUB'
#!/bin/bash
printf '%q ' nmcli "$@" >>"$CALLS"
echo >>"$CALLS"
case "$*" in
  "connection edit uuid "*) cat >"$SCRATCH/told"; echo "Connection 'x' ($4) successfully updated." ;;
  *"connection up uuid "*)
    tries=$(($(cat "$SCRATCH/tries" 2>/dev/null || echo 0) + 1))
    echo "$tries" >"$SCRATCH/tries"
    [[ $* != *passwd-file* ]] || cat >"$SCRATCH/passwords"
    [[ $* == *passwd-file* ]] || exec 9>"$SCRATCH/journal"
    wpa() { echo "wlan0: $*" >&9; }
    # NetworkManager is at it until it is stopped.
    waits() { touch "$SCRATCH/waiting"; exec sleep 60; }
    source "$SCRATCH/try.$tries"
    ;;
esac
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

try() { cat >"$SCRATCH/try.$1"; } # number

# The identity and the password as the menu gives them.
enterprise() { printf 'ana@uni.it\n%s\n' "${PASSWORD-pa ss}" | "$bin/join-enterprise" "$@"; }
hidden() { printf '%s\n' "${PASSWORD-pa ss}" | "$bin/join-hidden" "$@"; }

# The calls that began so, their uuid as U.
calls() { sed -E 's/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/U/g; s/ $//' "$CALLS" | grep -E "^nmcli $1" || true; }

@test "a school's network is joined with its server checked, and then kept" {
  try 1 <<<'wpa "CTRL-EVENT-EAP-PEER-CERT depth=0"; exit 0'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 0 ]
  added=$(calls 'connection add')
  [[ $added == *' save no '* && $added == *' connection.autoconnect no '* ]]
  [[ $added == *' 802-1x.system-ca-certs yes 802-1x.domain-suffix-match uni.it'* ]]
  [[ $added == *' 802-1x.anonymous-identity anonymous@uni.it '* ]]
  grep -qx 'set 802-1x.identity ana@uni.it' "$SCRATCH/told"
  [ "$(calls 'connection modify')" = 'nmcli connection modify uuid U connection.autoconnect yes 802-1x.auth-timeout 0' ]
  [ -z "$(calls 'connection delete')" ]
}

@test "the identity and the password are on no command line, and whole" {
  try 1 <<<'exit 0'
  PASSWORD=$' pä"\\$ ' run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 0 ]
  fails grep -E 'ana|pä|2070c3' "$CALLS"
  grep -qx 'set 802-1x.password-raw 0x2070c3a4225c2420' "$SCRATCH/told"
}

@test "a server that is not confirmed is told at once, and nothing stays" {
  try 1 <<<'wpa "CTRL-EVENT-EAP-TLS-CERT-ERROR reason=9 depth=0"; waits'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 10 ]
  [ "$(calls 'connection delete')" = 'nmcli connection delete uuid U' ]
  [ -z "$(calls 'connection modify')" ]
}

@test "a wrong password is told at once, and nothing stays" {
  try 1 <<<'wpa "CTRL-EVENT-EAP-PEER-CERT depth=0"; wpa "EAP-MSCHAPV2: failure message: E=691"; waits'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 11 ]
  [ "$(calls 'connection delete')" = 'nmcli connection delete uuid U' ]
}

@test "another card's trouble is not this one's" {
  try 1 <<<'echo "wlan1: CTRL-EVENT-EAP-FAILURE EAP authentication failed" >&9; exit 0'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 0 ]
}

@test "a server that turns the anonymous name away is tried with the real one" {
  try 1 <<<'wpa "CTRL-EVENT-EAP-FAILURE EAP authentication failed"; waits'
  try 2 <<<'wpa "CTRL-EVENT-EAP-PEER-CERT depth=0"; exit 0'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 0 ]
  [ "$(calls 'connection modify' | head -n 1)" = "nmcli connection modify --temporary uuid U 802-1x.anonymous-identity ''" ]
  # Turned away again, it is the identity or the password.
  rm "$SCRATCH/tries"
  cp "$SCRATCH/try.1" "$SCRATCH/try.2"
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 11 ]
}

@test "without the check only as asked, and with no server named" {
  try 1 <<<'exit 0'
  run enterprise new eduroam wlan0 unchecked
  [ "$status" -eq 0 ]
  fails grep -qE 'ca-certs|domain-suffix|unchecked' "$CALLS"
}

@test "iwd, which wants a file of its own, and a network that does not answer" {
  try 1 <<<'echo "Error: 802.1x connections must have IWD provisioning files"; exit 4'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 12 ]
  rm "$SCRATCH/tries"
  try 1 <<<'exit 3'
  run enterprise new eduroam wlan0 uni.it
  [ "$status" -eq 3 ]
}

@test "a profile that was there signs in anew, and stays when that fails" {
  try 1 <<<'wpa "CTRL-EVENT-EAP-PEER-CERT depth=0"; wpa "CTRL-EVENT-EAP-FAILURE EAP authentication failed"; waits'
  run enterprise saved 11111111-2222-3333-4444-555555555555 wlan0
  [ "$status" -eq 11 ]
  grep -qx save "$SCRATCH/told"
  [ -z "$(calls 'connection (add|modify|delete)')" ]
  [ "$(calls 'connection down')" = 'nmcli connection down uuid U' ]
}

@test "a join given up leaves nothing" {
  try 1 <<<waits
  local kind job
  for kind in enterprise hidden; do
    rm -f "$CALLS" "$SCRATCH/tries" "$SCRATCH/waiting"
    if [[ $kind == hidden ]]; then
      "$bin/join-hidden" attic wlan0 <<<'password' >/dev/null 2>&1 3>&- &
    else
      "$bin/join-enterprise" new eduroam wlan0 uni.it <<<$'ana@uni.it\npassword' >/dev/null 2>&1 3>&- &
    fi
    job=$!
    for ((i = 0; i < 200; i++)); do [[ ! -e $SCRATCH/waiting ]] || break; sleep 0.05; done
    kill "$job"
    wait "$job" && return 1
    [ "$(calls 'connection delete')" = 'nmcli connection delete uuid U' ]
  done
}

@test "a hidden network is joined by its name, and then kept" {
  try 1 <<<'exit 0'
  PASSWORD='pä ss:1' run hidden 'The Attic' wlan0
  [ "$status" -eq 0 ]
  [[ $(calls 'connection add') == *' ssid The\ Attic '*' 802-11-wireless.hidden yes wifi-sec.key-mgmt wpa-psk' ]]
  [ "$(cat "$SCRATCH/passwords")" = '802-11-wireless-security.psk:\160\303\244\040\163\163\072\061' ]
  fails grep -q 'ss:1' "$CALLS"
  [ "$(calls 'connection modify')" = 'nmcli connection modify uuid U connection.autoconnect yes connection.auth-retries -1' ]
}

@test "one that is open asks for no key" {
  try 1 <<<'exit 0'
  PASSWORD='' run hidden attic wlan0
  [ "$status" -eq 0 ]
  fails grep -q wifi-sec "$CALLS"
  [ ! -s "$SCRATCH/passwords" ]
}

@test "a hidden network's wrong password, one not in reach, and no answer" {
  local said code
  while IFS='|' read -r code said; do
    rm -f "$CALLS" "$SCRATCH/tries"
    try 1 <<<"echo 'Error: $said'; exit $((code == 3 ? 3 : 4))"
    run hidden attic wlan0
    [ "$status" -eq "$code" ]
    [ "$(calls 'connection delete')" = 'nmcli connection delete uuid U' ]
  done <<'CASES'
11|Connection activation failed: Secrets were required, but not provided
14|Connection activation failed: The Wi-Fi network could not be found
3|Timeout expired (60 seconds)
1|Connection activation failed: IP configuration could not be reserved
CASES
}
