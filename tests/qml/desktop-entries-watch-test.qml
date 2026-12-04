// quickshell: desktop-entry-watch.patch
import QtQuick
import Quickshell
import Quickshell.Io

// Quickshell's watch on the folders of desktop entries, with the folder in
// the home there as it starts. Quickshell 0.3.2 watched each folder's
// parents up to /, so that a file an app saved in the home, in ~/.local or
// in ~/.local/share (GTK's recently-used.xbel) had it read every entry
// again: 253 times in seven hours of a session. Nova's Quickshell watches
// the folders and those in them, and no parent of theirs
// (packaging/quickshell/desktop-entry-watch.patch). Checked:
//
//   - a file renamed into the home, ~/.local and ~/.local/share is no
//     reading of the entries;
//   - an entry written in a folder made in the folder of entries, and one in
//     a folder made in that, are read (0.3.2 watched one level down, and
//     only the folders there as it started).
//
// A new entry written after the changes is how the test knows Quickshell
// has seen them all: it reads one scan at a time, each after the last, so a
// reading for a change comes before the one that finds the entry.
ShellRoot {
  id: test

  readonly property string apps: Quickshell.env("HOME") + "/.local/share/applications"
  property int scans: 0
  property string awaited: ""
  property int scansBefore: -1

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // <then> once <ready> holds, looked at every 100 ms; <what> fails after
  // <seconds>.
  function when(ready, seconds, what, then) {
    waiter.ready = ready
    waiter.then = then
    waiter.what = what
    waiter.left = seconds * 10
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 100
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  Process {
    id: write
    property var then: null
    onExited: if (then) then()
  }

  function shell(script, then) {
    write.then = then
    write.command = ["bash", "-c", script, "bash", apps]
    write.running = true
  }

  function entry(name) {
    return 'printf "[Desktop Entry]\\nType=Application\\nName=' + name + '\\nExec=true\\n"'
  }

  // Each reading of the entries; the first that finds <awaited> notes how
  // many came before it.
  function scanned() {
    scans++
    if (awaited && scansBefore < 0 && DesktopEntries.byId(awaited)) scansBefore = scans - 1
  }

  function expect(id) {
    awaited = id
    scansBefore = -1
    scans = 0
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    shell('mkdir -p "$1" && ' + entry("First") + ' >"$1/nova-first.desktop"', start)
  }

  // DesktopEntries is first asked for here, with the folder there.
  function start() {
    DesktopEntries.applicationsChanged.connect(scanned)
    when(() => DesktopEntries.byId("nova-first") !== null, 10, "an entry there as Quickshell starts is read", outside)
  }

  function outside() {
    expect("nova-marker")
    shell('for dir in "$HOME" "$HOME/.local" "$HOME/.local/share"; do\n'
      + '  for i in 1 2 3; do printf x >"$dir/state.new" && mv "$dir/state.new" "$dir/state"; sleep 0.2; done\n'
      + 'done\n'
      + entry("Marker") + ' >"$1/nova-marker.desktop"', () => {
      when(() => scansBefore >= 0, 10, "an entry written after the changes is read", () => {
        check(scansBefore === 0, "a file renamed into the home, ~/.local and ~/.local/share is no reading of the entries ("
          + scansBefore + ")")
        below()
      })
    })
  }

  function below() {
    shell('mkdir "$1/sub" && ' + entry("Deep") + ' >"$1/sub/nova-deep.desktop"', () => {
      when(() => DesktopEntries.byId("sub-nova-deep") !== null, 10, "an entry in a folder made in the folder of entries is read", () => {
        check(true, "an entry in a folder made in the folder of entries is read")
        shell('mkdir "$1/sub/deeper" && ' + entry("Deeper") + ' >"$1/sub/deeper/nova-deeper.desktop"', () => {
          when(() => DesktopEntries.byId("sub-deeper-nova-deeper") !== null, 10,
            "an entry in a folder made in that one is read", () => {
              check(true, "an entry in a folder made in that one is read")
              finish()
            })
        })
      })
    })
  }
}
