import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/calendar" as Calendar

// An account's calendar says an edit (Store's edited, which starts the sync
// a moment later) once the edit is in its file, not as it is made: the file
// is written on a thread of its own, and a sync started before the write
// lands would read the file without it. Each edit said is checked against
// the file as it is then; two edits in one turn are both there by the last.
ShellRoot {
  id: test

  readonly property string folder: Quickshell.env("HOME") + "/.local/share/nova/calendar"
  // At each edit said, whether the file had each title then.
  property var said: []

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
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

  function hour(h) {
    return new Date(2026, 10, 30, h).getTime()
  }

  // Read afresh at each look (blockAllReads: blockLoading blocks only the
  // first, then answers with the read before).
  FileView {
    id: written
    path: test.folder + "/work.ics"
    blockAllReads: true
    printErrors: false
  }

  Process {
    id: prepare
    command: ["mkdir", "-p", test.folder]
    onExited: loader.active = true
  }

  Loader {
    id: loader
    active: false
    sourceComponent: Calendar.Store {
      calendar: ({ id: "work", kind: "caldav", file: "work.ics", readOnly: false, tasks: false })
      zone: "Europe/Rome"
      onEdited: {
        written.reload()
        const text = String(written.text())
        test.said = test.said.concat([["Planning", "Review", "Retro"].filter(title => text.indexOf("SUMMARY:" + title) >= 0)])
      }
    }
    onLoaded: test.when(() => item.loaded, "the calendar with no file yet is read as empty", test.begin)
  }

  Component.onCompleted: prepare.running = true

  function begin() {
    const store = loader.item
    check(store.addEvent({ title: "Planning", start: hour(9), end: hour(10) }) !== "", "an edit is made")
    check(said.length === 0, "  and not said as it is made: its file is still being written")
    when(() => said.length === 1, "it is said once it is written", () => {
      check(JSON.stringify(said[0]) === JSON.stringify(["Planning"]), "  with the file holding it")
      store.addEvent({ title: "Review", start: hour(11), end: hour(12) })
      store.addEvent({ title: "Retro", start: hour(14), end: hour(15) })
      when(() => said.length === 3, "two edits in one turn are each said", () => {
        check(JSON.stringify(said[2]) === JSON.stringify(["Planning", "Review", "Retro"]), "  the last with the file holding both")
        finish()
      })
    })
  }
}
