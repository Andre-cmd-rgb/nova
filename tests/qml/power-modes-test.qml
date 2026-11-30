// stub: bin/nova-power-profile power-modes
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// The power modes on offer and the one in use (Commons/PowerModes.qml), read
// once for the bar's battery panel, Battery Life and Settings: never while
// none holds it; at the first hold, once; asked again while a read runs, once
// more after it; on battery an answer of none keeps what is shown, and off it
// there are none. A mode chosen shows at once, and an answer read before it
// was set does not take it back; asked for three while the first is set, the
// last is set after it, then read. nova-power-profile is a stub, slowed down
// where the test needs a call still running.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.same(false, true, what)
        test.finish()
      }
    }
  }

  // <then> after <ms>, time enough for a call that should not come.
  function later(ms, then) {
    pause.then = then
    pause.interval = ms
    pause.start()
  }

  Timer {
    id: pause
    property var then: null
    onTriggered: then()
  }

  FileView {
    id: callsFile
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  function calls() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line !== "")
  }

  // A file of the test's, written whole; then <then>.
  Process {
    id: writer
    property var then: null
    onExited: then()
  }

  function write(path, text, then) {
    writer.command = ["sh", "-c", "printf '%s' \"$1\" >\"$2\"", "sh", text, path]
    writer.then = then
    writer.running = true
  }

  readonly property string list: "nova-power-profile list --active-state"

  Component.onCompleted: Qt.callLater(unheld)

  function unheld() {
    PowerModes.refresh()
    later(500, () => {
      same(calls(), [], "held by none: no read")
      write(Quickshell.env("NOVA_POWER_SOURCE"), "battery\n", () => when(() => PowerSource.battery, held, "on battery"))
    })
  }

  function held() {
    PowerModes.hold(test)
    when(() => PowerModes.known && PowerModes.names.length === 3, () => {
      same(calls(), [list], "the first hold reads once")
      same([PowerModes.names, PowerModes.active], [["power-saver", "balanced", "performance"], "balanced"], "the modes, in their order, and the one in use")
      same([PowerModes.name("power-saver"), PowerModes.icon("balanced")], ["Power Saver", "󰊚"], "each named by PowerMode.js")
      PowerModes.hold(test)
      later(300, () => {
        same(calls(), [list], "a second hold reads nothing more")
        write(home + "/power-modes-delay", "0.4", askedTwice)
      })
    }, "the first read")
  }

  function askedTwice() {
    PowerModes.refresh()
    PowerModes.refresh()
    PowerModes.refresh()
    when(() => calls().length === 3, () => later(900, () => {
      same(calls().slice(1), [list, list], "asked three times while one reads: once more after it")
      write(home + "/power-modes", "", none)
    }), "the reads")
  }

  function none() {
    PowerModes.refresh()
    when(() => calls().length === 4, () => later(600, () => {
      same([PowerModes.names, PowerModes.active], [["power-saver", "balanced", "performance"], "balanced"],
        "on battery, an answer of none keeps what is shown")
      write(home + "/power-modes", "power-saver\t0\nbalanced\t1\nperformance\t0\n", chosen)
    }), "the empty answer")
  }

  // A read under way as a mode is chosen answers what was in use before.
  function chosen() {
    PowerModes.refresh()
    later(100, () => {
      PowerModes.set("power-saver")
      same(PowerModes.active, "power-saver", "a mode chosen shows at once")
      later(500, () => {
        same(PowerModes.active, "power-saver", "  and the read from before it does not take it back")
        when(() => calls().filter(line => line === list).length === 6, () => later(300, () => {
          same(calls().slice(4), [list, "nova-power-profile set power-saver", list], "set once, then read")
          same(PowerModes.active, "power-saver", "  and read as set")
          three()
        }), "the read after the set")
      })
    })
  }

  function three() {
    const before = calls().length
    PowerModes.set("balanced")
    PowerModes.set("performance")
    PowerModes.set("power-saver")
    same(PowerModes.active, "power-saver", "three chosen: the last shows")
    when(() => calls().length === before + 3, () => later(900, () => {
      same(calls().slice(before), ["nova-power-profile set balanced", "nova-power-profile set power-saver", list],
        "  the first set, then the last, then read")
      write(home + "/power-modes-delay", "0", () => write(home + "/power-modes-list-delay", "0.8", slowRead))
    }), "the sets")
  }

  // Every mode shown in use, in turn.
  property var shown: []
  Connections {
    target: PowerModes
    function onActiveChanged() { test.shown = test.shown.concat([PowerModes.active]) }
  }

  // A read slower than a set: begun before it, it ends after the set is
  // done, and says the mode before it, which is not shown again.
  function slowRead() {
    PowerModes.refresh()
    later(100, () => {
      shown = []
      PowerModes.set("balanced")
      const before = calls().length
      when(() => calls().length >= before + 2, () => later(1800, () => {
        same(shown, ["balanced"], "a read begun before a set, ended after it, does not show the mode before it again")
        write(home + "/power-modes-gone", "", gone)
      }), "the set and the read after it")
    })
  }

  // power-profiles-daemon gone: the mode chosen is not set, and a read of
  // nothing after that failed set means there are none to show.
  function gone() {
    PowerModes.set("performance")
    const before = calls().length
    when(() => calls().length >= before + 1 && PowerModes.names.length === 0, () => {
      same([PowerModes.names, PowerModes.active], [[], ""], "a set that fails, then a read of none: no modes, none in use")
      write(home + "/power-modes-list-delay", "0", unplug)
    }, "the failed set and the read after it")
  }

  function unplug() {
    write(Quickshell.env("NOVA_POWER_SOURCE"), "ac\n", () => when(() => !PowerSource.battery, () => {
      same([PowerModes.names, PowerModes.active], [[], ""], "plugged in: none, at once")
      PowerModes.refresh()
      const before = calls().length
      when(() => calls().length === before + 1, () => later(300, () => {
        same([PowerModes.names, PowerModes.active], [[], ""], "  and none from a read plugged in")
        PowerModes.release(test)
        PowerModes.release(test)
        PowerModes.release(test)
        same(PowerModes.holds, 0, "let go by both, and once too often: held by none")
        const after = calls().length
        PowerModes.refresh()
        later(400, () => {
          same(calls().length, after, "held by none, asked: no read")
          finish()
        })
      }), "the read plugged in")
    }, "plugged in"))
  }
}
