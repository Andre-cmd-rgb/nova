#!/usr/bin/env bats

# nova-launch-shell against a stubbed Quickshell, and a stubbed systemd-cat
# that runs what it is given with its output in a file, as the journal would
# have it: what the shell is started with, and the priority each of its lines
# reaches the journal at. The library it preloads is tried with Quickshell
# itself in tests/unit/shell/alloc.bats; the last test here runs Quickshell
# itself too, when it is installed.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_PATH="$SCRATCH/share" CALLS="$SCRATCH/calls" LOGGER="$SCRATCH/logger" JOURNAL="$SCRATCH/journal"
  export NOVA_SHELL_ALLOC="$SCRATCH/lib/libnova_shell_alloc.so"
  mkdir -p "$SCRATCH/bin" "$SCRATCH/lib"
  touch "$NOVA_SHELL_ALLOC"
  # The shell exits cleanly at once, after a few lines as Quickshell writes
  # them with --no-color: stopped on purpose, so the launcher does not start
  # another.
  cat >"$SCRATCH/bin/quickshell" <<'STUB'
#!/bin/bash
printf '%s | LD_PRELOAD=%s MALLOC_CONF=%s\n' "$*" "${LD_PRELOAD-unset}" "${MALLOC_CONF-unset}" >>"$CALLS"
printf '%s\n' '  INFO: Launching config' ' DEBUG qml: a debug line' '    its next line, indented' \
  '  WARN scene: Binding loop detected for property "width":' 'file:///shell/Bar.qml:22:3' \
  ' ERROR qml: an error' '    at its place, indented' 'pam: a line of another program, after an error' \
  '    its next line, indented' ' FATAL: the end'
echo 'pam: a line of another program, on stderr' >&2
STUB
  # The journal: the lines, as journald reads a "<N>" before each, and a mark
  # once what writes them has ended.
  cat >"$SCRATCH/bin/systemd-cat" <<'STUB'
#!/bin/bash
printf '%s | LD_PRELOAD=%s\n' "$*" "${LD_PRELOAD-unset}" >>"$LOGGER"
while [[ $1 != -- ]]; do shift; done
shift
"$@" >>"$JOURNAL"
: >"$JOURNAL.ended"
STUB
  # Nothing of the session's: no compositor to relaunch into, and no
  # journal of its own written to.
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/hyprctl"
  printf '#!/bin/sh\necho "$*" >>"$SCRATCH/logged"\n' >"$SCRATCH/bin/logger"
  chmod +x "$SCRATCH/bin/quickshell" "$SCRATCH/bin/systemd-cat" "$SCRATCH/bin/hyprctl" "$SCRATCH/bin/logger"
  export PATH="$SCRATCH/bin:$PATH"
  unset LD_PRELOAD MALLOC_CONF
}

teardown() { teardown_scratch; }

launch() { "$REPO_ROOT/src/cli/bin/nova-launch-shell"; }

# What writes the journal ends once the shell has, by itself: no line is
# left for it to wait on.
journal_ended() {
  local i
  for ((i = 0; i < 100; i++)); do
    [[ ! -e $JOURNAL.ended ]] || return 0
    sleep 0.05
  done
  echo "what writes the shell's journal did not end with it" >&2
  return 1
}

@test "the allocator's settings are preloaded into Quickshell alone, not set in the environment" {
  run launch
  [ "$status" -eq 0 ]
  journal_ended
  [ "$(cat "$CALLS")" = "-n --no-color --no-detailed-logs -p $NOVA_PATH/shell | LD_PRELOAD=$NOVA_SHELL_ALLOC MALLOC_CONF=unset" ]
  [[ $(cat "$LOGGER") == "-t nova-shell -- sed -u -E "*" | LD_PRELOAD=unset" ]]
}

@test "a shell that crashed is started again with the library, and the journal says so" {
  # Quickshell's crash handler is off in the shell (src/shell/alloc), so a
  # crash ends it by its signal, which wait gives as 128 and the signal's
  # number: 139 for SIGSEGV. The stub exits so the first time rather than
  # crash, which would leave a core of it with the computer's
  # systemd-coredump. The compositor is still there to start it into.
  cat >"$SCRATCH/bin/quickshell" <<'STUB'
#!/bin/bash
printf '%s | LD_PRELOAD=%s\n' "$*" "${LD_PRELOAD-unset}" >>"$CALLS"
[[ $(wc -l <"$CALLS") -gt 1 ]] || exit 139
STUB
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/bin/hyprctl"
  run launch
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "-n --no-color --no-detailed-logs -p $NOVA_PATH/shell | LD_PRELOAD=$NOVA_SHELL_ALLOC
-n --no-color --no-detailed-logs -p $NOVA_PATH/shell | LD_PRELOAD=$NOVA_SHELL_ALLOC" ]
  [ "$(cat "$SCRATCH/logged")" = "-t nova-shell Nova shell exited with status 139; relaunching." ]
}

