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

@test "runnable: the shared helper, a folder said so, a mode that runs nothing, and a program's own code pass" {
  mkdir -p "$SCRATCH/tests" "$SCRATCH/src"
  cat >"$SCRATCH/tests/stubs.rs" <<'EOF2'
fn stub(path: &Path) {
    runnable(path, "#!/bin/sh\n");
    fs::set_permissions(path, fs::Permissions::from_mode(0o644)).unwrap();
    // lint-patterns: runnable a folder, the runtime one, made private
    fs::set_permissions(&run, fs::Permissions::from_mode(0o700)).unwrap();
    fs::set_permissions(&run, fs::Permissions::from_mode(0o700)).unwrap(); // lint-patterns: runnable a folder
}
EOF2
  cat >"$SCRATCH/src/main.rs" <<'EOF2'
mod helpers;

fn private(runtime: &Path) {
    fs::set_permissions(runtime, fs::Permissions::from_mode(0o700)).unwrap();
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
  [[ $output == *"wide.sh:5: logout: -1 as the process to kill"* ]]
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

@test "logout: a string over lines, a char literal, a raw string, a regex and a CSS url hide no code" {
  # recheck135: a string over two lines that holds a /* opened a comment that
  # hid the code after it, and a quote in a char literal or a regex, or the
  # // of a URL out of a string, cut the line short.
  over=$(sample over.rs <<'EOF2'
const HELP: &str = "Usage: nova-x
  reads /usr/share/applications/*.desktop";
fn end(proxy: &ManagerProxy) {
    proxy.terminate_user(1000).unwrap();
}
EOF2
  )
  literal=$(sample literal.rs <<'EOF2'
fn end(proxy: &ManagerProxy) {
    let q = '"'; let u = "http://x"; proxy.terminate_user(1000).unwrap();
    let r = r"C:\"; let u = "http://x"; proxy.kill_user(1000, "all", 9).unwrap();
}
EOF2
  )
  qml=$(sample Regex.qml <<'EOF2'
import QtQuick
Item {
  property var e: /\/\// ; property var f: ["loginctl", "terminate-user"]
}
EOF2
  )
  css=$(sample url.css <<'EOF2'
b { background: url(http://x/y.png); content: "loginctl terminate-user"; }
EOF2
  )
  run "$LINT" "$over" "$literal" "$qml" "$css"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 5 ]
  [[ $output == *"over.rs:4: logout"* ]]
  [[ $output == *"literal.rs:2: logout"* ]]
  [[ $output == *"literal.rs:3: logout"* ]]
  [[ $output == *"Regex.qml:3: logout"* ]]
  [[ $output == *"url.css:1: logout"* ]]
}

@test "logout: a string or comment still open at the end of a file is a finding, as the code after it went unread" {
  open=$(sample open.rs <<'EOF2'
fn a() { let s = "never closed; }
fn end(proxy: &ManagerProxy) { proxy.terminate_user(1000).unwrap(); }
EOF2
  )
  comment=$(sample comment.js <<'EOF2'
/* never closed
function end() { run(["loginctl", "kill-user", user]) }
EOF2
  )
  run "$LINT" "$open" "$comment"
  [ "$status" -eq 1 ]
  [[ $output == *"open.rs:1: logout: a string opened here does not close"* ]]
  [[ $output == *"comment.js:1: logout: a comment opened here does not close"* ]]
}

@test "logout: words in a string, a nested comment, a regex and after a division are read as what they are" {
  rs=$(sample text.rs <<'EOF2'
const HELP: &str = "Usage: nova-x
  reads /usr/share/*.desktop";
// proxy.terminate_user() is never called
/* outer /* nested */ proxy.kill_user() */
fn f<'a>(s: &'a str) -> char { let _ = s; '\'' }
fn g() -> &'static str { r#"a "quote" and a // in it"# }
EOF2
  )
  qml=$(sample Text.qml <<'EOF2'
import QtQuick
Item {
  property string help: "a // in a string" // loginctl terminate-user, in a comment
  property var re: /["']/ // kill-user
  property real half: width / 2 // terminate-seat
}
EOF2
  )
  run "$LINT" "$rs" "$qml"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logout: kill -1 quoted or as Command's last argument, each of the user's sessions, a name put together, and pkill by user alone are found" {
  # recheck135's misses.
  sh=$(sample more.sh <<'EOF2'
#!/bin/bash
kill -9 "-1"
kill "-KILL" '-1' 2>/dev/null
loginctl terminate-session $(loginctl show-user "$UID" -p Sessions --value)
loginctl list-sessions --no-legend | awk '{print $1}' | xargs -r loginctl terminate-session
pkill -KILL -u "$USER"
killall -u "$(id -un)"
loginctl "kill-{user,seat}" "$USER"
EOF2
  )
  rs=$(sample more.rs <<'EOF2'
fn end(what: &str) {
    Command::new("kill").args(["-9", "-1"]).status().unwrap();
    let _ = Command::new("/usr/bin/kill")
        .args(["-s", "KILL", "--", "-1"])
        .status();
    Command::new("loginctl").arg(format!("terminate-{}", what)).status().unwrap();
}
EOF2
  )
  qml=$(sample More.qml <<'EOF2'
import Quickshell.Io
Process { command: ["loginctl", "terminate-" + kind, uid] }
Process { command: ["pkill", "-9", "-U", uid] }
Process { command: ["loginctl", `terminate-${kind}`, uid] }
EOF2
  )
  run "$LINT" "$sh" "$rs" "$qml"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 13 ]
  for line in 2 3 4 5 6 7 8; do [[ $output == *"more.sh:$line: logout"* ]]; done
  [[ $output == *"more.sh:6: logout: pkill or killall with a user and no name"* ]]
  for line in 2 3 6; do [[ $output == *"more.rs:$line: logout"* ]]; done
  for line in 2 3 4; do [[ $output == *"More.qml:$line: logout"* ]]; done
}

@test "logout: pkill by name, kill -1 to one process or a group, one session ended, and kill as a word pass" {
  sh=$(sample fine.sh <<'EOF2'
#!/bin/bash
pkill -TERM -u "$(id -u)" -x Hyprland || true
pkill -u "$USER" -- nova-x
killall -u "$USER" foot
kill -1 "$pid"
kill "-1" "$pid"
loginctl terminate-session "$session"
sessions=$(loginctl show-user "$uid" -p Sessions --value)
systemctl --user kill --kill-whom=all --signal=KILL nova-x.service
timeout --kill-after=1s 2s true
pkill -u "${USER}" -x nova-x
killall -u "${USER}" foot
pkill -TERM -U "${UID}" -f "nova-x --flag"
pkill -TERM -u $(id -u) -x Hyprland
EOF2
  )
  js=$(sample fine.js <<'EOF2'
function stop(user, name) {
  run(`pkill -u ${user} -x ${name}`);
  return kill(pid);
}
EOF2
  )
  rs=$(sample fine.rs <<'EOF2'
fn hup(pid: u32, pgid: i32, id: &str) {
    Command::new("kill").arg("-1").arg(pid.to_string()).status().unwrap();
    Command::new("kill").args(["-TERM", "--", &format!("-{pgid}")]).status().unwrap();
    proxy.terminate_session(id).unwrap();
}
EOF2
  )
  qml=$(sample Fine.qml <<'EOF2'
import Quickshell
Item {
  function stop() { Quickshell.execDetached(["kill", "-TERM", "--", "-" + lister.processId]) }
  property string signalName: "kill"
  property var other: ["a", "-1"]
}
EOF2
  )
  run "$LINT" "$sh" "$js" "$rs" "$qml"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logout: a 100 KB line of JavaScript is read in a few seconds" {
  # review142: each / read the whole line back for whether it starts a
  # regex, which took minutes on a minified file.
  {
    printf 'var kill = 1;'
    for ((i = 0; i < 3000; i++)); do printf 'x=a/b;x=(/a/);y=c/d;z=e/f;w=(g)/h;'; done
    echo
  } >"$SCRATCH/min.js"
  [ "$(wc -c <"$SCRATCH/min.js")" -gt 100000 ]
  run timeout 10 "$LINT" "$SCRATCH/min.js"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "logout: a division after a value reads on, and a string of QML or JavaScript open at its line's end is a finding" {
  # review142: a division read as a regex took a quote into it, and the
  # string it seemed to open went on over the lines below, where a /* in
  # a string hid the call after it.
  js=$(sample divide.js <<'EOF2'
function f(i, user) {
  var n = i++ / 2; var p = "a/b";
  var glob = "/usr/share/*.desktop";
  run(["loginctl", "terminate-user", user]);
  var e = "*/";
}
EOF2
  )
  qml=$(sample Divide.qml <<'EOF2'
import QtQuick
Item {
  property real r: parent.width
                   / 4 + "px/s"
  property string g: "/usr/share/*.desktop"
  function f() { Quickshell.execDetached(["loginctl", "kill-user", uid]) }
  property string h: "*/"
}
EOF2
  )
  # A string the lint still finds open, read wrong or not, is said, and
  # the line below is read.
  open=$(sample open.js <<'EOF2'
function f(user) {
  var p = "a/b;
  var glob = "/usr/share/*.desktop";
  run(["loginctl", "terminate-user", user]);
  var e = "*/";
}
EOF2
  )
  run "$LINT" "$js" "$qml" "$open"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 4 ]
  [[ $output == *"divide.js:4: logout: this ends every session"* ]]
  [[ $output == *"Divide.qml:6: logout: this ends every session"* ]]
  [[ $output == *"open.js:2: logout: a string opened here does not close on its line"* ]]
  [[ $output == *"open.js:4: logout: this ends every session"* ]]
}

@test "logout: a template literal, a line ending in a backslash and a Rust string go on over lines" {
  js=$(sample lines.js <<'EOF2'
const help = `kill-user
  is not run here`; // terminate-user
const s = "a \
  b"; // kill-user
EOF2
  )
  rs=$(sample lines.rs <<'EOF2'
const HELP: &str = "kill-user
  is not run here"; // terminate_user
EOF2
  )
  run "$LINT" "$js" "$rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 2 ]
  [[ $output == *"lines.js:1: logout: this ends every session"* ]]
  [[ $output == *"lines.rs:1: logout: this ends every session"* ]]
  [[ $output != *"does not close"* ]]
}

@test "logout: a char literal of more than one byte reads the same in any locale" {
  # review142: under LC_ALL=C gawk reads bytes, and \047é\047 is three: the
  # quote after it opened a string that hid the rest of the file.
  rs=$(sample bytes.rs <<'EOF2'
fn f(proxy: &ManagerProxy) {
    let q = ['é','"'];
    let g = "/usr/share/*.desktop";
    proxy.terminate_user(1000).unwrap();
    let e = "*/";
}
EOF2
  )
  for locale in C C.UTF-8; do
    LC_ALL=$locale run "$LINT" "$rs"
    [ "$status" -eq 1 ]
    [ "$output" = "$(grep ': logout: ' <<<"$output")" ]
    [ "$(wc -l <<<"$output")" -eq 1 ]
    [[ $output == *"bytes.rs:4: logout: this ends every session"* ]]
  done
}

@test "logout: kill -1 in an array after another \"kill\" on its line or the lines above is found" {
  # review142: the array was read from the first "kill" alone, a word
  # before it, so the one that runs went unread.
  qml=$(sample After.qml <<'EOF2'
import Quickshell
Item {
  property string signalName: "kill"
  function stop() { Quickshell.execDetached(["kill", "-9", "-1"]) }
  function run(a) { if (a === "kill") Quickshell.execDetached(["kill", "-9", "-1"]) }
}
EOF2
  )
  js=$(sample after.js <<'EOF2'
function run(action) {
  switch (action) {
  case "kill":
    execDetached(["kill", "-9", "-1"]);
    break;
  }
}
EOF2
  )
  rs=$(sample after.rs <<'EOF2'
fn run(action: &str) {
    match action {
        "kill" => {
            Command::new("kill").args(["-9", "-1"]).status().unwrap();
        }
        _ => {}
    }
    if action == "stop" { if signal == "kill" { Command::new("kill").args(["-9", "-1"]).status().unwrap(); } }
}
EOF2
  )
  run "$LINT" "$qml" "$js" "$rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 5 ]
  [[ $output == *"after.rs:8: logout: -1 as the process to kill"* ]]
  [[ $output == *"After.qml:4: logout: -1 as the process to kill"* ]]
  [[ $output == *"After.qml:5: logout: -1 as the process to kill"* ]]
  [[ $output == *"after.js:4: logout: -1 as the process to kill"* ]]
  [[ $output == *"after.rs:4: logout: -1 as the process to kill"* ]]
}

@test "logout: pkill and killall by user through Rust's Command are found" {
  rs=$(sample every.rs <<'EOF2'
fn every(user: &str) {
    Command::new("pkill").args(["-KILL", "-u", user]).status().unwrap();
    Command::new("killall").arg("-u").arg(user).status().unwrap();
    Command::new("pkill").args(["-u", user, "-x", "nova-x"]).status().unwrap();
}
EOF2
  )
  run "$LINT" "$rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 2 ]
  [[ $output == *"every.rs:2: logout: pkill or killall with a user and no name"* ]]
  [[ $output == *"every.rs:3: logout: pkill or killall with a user and no name"* ]]
}

@test "logout: -1 among kill's processes, not only last, a name that is every name, and kill(-1 as i32) are found" {
  sh=$(sample among.sh <<'EOF2'
#!/bin/bash
kill -9 -1 "$pid"
kill -KILL -1 $$
pkill -u "$USER" .
'kill' -9 -1
kill -1 -1
EOF2
  )
  rs=$(sample among.rs <<'EOF2'
fn f() {
    unsafe { libc::kill(-1 as i32, libc::SIGKILL) };
    let _ = nix::sys::signal::kill(nix::unistd::Pid::from_raw(-1), Signal::SIGKILL);
    let all = Pid::from_raw(-1);
}
EOF2
  )
  run "$LINT" "$sh" "$rs"
  [ "$status" -eq 1 ]
  [ "$(grep -c ': logout: ' <<<"$output")" -eq 8 ]
  for line in 2 3 4 5 6; do [[ $output == *"among.sh:$line: logout"* ]]; done
  for line in 2 3 4; do [[ $output == *"among.rs:$line: logout"* ]]; done
}
