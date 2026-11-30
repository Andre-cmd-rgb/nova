// platform: wayland
// stub: home/battery/bin/batterylife record
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// Battery Life's power modes, the shell's (Commons/PowerModes.qml), with two
// copies of the real BarWidget.qml, as on two screens, and the plugin's real
// Service.qml: none read while no panel of theirs is open, then once for both
// as one opens, on battery; a mode chosen on either shows on both at once, is
// set once, and read once after. Then the live draw, held by the entries that
// have it on and shown by them alone. A read of the modes starts only as
// something holds them, or asks while one does, there and then; a read
// asked during one is asked a turn after it ends: "none" is checked against
// the holds, "once" a turn after the reads are over.
// The service runs its helper beside its own file, so the test copies both
// files into the scratch home, next to a stub that only notes its calls.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property Item stage: Item {}
  property var service: null
  property var copies: []

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return id === "nova.batterylife" ? test.service : null }
    }
    function listButton(button, on) {}
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) {}
  }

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

  // Nothing reads or sets the modes, nor is about to.
  function quiet() {
    return !PowerModes.reader.running && !PowerModes.askedAgain && !PowerModes.setter.running && PowerModes.wanted === ""
  }

  // <then> a turn after <ready> holds and the modes are quiet: after a read
  // asked as the last one ended, which starts a turn on.
  function whenQuiet(ready, what, then) {
    when(() => ready() && quiet(), what, () => Qt.callLater(then))
  }

  // The power profile calls, a line each.
  function calls() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line.startsWith("nova-power-profile"))
  }

  FileView {
    id: callsFile
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  FileView {
    id: installedService
    path: Quickshell.env("TEST_PLUGINS") + "/batterylife/Service.qml"
    blockLoading: true
  }

  FileView {
    id: installedWidget
    path: Quickshell.env("TEST_PLUGINS") + "/batterylife/BarWidget.qml"
    blockLoading: true
  }

  FileView {
    id: serviceCopy
    path: test.home + "/battery/Service.qml"
    printErrors: false
    onSaved: widgetCopy.setText(installedWidget.text())
  }

  FileView {
    id: widgetCopy
    path: test.home + "/battery/BarWidget.qml"
    printErrors: false
    onSaved: test.begin()
  }

  Component.onCompleted: serviceCopy.setText(installedService.text())

  function begin() {
    const madeService = Qt.createComponent("file://" + home + "/battery/Service.qml")
    if (madeService.status !== Component.Ready) {
      check("the service loads", madeService.errorString(), "")
      return finish()
    }
    service = madeService.createObject(stage)
    Qt.callLater(() => {
      check("held by none, no read", [PowerModes.holds, PowerModes.reader.running, calls()], [0, false, []])
      addCopies()
    })
  }

  function addCopies() {
    const made = Qt.createComponent("file://" + home + "/battery/BarWidget.qml")
    if (made.status !== Component.Ready) {
      check("the widget loads", made.errorString(), "")
      return finish()
    }
    copies = [made.createObject(stage, { bar: fakeBar }), made.createObject(stage, { bar: fakeBar })]
    Qt.callLater(() => {
      check("on the bar, no panel open: no read", [PowerModes.holds, PowerModes.reader.running, calls()], [0, false, []])
      writer.running = true
    })
  }

  // On battery by the power policy's word, which the modes are for.
  Process {
    id: writer
    command: ["sh", "-c", "printf 'battery\\n' >\"$1\"", "sh", Quickshell.env("NOVA_POWER_SOURCE")]
    onExited: test.when(() => PowerSource.battery, "on battery", test.openOne)
  }

  function openOne() {
    copies[0].opened = true
    whenQuiet(() => copies.every(copy => copy.activeProfile === "balanced") && calls().length > 0, "both copies show the modes", readOnce)
  }

  function readOnce() {
    check("read once for both", calls(), ["nova-power-profile list --active-state"])
    check("the modes, on both", copies.map(copy => copy.profiles),
      [["power-saver", "balanced", "performance"], ["power-saver", "balanced", "performance"]])
    copies[1].setProfile("performance")
    check("a mode chosen on one shows on both at once", copies.map(copy => copy.activeProfile), ["performance", "performance"])
    whenQuiet(() => calls().length >= 3, "a mode chosen is set, and read after", chosen)
  }

  function chosen() {
    check("set once, and read once after", calls().slice(1), ["nova-power-profile set performance", "nova-power-profile list --active-state"])
    copies[0].opened = false
    check("its panel closed, the modes are held by none", PowerModes.holds, 0)
    live()
  }

  // The live draw (batterylife-live-test reads it): held by the entries with
  // live on, and shown by those alone. Nothing here is read; the reading is
  // given.
  function live() {
    check("live off: none holds the live draw", service.liveDraw.holds, 0)
    copies[0].settings = { live: true }
    check("live on, as nova bar set writes it with --json: held", service.liveDraw.holds, 1)
    copies[1].settings = { live: "true" }
    check("on a second, as a string: held by both", service.liveDraw.holds, 2)
    service.liveWatts = 12.5
    check("both show the reading", copies.map(copy => copy.liveWatts), [12.5, 12.5])
    copies[1].settings = { live: false }
    check("off on one: held by the other alone", service.liveDraw.holds, 1)
    check("and shown by it alone", copies.map(copy => copy.liveWatts), [12.5, 0])
    copies[0].settings = { live: true, indicator: false }
    check("an entry hidden lets go", service.liveDraw.holds, 0)
    finish()
  }
}