# A shell that crashes at every start, with the compositor still there, and
# the pause between starts a sleep that returns at once.
crashing_shell() { # starts it crashes at, from the first; then it exits cleanly
  cat >"$SCRATCH/bin/quickshell" <<STUB
#!/bin/bash
echo started >>"\$CALLS"
[[ \$(wc -l <"\$CALLS") -gt $1 ]] || exit 139
STUB
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/bin/hyprctl"
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/bin/sleep"
  chmod +x "$SCRATCH/bin/sleep"
}

@test "a shell that ends within ten seconds of starting is started again five times a minute at most, then given up on" {
  crashing_shell 99
  run launch
  [ "$status" -eq 1 ]
  [ "$(wc -l <"$CALLS")" -eq 6 ]
  [ "$(grep -c 'status 139; relaunching' "$SCRATCH/logged")" -eq 5 ]
  [ "$(tail -n 1 "$SCRATCH/logged")" = "-t nova-shell Giving up on the Nova shell after 6 relaunches in under a minute." ]
}

@test "a shell that ran ten seconds or more is started again whenever it ends, not counted, as Quickshell's own crash handler did" {
  # Each run counts as one that long here; seven crashes, more than five,
  # then a clean exit.
  crashing_shell 7
  NOVA_SHELL_STEADY=0 run launch
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 8 ]
  [ "$(grep -c 'status 139; relaunching' "$SCRATCH/logged")" -eq 7 ]
  ! grep -q 'Giving up' "$SCRATCH/logged"
}

@test "a library the caller preloads stays preloaded, after Nova's" {
  LD_PRELOAD=/opt/other.so run launch
  [ "$status" -eq 0 ]
  journal_ended
  [[ $(cat "$CALLS") == *" | LD_PRELOAD=$NOVA_SHELL_ALLOC:/opt/other.so MALLOC_CONF=unset" ]]
}

@test "without the library the shell still starts, with jemalloc's own settings" {
  rm "$NOVA_SHELL_ALLOC"
  run launch
  [ "$status" -eq 0 ]
  journal_ended
  [ "$(cat "$CALLS")" = "-n --no-color --no-detailed-logs -p $NOVA_PATH/shell | LD_PRELOAD=unset MALLOC_CONF=unset" ]
}

