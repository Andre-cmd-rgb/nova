#!/usr/bin/env bats

# nova-shell (src/shell/ipc): a call to the running shell. It speaks
# Quickshell's IPC itself, and leaves to `qs ipc`, run as the script it
# replaced ran it, what it does not read (its Rust tests, cargo test, try
# each such case against a made-up Quickshell).
#
# Against a stubbed qs, with NOVA_SHELL_IPC_CLIENT=qs: what qs is asked, and
# how each of its answers comes out. The stub prints $QS_REPLY and exits
# $QS_STATUS, or sleeps past the timeout when $QS_STATUS is "hang". Then
# against a real Quickshell, offscreen: every answer the same as qs's, and
# nova-session-guard reading the lock through it.

load ../test_helper

# Built once for these, as `cargo test` builds only its tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-shell-ipc)
  fi
}

setup() {
  setup_scratch
  NOVA_SHELL=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-shell
  [[ -x $NOVA_SHELL ]] || needs "cargo, to build nova-shell"
  export NOVA_PATH=$SCRATCH/share CALLS=$SCRATCH/calls WAYLAND_DISPLAY=wayland-1
  export QS_REPLY="" QS_STATUS=0 NOVA_SHELL_IPC_CLIENT=qs
  write_file "$NOVA_PATH/shell/shell.qml"
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/qs" <<'STUB'
#!/bin/bash
printf 'qs %s | %s\n' "$*" "$WAYLAND_DISPLAY" >>"$CALLS"
if [[ $QS_STATUS == hang ]]; then exec sleep 10; fi
[[ -z $QS_REPLY ]] || printf '%s\n' "$QS_REPLY"
exit "$QS_STATUS"
STUB
  chmod +x "$SCRATCH/bin/qs"
  export PATH="$SCRATCH/bin:$PATH"
  QS_PID=''
}

teardown() {
  [[ -z $QS_PID ]] || { kill "$QS_PID" 2>/dev/null; wait "$QS_PID" 2>/dev/null; } || true
  teardown_scratch
}

shell() { "$NOVA_SHELL" "$@"; }

@test "the call goes to the shell's own config, after a --, and its answer is printed" {
  QS_REPLY=ok run shell nova.menu show '{"a":1}'
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  [ "$(cat "$CALLS")" = "qs ipc -n -p $NOVA_PATH/shell call -- nova.menu show {\"a\":1} | wayland-1" ]
}

@test "a menu summoned or toggled with no payload gets {}, and nothing else does" {
  shell shell summon nova.menu
  shell shell toggle nova.menu '{"menu":"root"}'
  shell shell hide nova.menu
  shell nova.menu summon x
  [ "$(cut -d" " -f8- "$CALLS")" = "$(printf '%s\n' \
    'shell summon nova.menu {} | wayland-1' \
    'shell toggle nova.menu {"menu":"root"} | wayland-1' \
    'shell hide nova.menu | wayland-1' \
    'nova.menu summon x | wayland-1')" ]
}

@test "help, and too few arguments" {
  run shell
  [ "$status" -eq 0 ]
  [[ ${lines[0]} == "Usage: nova-shell [-q] <target> <method> [args...]" ]]
  run shell --help
  [ "$status" -eq 0 ]
  run shell shell
  [ "$status" -eq 2 ]
  [ "$output" = "Usage: nova-shell <target> <method> [args...]" ]
  run shell -q shell
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$CALLS" ]
}

@test "no shell config: said, and qs not asked" {
  rm "$NOVA_PATH/shell/shell.qml"
  for client in qs direct; do
    NOVA_SHELL_IPC_CLIENT=$client run shell shell ping
    [ "$status" -eq 1 ]
    [ "$output" = "nova-shell: the shell's config is not there: $NOVA_PATH/shell/shell.qml" ]
  done
  [ ! -e "$CALLS" ]
}

@test "no shell reached, a shell that hangs, and one still starting" {
  QS_STATUS=1 run shell shell ping
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shell: the shell is not running" ]
  QS_STATUS=hang NOVA_SHELL_IPC_TIMEOUT=0.2s run shell shell ping
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shell: the shell is not responding" ]
  QS_REPLY="Not ready to accept queries yet, try again" run shell shell ping
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shell: the shell is not ready" ]
  # Without a Quickshell of its own, it says so itself, and qs is not asked.
  : >"$CALLS"
  NOVA_SHELL_IPC_CLIENT='' run shell shell ping
  [ "$status" -eq 1 ]
  [ "$output" = "nova-shell: the shell is not running" ]
  [ ! -s "$CALLS" ]
}

