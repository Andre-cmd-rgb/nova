#!/usr/bin/env bats

# tools/lint-patterns: each kind of bug it knows is found in a sample that has
# it, and the right way to write the same thing is not, so that the lint can
# run on the whole tree without exceptions.

load ../test_helper

setup() {
  setup_scratch
  LINT=$REPO_ROOT/tools/lint-patterns
}

teardown() { teardown_scratch; }

sample() { # name, then the file's text on stdin
  cat >"$SCRATCH/$1"
  printf '%s\n' "$SCRATCH/$1"
}

@test "locale: translated output read without LC_ALL=C is found, wherever it is read" {
  file=$(sample bad.sh <<'EOF'
#!/bin/bash
mute=$(pactl get-sink-mute @DEFAULT_SINK@)
pactl list sinks | awk '/^Sink #/'
lpstat -d | sed -n 's/^system default destination: //p'
behind=$(pacman -Qu | grep -v '\[ignored\]$')
info=$(pactl \
  subscribe)
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': locale: ' <<<"$output")" -eq 5 ]
  [[ $output == *"bad.sh:6: locale"* ]]
}

@test "locale: untranslated forms, output thrown away, and LC_ALL=C pass" {
  file=$(sample good.sh <<'EOF'
#!/bin/bash
# pactl list sinks, in a comment
mute=$(LC_ALL=C.UTF-8 pactl get-sink-mute @DEFAULT_SINK@)
pactl list sinks short | cut -f2
pactl get-default-sink
pacman -Si -- "$target" >/dev/null 2>&1 || exit 1
pacman -Qq | grep -x nova
LC_ALL=C pacman -Qu
pactl set-sink-mute @DEFAULT_SINK@ toggle
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
}

@test "locale: a QML command array reading pactl is found without env LC_ALL=C" {
  bad=$(sample Bad.qml <<'EOF'
import Quickshell.Io
Process { command: ["pactl", "subscribe"] }
EOF
  )
  good=$(sample Good.qml <<'EOF'
import Quickshell.Io
Process { command: ["env", "LC_ALL=C.UTF-8", "pactl", "subscribe"] }
EOF
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [[ $output == *"Bad.qml:2: locale"* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

@test "exec: a redirection exec would keep for the script is found; braced, or inside <( ), it is not" {
  file=$(sample exec.sh <<'EOF'
#!/bin/bash
exec {lock}>"$dir/.lock" 2>/dev/null || exit 0
exec 3>"$dir/log" 2>/dev/null
{ exec {lock}>"$dir/.lock"; } 2>/dev/null || exit 0
exec {events}< <(exec socat -U - "UNIX-CONNECT:$socket" 2>/dev/null)
exec {fd}>&-
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': exec: ' <<<"$output")" -eq 2 ]
  [[ $output == *"exec.sh:2: exec"* && $output == *"exec.sh:3: exec"* ]]
}

@test "exec: a group whose exec moves fd 2 is found, as the group puts it back; one that opens a descriptor is not" {
  file=$(sample group.sh <<'EOF'
#!/bin/bash
{ exec >>"$LOG" 2>&1; } 2>/dev/null || exec >/dev/null 2>&1
{ exec 2>"$err"; } 2>/dev/null
{ exec {lock}>"$dir/.lock"; } 2>/dev/null || exit 0
{ exec 3>&2; } 2>/dev/null
exec 2>/dev/null
exec >>"$LOG" 2>&1 || exec >/dev/null 2>&1
{ exec >>"$LOG" 2>&1; } >/dev/null 2>&1
{ exec &>>"$LOG"; } &>/dev/null
{
  exec >>"$LOG" 2>&1
} 2>/dev/null
{
  exec {fd}>"$LOG"
} 2>/dev/null
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': exec: ' <<<"$output")" -eq 5 ]
  [[ $output == *"group.sh:2: exec"* && $output == *"group.sh:3: exec"* ]]
  [[ $output == *"group.sh:8: exec"* && $output == *"group.sh:9: exec"* && $output == *"group.sh:11: exec"* ]]
}

@test "grep: journalctl -g with nothing to catch its exit 1 is found" {
  file=$(sample grep.sh <<'EOF'
#!/bin/bash
last=$(journalctl -b -u ModemManager.service -o cat \
  -g 'Invalid transition' | tail -n 1)
last=$(journalctl -b -o cat \
  -g 'Invalid transition' | tail -n 1) || true
if journalctl -b --grep='x' -q; then :; fi
nova-notification-send -g glyph "title"
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$output" = "$file:2: grep: journalctl -g exits 1 when nothing matches: add || true, or test it" ]
}

# qs writes its log file on a thread of its own: read as qs ends, it may
# lack the last lines, a warning among them, and a run passes with it.
@test "qslog: qs log run for what a run said is found, however it is started" {
  file=$(sample qslog.sh <<'EOF'
#!/bin/bash
problems=$(env -i HOME="$work/home" PATH=/usr/bin \
  "$qs" log --no-color -p "$work/shell/$name.qml" 2>&1 | grep WARN || true)
qs log --no-color -p "$SHELL_DIR" 2>/dev/null | sed -n 1p
log=$(timeout 10 /usr/bin/qs log -p "$dir" || true)
[[ -n $dir ]] && ${qs} log -p "$dir" >"$out"
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': qslog: ' <<<"$output")" -eq 4 ]
  local line
  for line in 2 4 5 6; do [[ $output == *"qslog.sh:$line: qslog: qs log may lack the last lines of a run"* ]]; done
}

@test "qslog: qs's own output, its other commands, and the words in text or a comment pass" {
  file=$(sample good.sh <<'EOF'
#!/bin/bash
timeout 60 "$qs" --no-color -p "$work/shell/$name.qml" >"$work/said" 2>&1 || status=$?
answer=$(qs ipc -p "$SHELL_DIR" call shell ping)
# qs log reads the log file qs writes on a thread of its own
echo "see qs log for more"
cat <<TEXT
run: qs log -p <dir>
TEXT
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "patsub: a bare & in a replacement is found; an escaped one is not" {
  file=$(sample patsub.sh <<'EOF'
#!/bin/bash
escaped=${font//</&lt;}
escaped=${font//&/\&amp;}
escaped=${escaped//</\&lt;}
flags=${flags//,/ }
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$output" = "$file:2: patsub: a bare & in a replacement is the text matched (bash 5.2): write \\&" ]
}

@test "shadow: state or data on an Item root is found; on a QtObject root, or deeper in, it is not" {
  bad=$(sample View.qml <<'EOF'
import QtQuick
Column {
  property string state: "idle"
  readonly property var data: []
  Item {
    property string state: "nested"
  }
}
EOF
  )
  good=$(sample Run.qml <<'EOF'
import QtQuick
QtObject {
  readonly property string state: "running"
}
EOF
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': shadow: ' <<<"$output")" -eq 2 ]
  [[ $output == *"View.qml:3: shadow"* && $output == *"View.qml:4: shadow"* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

@test "locale: pacman run for the user to watch, and -Qqu's names, pass" {
  file=$(sample pacman.sh <<'EOF2'
#!/bin/bash
pacman -Syu
sudo pacman -Su --noconfirm
names=$(pacman -Qqu)
info=$(pacman -Si linux)
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$output" = "$file:5: locale: pacman read in the user's language: run it with LC_ALL=C" ]
}

@test "exec: a bare exec 2>/dev/null says what it does, and passes" {
  file=$(sample quiet.sh <<'EOF2'
#!/bin/bash
exec 2>/dev/null
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
}

@test "patsub: a quoted & is the character" {
  file=$(sample quoted.sh <<'EOF2'
#!/bin/bash
escaped=${font//&/"&amp;"}
escaped=${font//</'&lt;'}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
}

@test "grep: a statement ended by a pipe is read on to its end, || and all" {
  file=$(sample piped.sh <<'EOF2'
#!/bin/bash
last=$(journalctl -b -o cat -g 'Invalid transition' |
  tail -n 1) || true
last=$(journalctl -b -o cat -g 'Invalid transition' |
  tail -n 1)
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [[ $output == "$file:4: grep"* ]]
  [ "$(wc -l <<<"$output")" -eq 1 ]
}

@test "shadow: a window root hides data, not state; required and default count" {
  window=$(sample Window.qml <<'EOF2'
import Quickshell
PanelWindow {
  property string state: "shown"
  required property var data
}
EOF2
  )
  run "$LINT" "$window"
  [ "$status" -eq 1 ]
  [ "$output" = "$window:4: shadow: a property named data on the root hides the root's own: name it for what it holds" ]
}

@test "locale: a QML command array over several lines is read whole" {
  file=$(sample Lines.qml <<'EOF2'
import Quickshell.Io
Process {
  command: [
    "pactl",
    "subscribe"
  ]
}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [[ $output == *"Lines.qml:3: locale"* ]]
}

@test "no files to check is an error, not a pass" {
  run env GIT_DIR=/nonexistent "$LINT"
  [ "$status" -eq 2 ]
  [[ $output == *"found no files to check"* ]]
}

@test "locale: pactl with its options first, pacman -Qk, and CUPS in a QML array are found" {
  file=$(sample options.sh <<'EOF2'
#!/bin/bash
sinks=$(timeout 2 pactl -f json list sinks | jq '.[]')
checked=$(pacman -Qk nova 2>&1 || true)
EOF2
  )
  qml=$(sample Cups.qml <<'EOF2'
import Quickshell.Io
Process { command: ["lpstat", "-v"] }
EOF2
  )
  run "$LINT" "$file" "$qml"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': locale: ' <<<"$output")" -eq 3 ]
}

@test "grep: a || before journalctl does not count for it" {
  file=$(sample before.sh <<'EOF2'
#!/bin/bash
[[ -n $x ]] || last=$(journalctl -b -o cat -g 'Invalid transition' | tail -n 1)
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [[ $output == "$file:2: grep"* ]]
}

@test "locale: each command of a joined statement is checked on its own" {
  file=$(sample commands.sh <<'EOF2'
#!/bin/bash
command -v pacman >/dev/null &&
  info=$(pacman -Qi foo)
pacman -Syu && pacman -Qi foo | grep -q x
LC_ALL=C pacman -Qu >"$t" ||
  pactl list sinks | grep -c Sink
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': locale: ' <<<"$output")" -eq 3 ]
  [[ $output == *"commands.sh:2: locale"* && $output == *"commands.sh:4: locale"* && $output == *"commands.sh:5: locale"* ]]
}

@test "a heredoc is text, and a statement still open at the end of a file is checked" {
  file=$(sample text.sh <<'SAMPLE'
#!/bin/bash
cat <<EOF
pactl list sinks
EOF
cat <<-'END' |
	lpstat -d
	END
  wc -l
pactl list sinks |
SAMPLE
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$output" = "$file:9: locale: pactl read in the user's language: run it with LC_ALL=C.UTF-8" ]
}

@test "QML: a bracket in a string opens no array, and pactl's options before its command count" {
  file=$(sample Strings.qml <<'SAMPLE'
import Quickshell.Io
Item {
  Process { command: ["sh", "-c", "tr -d ["] }
  Process { command: ["lpstat", "-v"] }
  Process { command: ["pactl", "-f", "json", "list", "sinks"] }
}
SAMPLE
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': locale: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Strings.qml:4: locale"* && $output == *"Strings.qml:5: locale"* ]]
}

@test "fullscreen: a window over the whole screen in a theme's colour, or in none, is found" {
  file=$(sample Lock.qml <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Wayland

Item {
  WlSessionLock {
    WlSessionLockSurface {
      color: Commons.Color.background
      Item {
        Rectangle { color: "red" }
      }
    }
  }

  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
    color: Commons.Color.background
  }

  component Cover: PanelWindow {
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
  }

  PanelWindow {
    anchors.top: true
    anchors.bottom: true
    anchors.left: true
    anchors.right: true
    color: "white"
  }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': fullscreen: ' <<<"$output")" -eq 4 ]
  [[ $output == *"Lock.qml:7: fullscreen"* && $output == *"Lock.qml:15: fullscreen"* ]]
  [[ $output == *"Lock.qml:20: fullscreen: a window over the whole screen with no color"* && $output == *"Lock.qml:29: fullscreen"* ]]
}

@test "fullscreen: black or transparent passes, and a window along one edge may take the theme's colour" {
  file=$(sample Fine.qml <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Wayland

Scope {
  WlSessionLock {
    WlSessionLockSurface {
      color: "black"
    }
  }

  PanelWindow {
    anchors { top: true; right: true; bottom: true; left: true }
    color: "transparent"
    Rectangle {
      anchors.fill: parent
      color: Commons.Color.background
    }
  }

  PanelWindow {
    anchors { top: true; left: true; right: true }
    color: Commons.Color.bar.background
  }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "fullscreen: a window keeps its edges across one nested in it, and a comment hides nothing" {
  file=$(sample Nested.qml <<'EOF2'
import QtQuick
import Quickshell

Scope {
  PanelWindow {
    anchors.top: true
    anchors.bottom: true
    PanelWindow {
      anchors.top: true
      color: Commons.Color.bar.background
    }
    anchors.left: true
    anchors.right: true
    color: Commons.Color.background
  }

  PanelWindow { // the cover
    anchors { top: true; bottom: true; left: true; right: true }
    color: Commons.Color.background
  }

  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true } // all four
    color: "black" // drawn over at once
  }
}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': fullscreen: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Nested.qml:5: fullscreen"* && $output == *"Nested.qml:17: fullscreen"* ]]
}

@test "fullscreen: a window sized to the screen, one by another name, and one indented its own way are found" {
  sized=$(sample Sized.qml <<'EOF2'
import QtQuick
import Quickshell

FloatingWindow {
    implicitWidth: screen.width
    implicitHeight: screen.height
}
EOF2
  )
  cover=$(sample Cover.qml <<'EOF2'
import Quickshell

PanelWindow {
  color: Commons.Color.background
}
EOF2
  )
  shade=$(sample Shade.qml <<'EOF2'
import Quickshell

PanelWindow {
  color: "transparent"
}
EOF2
  )
  uses=$(sample Uses.qml <<'EOF2'
import QtQuick

Item {
  Cover {
    anchors { top: true; bottom: true; left: true; right: true }
  }
  Shade {
    anchors { top: true; bottom: true; left: true; right: true }
  }
  Shade {
    anchors { top: true; bottom: true; left: true; right: true }
    color: Commons.Color.background
  }
  Cover {
    anchors.top: true
  }
}
EOF2
  )
  run "$LINT" "$sized" "$cover" "$shade" "$uses"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': fullscreen: ' <<<"$output")" -eq 3 ]
  [[ $output == *"Sized.qml:4: fullscreen: a window over the whole screen with no color"* ]]
  [[ $output == *"Uses.qml:4: fullscreen"* && $output == *"Uses.qml:10: fullscreen"* ]]
}

@test "pipefail: a reader that stops early under pipefail is found, wherever its status is looked at" {
  file=$(sample early.sh <<'EOF2'
#!/bin/bash
set -euo pipefail
ps -e | sort | head -n 25
if pacman -Qq | grep -q '^lib32-'; then lib32=1; fi
name=$(iw dev | awk '$1 == "Interface" { print $2; exit }')
first=$(find . -name '*.conf' |
  sed q)
! lsblk -nro TYPE | grep -Eqx 'crypt' || exit 1
found=$(journalctl -b | grep -m1 'oops')
printf '%s\n' "${list[@]}" | grep -qxF -- "$name" && echo there
echo "$(ps -e | head -n 1)"
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': pipefail: ' <<<"$output")" -eq 7 ]
  for line in 3 4 5 6 8 9 10; do [[ $output == *"early.sh:$line: pipefail"* ]]; done
}

@test "pipefail: readers that read to the end, a status nobody looks at, a reason, and no pipefail pass" {
  file=$(sample fine.sh <<'EOF2'
#!/bin/bash
set -euo pipefail
ps -e | sort | awk 'NR <= 25'
if pacman -Qq | grep '^lib32-' >/dev/null; then lib32=1; fi
name=$(iw dev | awk '$1 == "Interface" && !found++ { print $2 }')
battery=$(upower -e | grep -m1 BAT || true)
while read -r line; do echo "$line"; done < <(ps -e | head -n 10)
echo "$(ps -e | head -n 1)"
brightnessctl -m | awk -F, '{ print $4; read = 1 } END { exit !read }'
last=$(ps -e | head -n -1 | tail -n 1)
case $1 in
  show | read) echo read ;;
esac
# lint-patterns: pipefail one line of 64 bytes, written in one go
line=$(head -c 64 -- "$file" | head -n 1)
grep -q x <<<"$text"
EOF2
  )
  plain=$(sample plain.sh <<'EOF2'
#!/bin/bash
set -eu
ps -e | head -n 1
EOF2
  )
  run "$LINT" "$file" "$plain"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pipefail: a reader in a quoted \$( ), in an assignment after && or if, and in a subshell is found" {
  file=$(sample hidden.sh <<'EOF2'
#!/bin/bash
set -euo pipefail
x="$(seq 100000 | head -n 1)"
[[ -t 0 ]] && y=$(seq 100000 | head -n 1)
if [[ -d $d ]] && file=$(find "$d" -name '*.desktop' | head -n 1) && [[ -f $file ]]; then echo "$file"; fi
(seq 100000 | grep -q x) && echo found
( seq 100000 | grep -q '^1$' )
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': pipefail: ' <<<"$output")" -eq 5 ]
  for line in 3 4 5 6 7; do [[ $output == *"hidden.sh:$line: pipefail"* ]]; done
}

@test "pipefail: a q in a sed s command or address, an argument after --, an awk string, || true after the pipeline, and local pass" {
  file=$(sample quiet.sh <<'EOF2'
#!/bin/bash
set -euo pipefail
ps -e | sed 's/q /x /'
ps -e | sed -n '/q /p'
ps -e | sed 's|a|q |g' >/dev/null
ps -e | grep -F -- -quiet >/dev/null
ps -e | grep -e 'a -q b' >/dev/null
ps -e | awk '{ print "exit" }'
seq 100000 | head -n 5 | wc -l || true
f() { local z=$(seq 100000 | head -n 1); echo "$z"; }
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "pipefail: a sourced file runs under the pipefail of what sources it; a reason needs words" {
  lib=$(sample lib.bash <<'EOF2'
# shellcheck shell=bash
keymap() { localectl list-keymaps | grep -qx -- "$1"; }
# lint-patterns: pipefail
first() { sed -n 's/^a=//p' "$1" | head -n 1; }
EOF2
  )
  run "$LINT" "$lib"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': pipefail: ' <<<"$output")" -eq 2 ]
  [[ $output == *"lib.bash:2: pipefail"* && $output == *"lib.bash:4: pipefail"* ]]
}

@test "fullscreen: a window written on one line is read property by property, and a block comment hides what it holds" {
  file=$(sample One.qml <<'EOF'
import QtQuick
import Quickshell

Scope {
  PanelWindow { anchors { top: true; bottom: true; left: true; right: true }; color: "black" }
  PanelWindow { width: screen.width; height: screen.height; color: "red" }
  PanelWindow { anchors.top: true; anchors.bottom: true; anchors.left: true; anchors.right: true; color: "red" }
  Component { PanelWindow { anchors { top: true; bottom: true; left: true; right: true } color: "red" } }
  /* Once:
  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
  }
  { an unpaired brace in the comment
  */
  PanelWindow {
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
  }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': fullscreen: ' <<<"$output")" -eq 3 ]
  [[ $output == *"One.qml:6: fullscreen"* && $output == *"One.qml:7: fullscreen"* ]]
  [[ $output == *'One.qml:8: fullscreen: a window over the whole screen shows its color before what is in it: color: "black" or "transparent", not "red"'* ]]
}

@test "process: one written on one line, and one destroyed from an object of its own, are found" {
  file=$(sample Short.qml <<'EOF'
import QtQuick
import Quickshell.Io

Item {
  property Component a: Component { Process { id: p1; running: true; onExited: p1.destroy() } }
  property Component b: Component {
    Process {
      id: p2
      running: true
      stdout: StdioCollector { onStreamFinished: p2.destroy() }
    }
  }
  property Component c: Component {
    Process { id: p3; running: true; onExited: p3.destroy(); onRunningChanged: if (!running) p3.destroy() }
  }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': process: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Short.qml:5: process"* && $output == *"Short.qml:7: process"* ]]
}

@test "process: a Process that goes once it has exited, and never if it cannot start, is found" {
  file=$(sample Ask.qml <<'EOF'
import QtQuick
import Quickshell.Io

Item {
  readonly property Component asker: Component {
    Process {
      id: one
      running: true
      stdout: StdioCollector { id: said }
      onExited: code => {
        console.info(said.text)
        one.destroy()
      }
    }
  }
  property Component other: Component {
    Process {
      id: two
      // destroy() in a comment is no destroying
      onExited: two.end()
      function end() { two.destroy() }
    }
  }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': process: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Ask.qml:6: process"* && $output == *"Ask.qml:17: process"* ]]
}

@test "process: one that hears it stopped running, or is never destroyed, passes" {
  file=$(sample Fine.qml <<'EOF'
import QtQuick
import Quickshell.Io

Item {
  readonly property Component asker: Component {
    Process {
      id: one
      property bool done: false
      running: true
      onExited: one.end()
      onRunningChanged: if (!running) one.end()
      function end() {
        if (done) return
        done = true
        one.destroy()
      }
    }
  }
  Process {
    id: kept
    command: ["true"]
    onExited: console.info("again")
  }
  // A Timer that goes is no Process.
  Timer { id: once; onTriggered: once.destroy() }
}
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "decoder: a decoder of outside files run outside nova-sandboxed is found, however it is started" {
  file=$(sample bad.sh <<'EOF'
#!/bin/bash
ffmpeg -i "$file" -frames:v 1 "$out"
timeout 10 pdftoppm -png -- "$file" "$out"
size=$(vipsthumbnail "$file" -o "$out")
if VIPS_CONCURRENCY=1 vips copy "$file" "$out"; then :; fi
[[ -s $out ]] || magick "$file" "$out"
echo done; ffprobe -v error "$file"
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': decoder: ' <<<"$output")" -eq 6 ]
  [[ $output == *"bad.sh:7: decoder"* ]]
}

@test "decoder: one run in nova-sandboxed, a trusted file said so, and the words in text pass" {
  file=$(sample good.sh <<'EOF'
#!/bin/bash
sandboxed() { timeout 10 nova-sandboxed "$file" "$work" "$@"; }
sandboxed ffmpeg -i "$file" -frames:v 1 "$out"
timeout 30 /usr/lib/nova/bin/nova-sandboxed "$tmp" "$work" \
  vipsthumbnail "$tmp" -o "$work/made.png"
# lint-patterns: decoder the recording this script has just made
ffmpeg -i "$recording" "$ready"
ffprobe -v error "$recording" # lint-patterns: decoder ours, just made
echo "install ffmpeg to convert videos"
pacman -S --needed ffmpeg
EOF
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
}

@test "plaintext: a Text or Label whose words are worked out, with no format, is found" {
  file=$(sample Name.qml <<'EOF2'
import QtQuick
import QtQuick.Controls

Item {
  property string name: ""
  Text {
    text: root.name
  }
  Label { text: name + " more" }
  Text {
    text: {
      return name
    }
  }
}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': plaintext: ' <<<"$output")" -eq 3 ]
  [[ $output == *"Name.qml:6: plaintext"* && $output == *"Name.qml:9: plaintext"* && $output == *"Name.qml:10: plaintext"* ]]
}

@test "plaintext: a file's own component of a Text sets its format where it is made" {
  file=$(sample Made.qml <<'EOF2'
import QtQuick

Item {
  property string name: ""
  Words { text: name }
  Plain { text: name }
  Label { text: name }
  Rich { text: name }
  component Words: Text {
    color: "white"
  }
  component Plain: Text { textFormat: Text.PlainText }
  component Label: Text {
    textFormat: Text.PlainText
  }
  component Rich: Label { color: "red" }
}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': plaintext: ' <<<"$output")" -eq 1 ]
  [[ $output == *"Made.qml:9: plaintext: a component made of a Text"* ]]
}

@test "plaintext: one string, a format set, and Nova's plain components pass" {
  file=$(sample Plain.qml <<'EOF2'
import QtQuick

Item {
  property string name: ""
  Text { text: "Literal words" }
  Text { text: 'single' }
  Text { text: name; textFormat: Text.PlainText }
  Text {
    textFormat: Text.StyledText
    text: "<b>" + name + "</b>"
  }
  Caption { text: name }
}
EOF2
  )
  run "$LINT" "$file"
  [ "$status" -eq 0 ]
}

@test "imports: an import out of its group is found; Qt's, Quickshell's, qs. and files in order pass" {
  bad=$(sample Mixed.qml <<'EOF2'
import Quickshell
import QtQuick
import qs.Commons
import "Model.js" as Model
import Quickshell.Io

Item {
}
EOF2
  )
  good=$(sample Kept.qml <<'EOF2'
pragma Singleton
import QtQuick
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "../../Commons/PowerMode.js" as PowerMode

Item {
}
EOF2
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': imports: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Mixed.qml:2: imports: "* && $output == *"Mixed.qml:5: imports: "* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

@test "imports: an indented import and a module in no group are found; comments and the root's text are not imports" {
  bad=$(sample Odd.qml <<'EOF2'
import Quickshell
  import QtQuick
import org.kde.kirigami

Item {
}
EOF2
  )
  good=$(sample Quiet.qml <<'EOF2'
import QtQuick
import Quickshell
/* An import of the old days:
import QtQuick.Layouts
*/
// import QtQml
import qs.Commons

Item {
  property string help: `
import QtQuick
`
}
EOF2
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': imports: ' <<<"$output")" -eq 2 ]
  [[ $output == *"Odd.qml:2: imports: an import out of its group"* ]]
  [[ $output == *"Odd.qml:3: imports: an import of org.kde.kirigami, in none of the groups"* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

# The root is the first object out of a comment: one in a comment above the
# imports leaves them checked. An import may end with a ;.
@test "imports: an object in a comment is no root, and an import with a ; is read" {
  bad=$(sample Late.qml <<'EOF2'
/* Its root was once
Item {
}
*/
import Quickshell;
import QtQuick;

Item {
}
EOF2
  )
  good=$(sample Ended.qml <<'EOF2'
import QtQuick;
import Quickshell; // the shell's
import qs.Commons

Item {
}
EOF2
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': imports: ' <<<"$output")" -eq 1 ]
  [[ $output == *"Late.qml:6: imports: an import out of its group"* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

@test "visible: a holder bound to the visible of what is inside it is found; a sibling's, an ancestor's, a condition or a window's passes" {
  bad=$(sample Run.qml <<'EOF'
import QtQuick
Column {
  Item {
    visible: line.visible || words.visible
    Rectangle { id: line; visible: running }
    Column {
      Text { id: words; visible: text !== "" }
    }
  }
  Item {
    visible: inner.visible
    Item { id: inner }
  }
}
EOF
  )
  good=$(sample Page.qml <<'EOF'
import QtQuick
Column {
  id: page
  Rectangle { id: line; visible: running }
  Text { visible: line.visible && ready }
  Item {
    visible: running || left !== ""
    Rectangle { visible: page.visible }
    Text { text: "a.visible"; visible: running }
  }
  Item { visible: "line.visible" !== "" }
  PanelWindow {
    visible: card.visible
    Rectangle { id: card; visible: shown }
  }
}
EOF
  )
  run "$LINT" "$bad"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': visible: ' <<<"$output")" -eq 3 ]
  [[ $output == *"Run.qml:4: visible: visible bound to line.visible"* && $output == *"Run.qml:4: visible: visible bound to words.visible"* && $output == *"Run.qml:11: visible: visible bound to inner.visible"* ]]
  run "$LINT" "$good"
  [ "$status" -eq 0 ]
}

@test "console: console.log, however written, and print(), which Qt logs at debug, are found; a level said, a comment or a string passes" {
  file=$(sample Say.qml <<'EOF'
import QtQuick

Item {
  // console.log in a comment is no call
  Component.onCompleted: console.log("ready")
  function step(what) {
    console.info("step " + what)
    console.debug("detail")
    console.warn("odd")
    myconsole.log("not the console")
    print("said")
    printer.print(what)
    const help = "say it with console.log(x) or print(x)"
    /* console.log("over")
       print("lines") */
    console.info(`a ${what}: print(it)`) // console.log(it)
    console .log("spaced")
    console["log"]("indexed")
    console.info("console[\"log\"](x)")
  }
}
EOF
  )
  js=$(sample say.js <<'EOF'
function said(what) { console.log(what) }
function told(what) { return 'print(' + what + ')' }
EOF
  )
  run "$LINT" "$file" "$js"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': console: ' <<<"$output")" -eq 5 ]
  [[ $output == *"Say.qml:5: console"* && $output == *"Say.qml:11: console: print()"* && $output == *"say.js:1: console"* ]]
  [[ $output == *"Say.qml:17: console"* && $output == *"Say.qml:18: console"* ]]
}

@test "runnable: a file a Rust test makes runnable itself is found, in a tests/ folder, a test module or the file one names" {
  mkdir -p "$SCRATCH/tests" "$SCRATCH/src/foo"
  cat >"$SCRATCH/tests/stubs.rs" <<'EOF2'
fn stub(path: &Path) {
    fs::write(path, "#!/bin/sh\n").unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
    std::fs::set_permissions(path, std::os::unix::fs::PermissionsExt::from_mode(0o700)).unwrap();
    // lint-patterns: runnable
    perms.set_mode(0o755);
}
EOF2
  cat >"$SCRATCH/src/main.rs" <<'EOF2'
#[cfg(test)]
mod testing;
mod foo;
EOF2
  cat >"$SCRATCH/src/testing.rs" <<'EOF2'
pub fn stub(file: &Path) {
    fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
}
EOF2
  cat >"$SCRATCH/src/foo.rs" <<'EOF2'
#[cfg(test)] mod helpers;

#[cfg(test)]
#[allow(dead_code)]
mod tests {
    fn script(file: &Path) {
        fs::set_permissions(file, fs::Permissions::from_mode(0o775)).unwrap();
    }
}
EOF2
  cat >"$SCRATCH/src/foo/helpers.rs" <<'EOF2'
pub fn stub(file: &Path) {
    fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
}
EOF2
  run "$LINT" "$SCRATCH/tests/stubs.rs" "$SCRATCH/src/main.rs" "$SCRATCH/src/testing.rs" "$SCRATCH/src/foo.rs" "$SCRATCH/src/foo/helpers.rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': runnable: ' <<<"$output")" -eq 6 ]
  [[ $output == *"tests/stubs.rs:3: runnable"* ]]
  [[ $output == *"tests/stubs.rs:4: runnable"* ]]
  [[ $output == *"tests/stubs.rs:6: runnable"* ]]
  [[ $output == *"src/testing.rs:2: runnable"* ]]
  [[ $output == *"src/foo.rs:7: runnable"* ]]
  [[ $output == *"src/foo/helpers.rs:2: runnable"* ]]
}

# The same file, made runnable as it is opened (OpenOptions' mode), with a
# mode written another way, or copied: fs::copy gives the copy its source's
# mode, so a copy of a program is one the test's own process wrote.
@test "runnable: an OpenOptions mode, any octal form of a runnable mode, and an fs::copy in a test are found" {
  mkdir -p "$SCRATCH/tests"
  cat >"$SCRATCH/tests/forms.rs" <<'EOF2'
fn stubs(dir: &Path) {
    let mut file = fs::OpenOptions::new().write(true).create(true).mode(0o755).open(dir.join("a")).unwrap();
    fs::set_permissions(dir.join("b"), fs::Permissions::from_mode(0o0755)).unwrap();
    perms.set_mode(0o100755);
    fs::OpenOptions::new().write(true).create_new(true).mode(0o0700).open(dir.join("c")).unwrap();
    fs::copy("/usr/bin/true", dir.join("d")).unwrap();
    std::fs::copy(env!("CARGO_BIN_EXE_nova-x"), dir.join("e")).map(drop).unwrap();
}
EOF2
  run "$LINT" "$SCRATCH/tests/forms.rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': runnable: ' <<<"$output")" -eq 6 ]
  local line
  for line in 2 3 4 5; do [[ $output == *"forms.rs:$line: runnable: a file made runnable by the test itself"* ]]; done
  for line in 6 7; do [[ $output == *"forms.rs:$line: runnable: a file copied, with its source's mode, by the test itself"* ]]; done
}

@test "runnable: the shared helper, a folder said so, a mode that runs nothing, and a program's own code pass" {
  mkdir -p "$SCRATCH/tests" "$SCRATCH/src"
  cat >"$SCRATCH/tests/stubs.rs" <<'EOF2'
fn stub(path: &Path) {
    runnable(path, "#!/bin/sh\n");
    fs::set_permissions(path, fs::Permissions::from_mode(0o644)).unwrap();
    // lint-patterns: runnable a folder, the runtime one, made private
    fs::set_permissions(&run, fs::Permissions::from_mode(0o700)).unwrap();
    fs::set_permissions(&run, fs::Permissions::from_mode(0o700)).unwrap(); // lint-patterns: runnable a folder
    fs::OpenOptions::new().write(true).create(true).mode(0o0600).open(&path).unwrap();
    assert_eq!(fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o755);
    // lint-patterns: runnable the palettes, none of them run
    fs::copy(&palette, &target).unwrap();
    fs::copy(&notes, &kept).unwrap(); // lint-patterns: runnable a text file
    io::copy(&mut reader, &mut writer).unwrap();
}
EOF2
  cat >"$SCRATCH/src/main.rs" <<'EOF2'
mod helpers;

fn private(runtime: &Path) {
    fs::set_permissions(runtime, fs::Permissions::from_mode(0o700)).unwrap();
    fs::copy("/usr/lib/nova/bin/nova-x", runtime.join("nova-x")).unwrap();
}

#[cfg(test)]
fn only_in_tests() {}
EOF2
  cat >"$SCRATCH/src/helpers.rs" <<'EOF2'
pub fn install(file: &Path) {
    fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
}
EOF2
  run "$LINT" "$SCRATCH/tests/stubs.rs" "$SCRATCH/src/main.rs" "$SCRATCH/src/helpers.rs"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "skipped: a Rust test that says it skipped and returns is found; needs, a reason, and a program's own words pass" {
  mkdir -p "$SCRATCH/tests" "$SCRATCH/src"
  cat >"$SCRATCH/tests/journal.rs" <<'EOF2'
fn written() {
    if !Path::new(REMOTE).exists() {
        eprintln!("skipped: no systemd-journal-remote");
        return;
    }
    if !on_path("secret-tool") { println!("Skipping: no secret-tool"); return; }
    if missing { return needs("systemd-journal-remote"); }
    // lint-patterns: skipped a step of the test's own that it passes over
    eprintln!("skipped the second write");
    eprint!("skip: {}", what); // lint-patterns: skipped what the stand-in was told
    // lint-patterns: runnable not this kind
    eprintln!("skipped: no dbus-daemon");
}
EOF2
  cat >"$SCRATCH/src/main.rs" <<'EOF2'
fn main() {
    eprintln!("skipped {n} rules this browser cannot apply");
}

#[cfg(test)]
mod tests {
    fn bus() {
        eprintln!("skipped: no dbus-daemon to run a private bus with");
    }
}
EOF2
  run "$LINT" "$SCRATCH/tests/journal.rs" "$SCRATCH/src/main.rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': skipped: ' <<<"$output")" -eq 4 ]
  [[ $output == *"tests/journal.rs:3: skipped"* ]]
  [[ $output == *"tests/journal.rs:6: skipped"* ]]
  [[ $output == *"tests/journal.rs:12: skipped"* ]]
  [[ $output == *"src/main.rs:8: skipped"* ]]
}

# A Rust test that finds what it needs missing and returns is shown by
# cargo as passed, in CI as well (zone.rs's a_rule_as_rrules, without
# tzdata): a bare return right after a probe, the opening of an if, an else
# or a let-else, on its line or the next, prints aside.
@test "returned: a bare return right after a probe in a #[test] is found, on its line or the next, prints aside" {
  mkdir -p "$SCRATCH/tests"
  cat >"$SCRATCH/tests/zone.rs" <<'EOF2'
#[test]
fn a_rule() {
    if zone("Europe/Rome").is_none() {
        return;
    }
    assert!(true);
}

#[test]
fn rome() {
    let Some(rome) = zone("Europe/Rome") else {
        return;
    };
}

#[test]
#[should_panic]
fn on_one_line() {
    let Some(x) = which("socat") else { return };
    if !Path::new("/usr/share/zoneinfo").exists() { return; }
}

#[test]
fn passed_over() {
    let Some(model) = std::env::var_os("MODEL") else {
        eprintln!(
            "passed over: no model"
        );
        return;
    };
    if a
        || b
    {
        return;
    }
    if x {
        y();
    } else {
        // lint-patterns: runnable a reason of another kind
        return;
    }
}
EOF2
  run "$LINT" "$SCRATCH/tests/zone.rs"
  [ "$status" -eq 1 ]
  [ "$(grep -o '^[^ ]*: returned: ' <<<"$output" | sed "s#^$SCRATCH/##" | tr '\n' ' ')" = "tests/zone.rs:4: returned:  tests/zone.rs:12: returned:  tests/zone.rs:19: returned:  tests/zone.rs:20: returned:  tests/zone.rs:29: returned:  tests/zone.rs:34: returned:  tests/zone.rs:40: returned:  " ]
  [ "${#lines[@]}" -eq 7 ]
}

@test "returned: needs, PrivateBus::start's None, a reason, a test that does not run, a helper's and a program's own returns pass" {
  mkdir -p "$SCRATCH/tests" "$SCRATCH/src"
  cat >"$SCRATCH/tests/bus.rs" <<'EOF2'
#[test]
fn on_a_private_bus() {
    let Some(private) = PrivateBus::start() else {
        return;
    };
    let Some((bus, ctx)) = bus_for(&dir) else {
        return;
    };
    if zone("Europe/Rome").is_none() {
        return nova_sd::testing::needs("tzdata, the zone database");
    }
    if env::var_os("CHILD").is_none() {
        // lint-patterns: returned the test above runs it as a child
        return;
    }
    if env::var_os("OTHER").is_none() { return; } // lint-patterns: returned run by the test above
    for x in xs {
        if x.done() {
            break;
        }
        if x.empty() {
            assert!(x.ok());
            return;
        }
    }
}

// What a test asks for on a bus, the bus's None handed on: needs said
// what was missing.
fn bus_for(dir: &Path) -> Option<(PrivateBus, Context)> {
    let bus = PrivateBus::start()?;
    Some((bus, context(dir)))
}

#[test]
#[ignore = "run by the test above, in a process of its own"]
fn ignored_child() {
    if std::env::var_os("CHILD").is_none() {
        return;
    }
}

fn helper() {
    let Some(x) = find() else {
        return;
    };
}

#[test]
fn a_nested_helper() {
    fn inner() {
        if missing() {
            return;
        }
    }
    inner();
}
EOF2
  cat >"$SCRATCH/src/main.rs" <<'EOF2'
fn main() {
    if std::env::args().count() == 1 {
        return;
    }
}

#[cfg(test)]
mod tests {
    fn bus() -> Option<u32> {
        let Some(x) = find() else {
            return None;
        };
        Some(x)
    }
}
EOF2
  run "$LINT" "$SCRATCH/tests/bus.rs" "$SCRATCH/src/main.rs"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# cargo never runs a test #[ignore]d, nor does CI: one with no reason says
# neither why nor how it is run (launch.rs's timing test said it only in a
# comment above).
@test "ignored: an #[ignore] with no reason is found; one with a reason passes" {
  mkdir -p "$SCRATCH/tests"
  cat >"$SCRATCH/tests/launch.rs" <<'EOF2'
#[test]
#[ignore]
fn timing() {}

#[test]
#[ignore = "measures this computer; run with --ignored"]
fn measured() {}

#[test]
    #[ignore ]
fn indented() {}

// #[ignore]
#[test]
fn runs() {}
EOF2
  run "$LINT" "$SCRATCH/tests/launch.rs"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ ${lines[0]} == "$SCRATCH/tests/launch.rs:2: ignored: "* ]]
  [[ ${lines[1]} == "$SCRATCH/tests/launch.rs:10: ignored: "* ]]
}

@test "logout: ending every session of the account is found, in whatever language it is asked" {
  sh=$(sample bad.sh <<'EOF2'
#!/bin/bash
loginctl terminate-user "$(id -un)"
case $1 in
  *) loginctl kill-user "$USER" ;;
esac
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager TerminateUser u 1000
EOF2
  )
  qml=$(sample Bad.qml <<'EOF2'
import Quickshell.Io
Process { command: ["loginctl", "kill-user", "person"] }
EOF2
  )
  rs=$(sample bad.rs <<'EOF2'
fn end(proxy: &ManagerProxy) { proxy.terminate_user(1000).unwrap(); }
EOF2
  )
  unit=$(sample bad.service <<'EOF2'
[Service]
ExecStart=/usr/bin/loginctl terminate-user %u
EOF2
  )
  run "$LINT" "$sh" "$qml" "$rs" "$unit"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 6 ]
  [[ $output == *"bad.sh:4: logout"* ]]
  [[ $output == *"bad.rs:1: logout"* ]]
  [[ $output == *"bad.service:2: logout"* ]]
}

@test "logout: one session ended, comments, and logind's KillUserProcesses pass" {
  sh=$(sample good.sh <<'EOF2'
#!/bin/bash
# Never loginctl terminate-user: it ends every session.
loginctl terminate-session "$session" # not kill-user
EOF2
  )
  rs=$(sample good.rs <<'EOF2'
// Not proxy.terminate_user(): every session would go.
/* TerminateUser, nor
 * KillUser */
fn end(proxy: &ManagerProxy, id: &str) { proxy.terminate_session(id).unwrap(); }
EOF2
  )
  conf=$(sample logind.conf <<'EOF2'
[Login]
; KillUser is not this setting
KillUserProcesses=no
EOF2
  )
  run "$LINT" "$sh" "$rs" "$conf"
  [ "$status" -eq 0 ]
}

@test "logout: a seat's end, a name built or split, kill -1, and a line starting with * out of a comment are found" {
  sh=$(sample wide.sh <<'EOF2'
#!/bin/bash
loginctl "terminate-$what" "$USER"
loginctl terminate-seat seat0
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager 'Terminate''User' u 1000
kill -9 -1
kill -s KILL -1 2>/dev/null || true
kill -- -1
sh -c "kill -9 -1"
EOF2
  )
  rs=$(sample wide.rs <<'EOF2'
/*
 * A comment, closed.
 */
fn end(proxy: &ManagerProxy, ok: &mut bool) {
    *ok = proxy.terminate_user(1000).is_ok();
    let glob = "/usr/share/applications/*.desktop"; // a string's /* opens nothing
    proxy.kill_user(1000, "all", 9).unwrap();
    proxy.terminate_seat("seat0").unwrap();
    unsafe { libc::kill(-1, libc::SIGKILL) };
    kill(Pid::from_raw(-1), Signal::SIGKILL).unwrap();
}
EOF2
  )
  qml=$(sample Wide.qml <<'EOF2'
import Quickshell.Io
Process { command: ["kill", "-9", "-1"] }
Process { command: ["busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "TerminateSeat", "s", "seat0"] }
EOF2
  )
  run "$LINT" "$sh" "$rs" "$qml"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 14 ]
  [[ $output == *"wide.rs:5: logout"* ]]
  [[ $output == *"wide.rs:7: logout"* ]]
  [[ $output == *"wide.sh:5: logout: kill with -1"* ]]
}

@test "logout: kill -1 to one process, a process group, and calls in a comment over lines pass" {
  sh=$(sample narrow.sh <<'EOF2'
#!/bin/bash
kill -1 "$pid"
kill -0 "$pid" 2>/dev/null
kill -- -"$pgid"
EOF2
  )
  rs=$(sample narrow.rs <<'EOF2'
/* Never proxy.terminate_user(), nor
   libc::kill(-1, SIGKILL): every process
   of the account. */ fn end() {}
fn hup(pid: i32) { unsafe { libc::kill(pid, -1) }; }
EOF2
  )
  run "$LINT" "$sh" "$rs"
  [ "$status" -eq 0 ]
}
