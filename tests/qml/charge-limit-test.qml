import QtQuick
import Quickshell
import "plugins/settings/ChargeLimitModel.js" as Model

// The Battery page's charge limit, from `nova battery limit --json` objects
// as each maker's battery gives them, and the command its switch runs.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(a, b) { return JSON.stringify(a) === JSON.stringify(b) }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    var none = { kind: "none", limit: null, on: false, start: null, lowest: null, highest: null }
    var thinkpad = { kind: "threshold", limit: 100, on: false, start: null, lowest: 50, highest: 99 }
    var thinkpadOn = { kind: "threshold", limit: 80, on: true, start: 75, lowest: 50, highest: 99 }
    var dell = { kind: "threshold", limit: 100, on: false, start: null, lowest: 55, highest: 99 }
    var lg = { kind: "threshold", limit: 100, on: false, start: null, lowest: 80, highest: 80 }
    var lgOn = { kind: "threshold", limit: 80, on: true, start: null, lowest: 80, highest: 80 }
    var ideapad = { kind: "switch", limit: null, on: false, start: null, lowest: null, highest: null }
    var ideapadOn = { kind: "switch", limit: null, on: true, start: null, lowest: null, highest: null }

    check(!Model.shown(none) && !Model.shown(undefined) && !Model.shown({}), "nothing to set: no section (an HP's, a Surface's, a desktop's)")
    check(Model.shown(thinkpad) && Model.shown(lg) && Model.shown(ideapad), "a percentage or a switch: the section")

    check(same(Model.switchCommand(thinkpad), ["nova-battery-limit", "80"]), "a percentage turns on at 80")
    check(same(Model.switchCommand(dell), ["nova-battery-limit", "80"]) && same(Model.switchCommand(lg), ["nova-battery-limit", "80"]),
      "on a Dell and an LG too, where 80 is among what they take")
    check(Model.first({ kind: "threshold", lowest: 85, highest: 99 }) === 85 && Model.first({ kind: "threshold", lowest: 60, highest: 70 }) === 70,
      "elsewhere at the nearest the battery takes")
    check(same(Model.switchCommand(ideapad), ["nova-battery-limit", "on"]), "a switch turns on")
    check(same(Model.switchCommand(thinkpadOn), ["nova-battery-limit", "off"]) && same(Model.switchCommand(ideapadOn), ["nova-battery-limit", "off"]),
      "and either goes off")
    check(same(Model.switchChanges(thinkpad), { "battery.limit.on": true, "battery.limit.limit": 80 }), "turned on, the page shows the limit at once")
    check(same(Model.switchChanges(ideapad), { "battery.limit.on": true }) && same(Model.switchChanges(lgOn), { "battery.limit.on": false }),
      "a switch, or off, only the switch")

    check(Model.ranged(thinkpad) && Model.ranged(dell), "a range of limits: the slider")
    check(!Model.ranged(lg) && !Model.ranged(ideapad) && !Model.ranged(none), "80% only, or a switch: none")
    check(Model.notches(thinkpad) === 11 && Model.notches(dell) === 10, "a mark every 5 points from the lowest to 100")

    console.log("DONE")
    Qt.quit()
  }
}