@test "a call the shell refuses comes out as qs worded it, with a 1" {
  for reply in "Target not found." "Function not found." \
    "Too few arguments provided (2 needed)" "Too many arguments provided (1 needed)"; do
    QS_REPLY=$reply run shell nova.menu nothing
    [ "$status" -eq 1 ]
    [ "$output" = "nova-shell: $reply" ]
  done
  # Only as the whole answer, or its start.
  QS_REPLY="Function not found. Or so it says" run shell nova.menu nothing
  [ "$status" -eq 0 ]
}

@test "-q: nothing printed and a 0, whatever happens" {
  for answer in 1 hang; do
    QS_STATUS=$answer NOVA_SHELL_IPC_TIMEOUT=0.2s run shell -q shell ping
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  QS_REPLY="Function not found." run shell -q nova.menu nothing
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  QS_REPLY=ok run shell -q shell ping
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "from outside the session, the compositor's newest Wayland socket" {
  unset WAYLAND_DISPLAY
  export XDG_RUNTIME_DIR=$SCRATCH/run
  mkdir -p "$XDG_RUNTIME_DIR"
  for name in wayland-0 wayland-1 wayland-2; do
    bind_socket "$XDG_RUNTIME_DIR/$name"
  done
  touch -d '2024-01-01' "$XDG_RUNTIME_DIR/wayland-0" "$XDG_RUNTIME_DIR/wayland-2"
  : >"$XDG_RUNTIME_DIR/wayland-1.lock"
  shell shell ping
  [[ $(cat "$CALLS") == *" | wayland-1" ]]
}

# A Quickshell of the test's own, offscreen, running $NOVA_PATH/shell, with
# the targets below: started as tests/unit/shell/alloc.bats starts it, with
# no display, bus or home of the session's. qs is a stand-in that logs and
# runs the real one, so that a call that never reached it shows.
start_shell() {
  local real i
  real=$(PATH=${PATH#"$SCRATCH/bin:"} command -v qs) || needs Quickshell
  printf '#!/bin/bash\necho "qs $*" >>"$CALLS"\nexec %q "$@"\n' "$real" >"$SCRATCH/bin/qs"
  cat >"$NOVA_PATH/shell/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  IpcHandler {
    target: "t"
    function text(): string { return "pong" }
    function nothing(): void {}
    function echo(a: string): string { return a }
    function two(a: string, b: string): string { return a + "+" + b }
    function count(n: int): int { return n + 1 }
    function lines(): string { return "a\nb\n\n" }
    function refusal(): string { return "Function not found." }
  }
  IpcHandler {
    target: "lock"
    property string answer: "secure"
    function state(): string { return answer }
    function set(value: string): void { answer = value }
  }
}
EOF
  mkdir -p "$SCRATCH/home"
  env -i PATH="$PATH" HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" LANG=C.UTF-8 \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" DBUS_SYSTEM_BUS_ADDRESS="unix:path=$SCRATCH/no-bus" \
    QT_QPA_PLATFORM=offscreen QS_DISABLE_CRASH_HANDLER=1 timeout 120 "$real" -p "$NOVA_PATH/shell" >"$SCRATCH/qs.log" 2>&1 &
  QS_PID=$!
  for i in {1..300}; do
    [[ $(NOVA_SHELL_IPC_CLIENT='' shell t text 2>/dev/null) != pong ]] || break
    sleep 0.1
  done
  [[ $(NOVA_SHELL_IPC_CLIENT='' shell t text 2>/dev/null) == pong ]] || { cat "$SCRATCH/qs.log"; false; }
  : >"$CALLS"
}

# What a call printed, on which stream, and its status: "<status>|<stdout>|<stderr>".
answer() {
  local out err status=0
  out=$(shell "$@" 2>"$SCRATCH/err") || status=$?
  err=$(cat "$SCRATCH/err")
  printf '%s|%s|%s' "$status" "$out" "$err"
}

@test "against a real Quickshell, every answer is the one qs gives, and qs is not run" {
  unset WAYLAND_DISPLAY
  start_shell
  local call direct qs words
  for call in "t text" "t nothing" "t echo hello" "t echo -n" "t echo é" "t lines" "t refusal" \
    "t two a" "t two a b c" "t count 4" "x text" "t gone" "lock state" "-q x text" "-q t text"; do
    read -ra words <<<"$call"
    direct=$(NOVA_SHELL_IPC_CLIENT='' answer "${words[@]}")
    qs=$(NOVA_SHELL_IPC_CLIENT=qs answer "${words[@]}")
    [ "$direct" = "$qs" ] || { printf '%s:\n  direct: %s\n  qs:     %s\n' "$call" "$direct" "$qs"; false; }
  done
  [ "$(NOVA_SHELL_IPC_CLIENT='' answer t text)" = "0|pong|" ]
  [ "$(NOVA_SHELL_IPC_CLIENT='' answer t gone)" = "1||nova-shell: Function not found." ]
  # Each of the calls above went to qs once, with NOVA_SHELL_IPC_CLIENT=qs;
  # straight to the socket, none did.
  : >"$CALLS"
  for call in "t text" "t nothing" "t echo hi" "x text" "t gone" "lock state"; do
    read -ra words <<<"$call"
    NOVA_SHELL_IPC_CLIENT='' shell "${words[@]}" >/dev/null 2>&1 || true
  done
  [ ! -s "$CALLS" ]
  # Arguments the function cannot take, too few, too many or of the wrong
  # kind, are left to qs, which words them with its definition; the
  # function is not run.
  NOVA_SHELL_IPC_CLIENT='' run shell t count four
  [ "$(NOVA_SHELL_IPC_CLIENT=qs answer t count four)" = "0|$output|" ]
  NOVA_SHELL_IPC_CLIENT='' run shell t two a
  [ "$status" -eq 1 ]
  [[ $output == "nova-shell: Too few arguments provided"* ]]
  # Once each straight from it, and "t count four" once more for the qs half
  # of the comparison.
  [ "$(grep -c '^qs ipc -n -p .* call -- t count four$' "$CALLS")" -eq 2 ]
  [ "$(grep -c '^qs ipc -n -p .* call -- t two a$' "$CALLS")" -eq 1 ]
}

# nova-session-guard as its unit runs it, with stand-ins for logind and the
# user manager (tests/unit/session/session-guard.bats has why), and the real
# nova-shell: the lock's answer is read from the shell itself.
guard() {
  local cgroup=/user.slice/user-1000.slice/user@1000.service/app.slice/nova-session-guard.service
  mkdir -p "$SCRATCH/guard"
  printf '0::%s\n' "$cgroup" >"$SCRATCH/guard/cgroup"
  printf '#!/bin/bash\n[[ $1 == -u ]] && echo 1000 || exec /usr/bin/id "$@"\n' >"$SCRATCH/guard/id"
  printf '#!/bin/bash\necho "loginctl $*" >>"%s/guard/calls"\ncase $1 in show-session) case $4 in User) echo 1000 ;; Remote) echo no ;; Seat) echo seat0 ;; esac ;; esac\n' "$SCRATCH" >"$SCRATCH/guard/loginctl"
  printf '#!/bin/bash\n' >"$SCRATCH/guard/systemctl"
  chmod +x "$SCRATCH"/guard/{id,loginctl,systemctl}
  ln -sf "$NOVA_SHELL" "$SCRATCH/guard/nova-shell"
  for tool in sed sleep timeout; do ln -sf "$(type -P "$tool")" "$SCRATCH/guard/$tool"; done
  : >"$SCRATCH/guard/calls"
  run timeout 60 env -u NOVA_SHELL_IPC_CLIENT PATH="$SCRATCH/guard" XDG_SESSION_ID=3 NOVA_SESSION_GUARD_CGROUP="$SCRATCH/guard/cgroup" \
    NOVA_SESSION_GUARD_ATTEMPTS=3 "$REPO_ROOT/data/session/bin/nova-session-guard"
}

@test "nova-session-guard reads the lock through it: a secure lock ends nothing, a shell that never locks ends its session" {
  unset WAYLAND_DISPLAY
  start_shell
  guard
  [ "$status" -eq 0 ]
  [ ! -s "$SCRATCH/guard/calls" ]
  NOVA_SHELL_IPC_CLIENT='' shell lock set starting
  guard
  [ "$status" -eq 1 ]
  [ "$(grep terminate "$SCRATCH/guard/calls")" = "loginctl terminate-session 3" ]
  # No shell at all: the same.
  kill "$QS_PID"
  wait "$QS_PID" 2>/dev/null || true
  QS_PID=''
  guard
  [ "$status" -eq 1 ]
  [ "$(grep terminate "$SCRATCH/guard/calls")" = "loginctl terminate-session 3" ]
  [[ $output == *"the lock did not engage; ending the session"* ]]
}
