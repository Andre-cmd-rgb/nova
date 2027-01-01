#!/usr/bin/env bats

# The lock screen's PAM files with the system's own modules, as the shell runs
# them: as the user, the auth lines alone. An account is made for it, so only
# CI's container runs this.

load ../test_helper

who=nova-pam-test

setup_file() {
  [[ -n ${NOVA_STRICT_TESTS:-} ]] || skip "makes an account, so in CI alone"
  export ROOM=/tmp/nova-pam-test
  sudo rm -rf "$ROOM"
  sudo mkdir -m 755 "$ROOM"
  sudo cp -rL /etc/pam.d "$ROOM/pam.d"
  sudo install -m644 -t "$ROOM/pam.d" "$BATS_TEST_DIRNAME"/../../../data/session/pam.d/nova-lock-*
  sudo mkdir -p /run/faillock
  sudo useradd --no-create-home "$who"
  echo "$who:right" | sudo chpasswd
  # ask.py <service> <password>: what PAM says and asks, then its answer.
  sudo tee "$ROOM/ask.py" >/dev/null <<'PY'
import ctypes as c, sys
folder, service, user, password = (word.encode() for word in sys.argv[1:])
class Message(c.Structure): _fields_ = [("style", c.c_int), ("text", c.c_char_p)]
class Response(c.Structure): _fields_ = [("text", c.c_void_p), ("code", c.c_int)]
Talk = c.CFUNCTYPE(c.c_int, c.c_int, c.POINTER(c.POINTER(Message)), c.POINTER(c.POINTER(Response)), c.c_void_p)
class Conv(c.Structure): _fields_ = [("talk", Talk), ("data", c.c_void_p)]
Delay = c.CFUNCTYPE(None, c.c_int, c.c_uint, c.c_void_p)
pam, libc = c.CDLL("libpam.so.0"), c.CDLL(None)
libc.calloc.restype = libc.strdup.restype = c.c_void_p
libc.strdup.argtypes = [c.c_char_p]
def talk(count, messages, responses, _):
    answers = c.cast(libc.calloc(count, c.sizeof(Response)), c.POINTER(Response))
    for i in range(count):
        message = messages[i].contents
        asks = message.style in (1, 2)
        if asks: answers[i].text = libc.strdup(password)
        print("asks" if asks else "says", message.text.decode())
    responses[0] = answers
    return 0
handle, conv, no_delay = c.c_void_p(), Conv(Talk(talk), None), Delay(lambda *_: None)
assert pam.pam_start_confdir(service, user, c.byref(conv), folder, c.byref(handle)) == 0
pam.pam_set_item(handle, 10, no_delay)
result = pam.pam_authenticate(handle, 0)
pam.pam_end(handle, result)
print("opens" if result == 0 else "refuses")
PY
}

teardown_file() {
  [[ -n ${NOVA_STRICT_TESTS:-} ]] || return 0
  sudo userdel "$who" || true
  sudo rm -rf /tmp/nova-pam-test "/run/faillock/$who"
}

# The greeter's login: as root, which makes the tally of wrong passwords.
greeter() { sudo python3 "$ROOM/ask.py" "$ROOM/pam.d" system-auth "$who" "$1"; }
lock() { sudo -u "$who" python3 "$ROOM/ask.py" "$ROOM/pam.d" "nova-lock-$1" "$who" "$2"; }

setup() {
  sudo rm -f "/run/faillock/$who"
  greeter wrong
  [ "$(greeter right | tail -n 1)" = opens ]
}

@test "the right password opens the lock, a wrong one does not, each asked for once" {
  run lock password wrong
  [ "$output" = $'asks Password: \nrefuses' ]
  run lock password right
  [ "$output" = $'asks Password: \nopens' ]
}

@test "the right password starts the count of wrong ones again" {
  for _ in 1 2 3; do
    lock password wrong
    lock password wrong
    run lock password right
    [ "${lines[-1]}" = opens ]
  done
}

@test "too many wrong ones shut it as they do a login, and it says for how many minutes" {
  local tries=0
  until run lock password wrong && [[ $output == *locked* ]]; do
    ((++tries < 20))
  done
  run lock password right
  [ "${lines[-1]}" = refuses ]
  # What plugins/lock/Service.qml reads the minutes from.
  [[ $output =~ \([^0-9]*[0-9]+[^0-9]*\) ]]
  run greeter right
  [ "${lines[-1]}" = refuses ]
  sudo faillock --user "$who" --reset
  run lock password right
  [ "${lines[-1]}" = opens ]
}

@test "without a fingerprint reader the finger's check ends at once, without a word" {
  run timeout 5 sudo -u "$who" python3 "$ROOM/ask.py" "$ROOM/pam.d" nova-lock-fingerprint "$who" right
  [ "$output" = refuses ]
}
