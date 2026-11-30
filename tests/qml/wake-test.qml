import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// Wake, the shell's word that the wall clock moved: nova-sessiond's stamp in
// $XDG_RUNTIME_DIR/nova/clock, written whole and moved into place. What the
// file held before the shell started is not news; each new line is, once:
// a wake, a clock set, a new time zone; the same line written again is not;
// a file removed and made again is. No timer of Wake's own runs. Each step
// waits for its change heard and read, and for the read once more after
// it (WatchedFile's): then nothing more is read, and the count is final.
ShellRoot {
  id: test

  readonly property string stamp: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/clock"
  // Wake is made at its first use, once the stamp from before is there.
  property bool armed: false
  property int woken: 0
  property var steps: []

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Connections {
    target: test.armed ? Wake : null
    function onWoke() { test.woken++ }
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

  // The stamp's reads, and how many there had been as its read once more
  // (again) was asked: a WatchedFile reads once more after a load that
  // followed a change.
  property int loads: 0
  property int againAt: -1
  Connections {
    target: test.armed ? Wake.stamp : null
    function onLoaded() { test.loads++ }
    function onLoadFailed() { test.loads++ }
  }
  Connections {
    target: test.armed ? Wake.stamp.again : null
    function onTriggered() { test.againAt = test.loads }
  }

  // Every change heard has been read, the read once more after it too, and
  // none more is asked for.
  function quiet() {
    return Wake.stamp.heard === Wake.stamp.answered && !Wake.stamp.again.running && loads > againAt
  }

  // Writes <line> as nova-sessiond does, or removes the stamp for "".
  Process {
    id: writer
    property string line: ""
    property int heard: 0
    command: ["bash", "-c", '[[ -n $2 ]] || { rm -f "$1"; exit; }; mkdir -p "${1%/*}"; printf "%s\\n" "$2" >"$1.new" && mv -f "$1.new" "$1"', "stamp", test.stamp, line]
    onExited: test.next()
  }

  function write(line, then) {
    steps.unshift(() => when(() => Wake.stamp.heard > writer.heard && quiet(), "\"" + line + "\" heard and read", then))
    writer.heard = Wake.stamp.heard
    writer.line = line
    writer.running = true
  }

  function next() {
    const step = steps.shift()
    if (step) step()
  }

  // The first line written before Wake is made, which is at its first use.
  Process {
    id: before
    command: ["bash", "-c", 'mkdir -p "${1%/*}"; printf "%s\\n" "woke 1000" >"$1.new" && mv -f "$1.new" "$1"', "stamp", test.stamp]
    onExited: {
      test.armed = true
      test.when(() => Wake.read && test.quiet(), "the stamp read as Wake starts", test.begin)
    }
  }

  Component.onCompleted: Qt.callLater(() => before.running = true)

  function begin() {
    check("what the file held before the shell started is not news", woken, 0)
    write("set 2000", () => {
      check("a clock set is", woken, 1)
      write("set 2000", () => {
        check("the same line written again is not", woken, 1)
        write("zone 3000", () => {
          check("a new time zone is", woken, 2)
          write("", () => {
            check("the file removed is not", woken, 2)
            write("woke 4000", () => {
              check("made again, a wake is", woken, 3)
              finish()
            })
          })
        })
      })
    })
  }
}
