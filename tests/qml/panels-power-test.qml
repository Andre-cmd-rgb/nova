import QtQuick
import Quickshell
import "plugins/panels/power/Model.js" as Model

// The battery menu's rules: what the battery is doing, its figures, and the
// charge limit's row.
ShellRoot {
  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const battery = { isPresent: true, changeRate: 12 }
    check("what it is doing", [
      Model.flow(null, false, "", 0, false), Model.flow({ isPresent: false }, true, "", 0, false),
      Model.flow(battery, true, "", 0.5, false), Model.flow(battery, false, "charging", 0.5, false), Model.flow(battery, false, "full", 1, false),
      Model.flow(battery, false, "pending", 0.8, true), Model.flow(battery, false, "pending", 0.5, false),
      Model.flow({ isPresent: true, changeRate: 0.1 }, false, "charging", 0.8, true), Model.flow(battery, true, "pending", 0.8, true)],
      ["none", "none", "spending", "charging", "full", "held", "stopped", "held", "spending"])
    check("its icon, for none and up to full", [Model.icon("none", 1), Model.icon("spending", 0), Model.icon("spending", 1), Model.icon("full", 0.96) === Model.icon("charging", 1)],
      ["", "󰁺", "󰁹", true])

    // As nova-battery-info --shell prints them.
    const facts = Model.fields("percentage\t62%\nstate\tdischarging\nrate\t8.4W\nsize\t46.2Wh\ntime\t3h 52m\ncycles\t212\n")
    check("the figures on battery", Model.figures(facts, "spending", 0),
      [["Time left", "3h 52m"], ["Using", "8.4W"], ["Battery size", "46.2Wh"], ["Charge cycles", "212"]])
    check("plugged in, the time left is no time to full, nor its power a charge's", Model.figures(facts, "charging", 0).slice(0, 2),
      [["Time to full", "Not known yet"], ["Battery size", "46.2Wh"]])
    check("nor the other way", Model.figures(Object.assign({}, facts, { state: "charging" }), "spending", 0)[0], ["Time left", "Not known yet"])
    check("UPower's guess for a time not recorded, written the same", [13920, 3600, 2700, 20, 0, undefined].map(Model.span), ["3h 52m", "1h", "45m", "", "", ""])
    check("full, no time and no power; and no power where the battery does not say it",
      [Model.figures(facts, "full", 0).length, Model.figures(Object.assign({}, facts, { rate: "0W" }), "spending", 0).map(pair => pair[0])],
      [2, ["Time left", "Battery size", "Charge cycles"]])

    const limit = told => Model.limit(JSON.stringify(told))
    check("no limit to set", [Model.limit(""), limit(null), limit({ kind: "none" })], [null, null, null])
    check("a limit off, and on", [limit({ kind: "threshold", on: false, lowest: 50, highest: 100 }), limit({ kind: "threshold", on: true, limit: 75 }), limit({ kind: "switch", on: false })], [
      { on: false, label: "Stop charging at 80%", command: ["nova-battery-limit", "80"] },
      { on: true, label: "Stop charging at 75%", command: ["nova-battery-limit", "off"] },
      { on: false, label: "Stop charging before full", command: ["nova-battery-limit", "on"] }])

    console.log("DONE")
    Qt.quit()
  }
}
