// stub: bin/nova-power power-readout
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings

// Settings' readout of the power governor: on a computer it never runs on
// (governed false, any but the P1) read once and hidden, not every two
// seconds for nothing; where it runs, read again and again, and shown.
ShellRoot {
  id: test
  readonly property string home: Quickshell.env("HOME")
  property var readout: null

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The calls noted so far, a line each, handed to <then>: read by a
  // process, as the stub writes them from another.
  function calls(then) {
    callsReader.then = then
    callsReader.running = true
  }

  Process {
    id: callsReader
    property var then: null
    command: ["sh", "-c", "cat \"$HOME/stub-calls\" 2>/dev/null"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: callsReader.then(text.split("\n").filter(line => line.startsWith("nova-power")))
    }
  }

  Item { id: stage; width: 600 }

  Component {
    id: made
    Settings.PowerReadout { width: 600 }
  }

  Component.onCompleted: Qt.callLater(function () {
    readout = made.createObject(stage)
    ungoverned.start()
  })

  // Two of its two-second turns: one read, and no more.
  Timer {
    id: ungoverned
    interval: 4500
    onTriggered: test.calls(function (seen) {
      test.check("no governor here: read once", seen, ["nova-power status --json"])
      test.check("and hidden", test.readout.visible, false)
      test.readout.destroy()
      writer.running = true
    })
  }

  Process {
    id: writer
    command: ["sh", "-c", "printf '%s\\n' '{\"source\":\"ac\",\"governed\":true,\"governor\":{\"tier\":null,\"busy\":3,\"temp\":50,\"fans\":\"ec\",\"watts\":9}}' >\"$HOME/readout\"; : >\"$HOME/stub-calls\""]
    onExited: {
      test.readout = made.createObject(stage)
      governed.start()
    }
  }

  // Past its first turn: read as it opened, and again.
  Timer {
    id: governed
    interval: 2800
    onTriggered: test.calls(function (seen) {
      test.check("the governor's machine: read on its clock", seen.length >= 2, true)
      test.check("and shown", test.readout.visible, true)
      console.log("DONE")
      Qt.quit()
    })
  }
}