@test "each line reaches the journal at its level's priority, a message's next line at the one before, never below info, and another program's lines at info" {
  rm "$NOVA_SHELL_ALLOC"
  run launch
  [ "$status" -eq 0 ]
  journal_ended
  [ "$(cat "$JOURNAL")" = '<6>  INFO: Launching config
<7> DEBUG qml: a debug line
<6>    its next line, indented
<4>  WARN scene: Binding loop detected for property "width":
<4>file:///shell/Bar.qml:22:3
<3> ERROR qml: an error
<3>    at its place, indented
<6>pam: a line of another program, after an error
<6>    its next line, indented
<2> FATAL: the end
<6>pam: a line of another program, on stderr' ]
}

@test "the launcher's own end of the journal's pipe is closed: a shell that exits is not waited on by its log" {
  rm "$NOVA_SHELL_ALLOC"
  # A shell that is still running when the launcher is told to stop: it
  # ends, and so does what writes its journal.
  cat >"$SCRATCH/bin/quickshell" <<'STUB'
#!/bin/bash
echo '  INFO: up'
sleep 30 >/dev/null 2>&1 &
trap 'kill $!; exit 0' TERM
wait
STUB
  "$REPO_ROOT/src/cli/bin/nova-launch-shell" &
  local launcher=$!
  local i
  for ((i = 0; i < 100; i++)); do
    grep -q 'up' "$JOURNAL" 2>/dev/null && break
    sleep 0.05
  done
  kill -TERM "$launcher"
  wait "$launcher" || true
  journal_ended
  [ "$(cat "$JOURNAL")" = '<6>  INFO: up' ]
}

# Quickshell itself, offscreen, with the flags the launcher gives it: its
# warning reaches the journal as one, and its log in the runtime directory
# has none of its own debug lines (a FileView's at each read), which
# --no-detailed-logs, a flag `quickshell --help` does not list, leaves out.
# A Quickshell that stops taking that flag says so and does not start ("The
# following argument was not expected"): this fails then, in CI on the
# Quickshell a release ships (packaging/quickshell).
# Quickshell writes that log on a thread of its own, which nothing waits for
# as it exits: a shell that warned and quit at once could leave a log without
# the warning (CI on 2026-12-04; 14 runs in 300 with six shells on one CPU,
# on Quickshell's code as released, without Nova's patches). So the shell
# goes on until the warning is in its log, read here as it runs, and quits
# only once the test makes a file for it.
@test "Quickshell itself takes the launcher's flags: its levels in the journal, no debug lines of its own in its log" {
  local qs
  qs=$(PATH=${PATH#"$SCRATCH/bin:"} command -v quickshell) || needs Quickshell
  rm "$SCRATCH/bin/quickshell" "$NOVA_SHELL_ALLOC"
  ln -s "$qs" "$SCRATCH/bin/quickshell"
  mkdir -p "$NOVA_PATH/shell" "$SCRATCH/home"
  cat >"$NOVA_PATH/shell/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root
  property int reads: 0
  FileView { id: file; path: "/proc/self/stat" }
  FileView {
    id: stop
    path: Quickshell.env("SCRATCH") + "/stop"
    printErrors: false
    onLoaded: Qt.quit()
  }
  Timer {
    interval: 10
    repeat: true
    running: true
    onTriggered: {
      if (root.reads >= 20) {
        stop.reload()
        return
      }
      file.reload()
      if (++root.reads < 20) return
      console.debug("read", root.reads, "times")
      console.warn("a warning")
    }
  }
}
EOF
  # Only what it needs to start, as tests/unit/shell/alloc.bats has it: a
  # desktop's theme settings would have it open the display.
  env -i PATH="$PATH" HOME="$SCRATCH/home" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" LANG=C.UTF-8 \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" DBUS_SYSTEM_BUS_ADDRESS="unix:path=$SCRATCH/no-bus" \
    QT_QPA_PLATFORM=offscreen NOVA_PATH="$NOVA_PATH" NOVA_SHELL_ALLOC="$NOVA_SHELL_ALLOC" \
    SCRATCH="$SCRATCH" LOGGER="$LOGGER" JOURNAL="$JOURNAL" \
    timeout -k 10 60 "$REPO_ROOT/src/cli/bin/nova-launch-shell" &
  local launcher=$! log='' text='' deadline=$((SECONDS + 30))
  # Until the warning is in the log, or the shell has ended (one that does
  # not take the flags never starts), for 30 seconds at most, however long
  # each read takes.
  while ((SECONDS < deadline)); do
    log=$(find "$XDG_RUNTIME_DIR/quickshell/by-id" -name log.qslog 2>/dev/null || true)
    # lint-patterns: qslog read again while the shell runs, until the warning is in it
    [[ -z $log ]] || text=$(timeout -k 5 10 "$qs" log --no-color "$log" 2>/dev/null || true)
    [[ $text != *"WARN qml: a warning"* && ! -e $JOURNAL.ended ]] || break
    sleep 0.05
  done
  echo stop >"$SCRATCH/stop"
  wait "$launcher"
  journal_ended
  [[ $(cat "$JOURNAL") != *"not expected"* ]]
  grep -qxF '<4>  WARN qml: a warning' "$JOURNAL"
  grep -qxF '<7> DEBUG qml: read 20 times' "$JOURNAL"
  local log
  log=$(find "$XDG_RUNTIME_DIR/quickshell/by-id" -name log.qslog)
  [ -n "$log" ]
  # lint-patterns: qslog the warning was read in it above; the file view's debug lines, were they let in, would come all through the run, not at its end alone
  run timeout -k 5 10 "$qs" log --no-color -r '*.debug=true' "$log"
  [ "$status" -eq 0 ]
  [[ $output == *"WARN qml: a warning"* ]]
  [[ $output != *"quickshell.io.fileview"* ]]
}
