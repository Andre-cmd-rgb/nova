// stub: bin/nova-power-profile record
// stub: bin/nova-battery-low record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/services/battery" as Battery

// The power policy's side as the shell follows it (Commons/PowerSource.qml):
// with no word from nova-power it is UPower's, and with no UPower here that
// is plugged in; then the word in its file, as nova-power replaces it, a USB-C
// charger's battery policy included, and a word it does not know is none.
// The battery service puts the power mode back each time the side changes,
// and not for a word that leaves it where it was.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Battery.Service { id: battery }

  readonly property string file: Quickshell.env("NOVA_POWER_SOURCE")

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function restores() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line === "nova-power-profile restore").length
  }

  // Replaced by a rename, as nova-power writes it; "" removes it.
  Process { id: writer }
  function write(word) {
    writer.command = word === "" ? ["rm", "-f", test.file]
      : ["sh", "-c", "printf '%s\\n' \"$1\" >\"$2.tmp\" && mv -f \"$2.tmp\" \"$2\"", "sh", word, test.file]
    writer.running = true
  }

  // Each step: what to write, then the side and the restores since the start
  // it should come to within 3 s.
  readonly property var steps: [
    ["", false, 1, "no word, no UPower: plugged in, the mode put back once at the start"],
    ["battery", true, 2, "the battery's policy, a USB-C charger's say: the mode put back"],
    ["battery", true, 2, "  the same word again: nothing more"],
    ["ac", false, 3, "plugged in by the policy's word: put back again"],
    ["banana", false, 3, "a word it does not know is none, and UPower's holds"],
    ["battery", true, 4, "the battery's again"],
    ["", false, 5, "the file gone: UPower's again"],
  ]
  property int step: -1
  property int waited: 0

  function next() {
    step++
    waited = 0
    if (step >= steps.length) {
      console.log("DONE")
      Qt.quit()
      return
    }
    if (step > 0) write(steps[step][0])
  }

  Timer {
    interval: 100
    repeat: true
    running: true
    onTriggered: {
      if (test.step < 0) { test.next(); return }
      const [, side, count, what] = test.steps[test.step]
      const there = PowerSource.battery === side && test.restores() === count
      // A step that should change nothing waits its time out before it counts.
      const still = test.step > 0 && test.steps[test.step - 1][1] === side
      if ((there && !still) || ++test.waited >= 30) {
        test.check(there, what)
        test.next()
      }
    }
  }
}
