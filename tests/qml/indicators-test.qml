// stub: bin/nova-battery-limit nova-battery-limit
import QtQuick
import Quickshell
import "lib"
import "plugins/bar/widgets"
import qs.Commons

// The four switches beside the clock, on a fake bar whose services are plain
// objects: a click turns one on and lights it, another turns it off, and one
// changed from elsewhere (a key, the terminal) lights too. Those that are on
// stand together by the clock.
ShellRoot {
  id: test

  property QtObject recorder: QtObject {
    property bool found: false
    function hold(copy) {}
    function release(copy) {}
  }
  property QtObject nightLight: QtObject {
    property bool enabled: false
    function setNightlight(on) { enabled = on }
  }
  property QtObject notifications: QtObject {
    property bool doNotDisturb: false
    function setDoNotDisturb(on) { doNotDisturb = on }
  }
  property QtObject idle: QtObject { property bool caffeine: false }
  readonly property var services: ({
    "nova.indicators": recorder, "nova.nightlight": nightLight, "nova.notifications": notifications, "nova.idle": idle
  })

  property FakeBar fakeBar: FakeBar {
    services: test.services
    property bool pointed: false
    function peeks(widget) { return pointed }
  }

  property Item widget: Indicators {
    bar: test.fakeBar
    width: implicitWidth
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function light(name) {
    return widget.children.find(child => child.name === name)
  }

  // The lit ones, from the left; and those that can be seen or clicked.
  function lit() {
    return widget.children.filter(child => child.on === true).sort((a, b) => b.behind - a.behind).map(child => child.name)
  }

  function there() {
    return widget.children.filter(child => child.pressable === true).length
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const slot = widget.slot
    same([lit(), there(), widget.implicitWidth, widget.leastWidth], [[], 0, 4 * slot, 0], "all off: nothing to see, and only their room kept")
    fakeBar.pointed = true
    same([lit(), there()], [[], 4], "the pointer on the bar's centre shows them")
    light("Caffeine").click(Qt.LeftButton)
    light("Night light").click(Qt.LeftButton)
    light("Do not disturb").click(Qt.LeftButton)
    light("Screen recording").click(Qt.LeftButton)
    same([fakeBar.ran, nightLight.enabled, notifications.doNotDisturb], [["nova-caffeine toggle", "nova-capture-screenrecording"], true, true],
      "a click turns each on")
    notifications.setDoNotDisturb(false)
    idle.caffeine = true
    recorder.found = true
    fakeBar.pointed = false
    same([lit(), there(), widget.leastWidth], [["Screen recording", "Night light", "Caffeine"], 3, 3 * slot], "those that are on stay lit, and keep their room")
    same([light("Caffeine").behind, light("Night light").behind, light("Screen recording").behind, light("Do not disturb").behind], [0, 1, 2, 3],
      "side by side by the clock")
    same(light("Caffeine").Accessible.checked, true, "and say so to a screen reader")
    Charge.device = null
    const desk = light("Caffeine").tip
    Charge.device = { isPresent: true }
    same([desk, light("Caffeine").tip], ["Caffeine on: the screen stays on", "Caffeine on: the screen stays on, and a closed lid locks it"],
      "Caffeine says what a laptop's closed lid does")
    same(widget.vital, true, "a recording's light is one of the last to go from a bar with no room")
    light("Night light").click(Qt.LeftButton)
    light("Screen recording").click(Qt.LeftButton)
    same([nightLight.enabled, fakeBar.ran[2]], [false, "nova-capture-screenrecording"], "a click on a lit one turns it off")
    finish()
  }
}
