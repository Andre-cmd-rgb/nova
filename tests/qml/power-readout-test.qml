// stub: bin/nova-power power-readout
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings

// Settings' readout of the power governor: on a computer it never runs on
// (governed false, any but the P1) read once and hidden, not every two
// seconds for nothing; where it runs, read again and again, and shown. Each
// step waits for what it checks: the first answer, which stops the clock
// that would read it again, then a second read.
ShellRoot {
  id: test
  readonly property string home: Quickshell.env("HOME")
  property var readout: null

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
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
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  // The calls noted so far, a line each.
  function calls() {
    callsFile.reload()
    return String(callsFile.text()).split("\n").filter(line => line.startsWith("nova-power"))
  }

  FileView {
    id: callsFile
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  Item { id: stage; width: 600 }

  Component {
    id: made
    Settings.PowerReadout { width: 600 }
  }

  Component.onCompleted: Qt.callLater(function () {
    readout = made.createObject(stage)
    when(() => readout.info.governed === false, "no governor here: read", () => {
      check("no governor here: read once", calls(), ["nova-power status --json"])
      check("  and not read again: its clock stops", readout.clock.running, false)
      check("and hidden", readout.visible, false)
      readout.destroy()
      writer.running = true
    })
  })

  Process {
    id: writer
    command: ["sh", "-c", "printf '%s\\n' '{\"source\":\"ac\",\"governed\":true,\"governor\":{\"tier\":null,\"busy\":3,\"temp\":50,\"fans\":\"ec\",\"watts\":9}}' >\"$HOME/readout\"; : >\"$HOME/stub-calls\""]
    onExited: {
      test.readout = made.createObject(stage)
      // Read as it opened, and again on its clock, two seconds on.
      test.when(() => test.calls().length >= 2, "the governor's machine: read on its clock", () => {
        test.check("the governor's machine: read on its clock", test.readout.clock.running, true)
        test.check("and shown", test.readout.visible, true)
        test.finish()
      })
    }
  }
}
