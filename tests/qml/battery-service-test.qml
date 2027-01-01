// stub: bin/nova-power-profile record
// stub: bin/nova-battery-low record
// stub: bin/nova-battery-critical record
// stub: bin/nova-battery record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/services/battery" as Battery

// The battery service with the charge set by hand, as UPower cannot be faked:
// one warning each time it runs low, sleep before it is empty, a reading as
// the charge moves, and no clock of its own.
ShellRoot {
  id: test

  Battery.Service { id: battery }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function count(line) {
    callsFile.reload()
    return callsFile.text().split("\n").filter(each => each === line).length
  }

  readonly property string soon: "nova-battery-critical soon 1"
  readonly property string now: "nova-battery-critical now"
  readonly property string low: "nova-battery-low 9"
  readonly property string reading: "nova-battery sample"

  // What to do, what must be counted within five seconds, and for how long
  // it must stay so.
  readonly property var steps: [
    ["as it starts, the power mode is put back once, and nothing else done", () => {},
      () => count("nova-power-profile restore") === 1 && count(reading) === 0 && count(soon) === 0, 300],
    ["no clock runs", () => {},
      () => !battery.data.some(child => child.interval !== undefined && child.running), 0],
    ["low: one warning", () => { battery.grace = 400; battery.percent = 9; battery.low = true },
      () => count(low) === 1, 0],
    ["low again after a charge: one more", () => { battery.low = false; battery.low = true },
      () => count(low) === 2, 300],
    ["a charge that moved: one reading", () => { battery.energy = 20; battery.energy = 19.9 },
      () => count(reading) === 1, 300],
    ["a minute later: another", () => { battery.sampled -= 60000; battery.energy = 19.8 },
      () => count(reading) === 2, 300],
    ["the charger in: at once", () => battery.charging = 1,
      () => count(reading) === 3, 300],
    ["nearly empty: the notice first", () => { battery.draining = true; battery.percent = 3 },
      () => count(soon) === 1 && count(now) === 0, 0],
    ["the charger in within the wait: nothing more", () => battery.draining = false,
      () => count(now) === 0, 700],
    ["on battery again: the notice, then sleep, once", () => battery.draining = true,
      () => count(soon) === 2 && count(now) === 1, 700],
    ["woken, still nearly empty: both again", () => Wake.woke(),
      () => count(soon) === 3 && count(now) === 2, 700],
  ]
  property int step: -1
  property real began: 0
  property real held: 0

  Timer {
    interval: 50
    repeat: true
    running: true
    onTriggered: {
      const [what, , done, still] = test.steps[test.step] || ["", null, () => true, 0]
      if (!done()) {
        test.held = 0
        if (Date.now() - test.began < 5000) return
        console.log("FAIL " + what)
      } else {
        if (test.held === 0) test.held = Date.now()
        if (Date.now() - test.held < still) return
        if (what) console.log("ok   " + what)
      }
      test.step++
      test.began = Date.now()
      test.held = 0
      if (test.step < test.steps.length) return test.steps[test.step][1]()
      running = false
      console.log("DONE")
      Qt.quit()
    }
  }
}
