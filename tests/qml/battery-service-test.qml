// stub: bin/nova-power-profile record
// stub: bin/nova-battery-low record
// stub: bin/nova-battery-critical nova-battery-critical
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

  // From here on the computer refuses to sleep.
  Process { id: refuse; command: ["touch", Quickshell.env("HOME") + "/refuses"] }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function count(line) {
    callsFile.reload()
    return callsFile.text().split("\n").filter(each => each === line).length
  }

  // One as the shell starts on a battery nearly empty already.
  Loader {
    id: late
    active: false
    sourceComponent: Battery.Service {
      draining: true
      percent: 3
      grace: 60000
    }
  }

  // Each notice is given the id of the one before, 7 from the stand-in.
  function calls(what) {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line.startsWith("nova-battery-critical " + what))
  }

  readonly property string low: "nova-battery-low 9"
  readonly property string reading: "nova-battery sample"

  // What to do, what must be counted within five seconds, and for how long
  // it must stay so.
  readonly property var steps: [
    ["as it starts, the power mode is put back once, and nothing else done", () => {},
      () => count("nova-power-profile restore") === 1 && count(reading) === 0 && calls("soon").length === 0, 300],
    ["no clock runs", () => {},
      () => !battery.data.some(child => child.interval !== undefined && child.running), 0],
    ["at 2% the notice is shorter than UPower's wait of 20 seconds", () => battery.percent = 2,
      () => battery.grace === 10000, 0],
    ["low: one warning", () => { battery.percent = 9; battery.low = true },
      () => count(low) === 1, 0],
    ["low again after a charge: one more", () => { battery.low = false; battery.low = true },
      () => count(low) === 2, 300],
    ["a charge that moved: one reading", () => { battery.energy = 20; battery.energy = 19.9 },
      () => count(reading) === 1, 300],
    ["a minute later: another", () => { battery.sampled -= 60000; battery.energy = 19.8 },
      () => count(reading) === 2, 300],
    ["the charger in: at once", () => battery.charging = 1,
      () => count(reading) === 3, 300],
    ["nearly empty: the notice first, of half a minute", () => { battery.percent = 3; battery.draining = true },
      () => calls("soon 30 0").length === 1 && calls("now").length === 0, 300],
    ["emptier within the wait: a shorter one, and a notice that says so", () => battery.percent = 2,
      () => calls("soon 10 7").length === 1 && calls("now").length === 0, 300],
    ["the charger in within the wait: the notice goes, and nothing more comes", () => { battery.draining = false; battery.grace = 400 },
      () => calls("over 7").length === 1 && calls("now").length === 0, 700],
    ["on battery again: the notice, then sleep", () => battery.draining = true,
      () => calls("soon 1 0").length === 1 && calls("now 7").length === 1, 0],
    ["still awake after it: once more, without another notice", () => {},
      () => calls("now").length >= 3 && calls("soon 1 0").length === 1, 0],
    ["woken, still nearly empty: the notice again, in place of the last", () => Wake.woke(),
      () => calls("soon 1 7").length === 1, 0],
    ["refused: not asked again and again", () => refuse.running = true,
      () => !refuse.running && calls("refused").length === 1, 1000],
    ["the charger in: all of it ends", () => battery.draining = false,
      () => calls("over 7").length === 2, 0],
    ["the shell started on a battery nearly empty: the notice at once", () => late.active = true,
      () => calls("soon 60").length === 1, 300],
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
      const good = done()
      if (!good) test.held = 0
      else if (test.held === 0) test.held = Date.now()
      if (!good && Date.now() - test.began < 5000) return
      if (good && Date.now() - test.held < still) return
      if (what) console.log((good ? "ok   " : "FAIL ") + what)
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
