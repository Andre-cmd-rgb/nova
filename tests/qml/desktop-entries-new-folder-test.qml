// quickshell: desktop-entry-watch.patch
import QtQuick
import Quickshell
import Quickshell.Io

// Quickshell's watch on a folder of desktop entries that is not there as it
// starts, as Flatpak's are until the first Flatpak install: Quickshell 0.3.2
// left such a folder unwatched until it was started again, and an app
// installed into it was listed only at a reading of the entries for another
// change. Nova's Quickshell watches the folder's nearest parent that is
// there, until the folder comes, and the folder after
// (packaging/quickshell/desktop-entry-watch.patch). Here the folder is the
// home's, ~/.local/share/applications, in a home without ~/.local. Checked:
//
//   - a file renamed into the home, the folder's nearest parent then, is no
//     reading of the entries;
//   - the folder, made with an entry in it, is read;
//   - an entry written in it later is read: the folder is watched.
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
  Component.onCompleted: Qt.callLater(start)

  // DesktopEntries is first asked for with no ~/.local in the home.
  function start() {
    DesktopEntries.applicationsChanged.connect(scanned)
    when(() => scans > 0, 10, "Quickshell reads the entries as it starts", made)
  }

  function made() {
    expect("nova-new")
    shell('for i in 1 2 3; do printf x >"$HOME/state.new" && mv "$HOME/state.new" "$HOME/state"; sleep 0.2; done\n'
      + 'mkdir -p "$1" && ' + entry("New") + ' >"$1/nova-new.desktop"', () => {
      when(() => scansBefore >= 0, 10, "the folder, made with an entry in it, is read", () => {
        check(true, "the folder, made with an entry in it, is read")
        check(scansBefore === 0, "a file renamed into the home, the folder's nearest parent, is no reading of the entries ("
          + scansBefore + ")")
        later()
      })
    })
  }

  function later() {
    shell(entry("Later") + ' >"$1/nova-later.desktop"', () => {
      when(() => DesktopEntries.byId("nova-later") !== null, 10, "an entry written in the new folder later is read", () => {
        check(true, "an entry written in the new folder later is read")
        finish()
      })
    })
  }
}
