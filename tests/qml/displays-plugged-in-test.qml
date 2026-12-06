import QtQuick
import Quickshell
import "plugins/settings"

// Settings → Displays' "When a monitor is plugged in", the laptop's own
// display's row alone: Use both or Monitor only, as `nova monitor list
// --json` says (both when it says nothing else), and a pick runs `nova-monitor
// plugged-in` with what it sets shown at once. In Monitor only the setting
// turns the laptop's display off and on, so its own switch is greyed.
ShellRoot {
  id: test

  property Item stage: Item { width: 700; height: 1200 }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  Component {
    id: page
    DisplaysView {}
  }

  // The L27h-4A and the laptop's panel, both on; <pluggedIn> as listed.
  function listing(pluggedIn) {
    const out = {
      displays: [
        { name: "DP-5", label: "Lenovo Group Limited L27h-4A", internal: false, enabled: true, focused: true, x: 0, y: 0, width: 2560, height: 1440,
          logicalWidth: 2560, logicalHeight: 1440, mirrorOf: "", saved: false, modes: [], scales: [1] },
        { name: "eDP-1", label: "Built-in Display", internal: true, enabled: true, focused: false, x: 2560, y: 0, width: 3840, height: 2400,
          logicalWidth: 1920, logicalHeight: 1200, mirrorOf: "", saved: false, modes: [], scales: [2] }
      ],
      pending: null
    }
    if (pluggedIn !== undefined) out.pluggedIn = pluggedIn
    return out
  }

  function rows(view, label) {
    return all(view, item => item.settingsRow === true && item.label === label && item.visible)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const asked = []
    const view = page.createObject(stage, { width: 600, listing: listing() })
    view.command.connect((argv, changes) => asked.push({ argv: argv, changes: changes }))

    const row = rows(view, "When a monitor is plugged in")
    same(row.length, 1, "one row, the laptop's display's alone")
    const choice = all(row[0], item => item.options !== undefined && item.value !== undefined && item.changed !== undefined)[0]
    same(choice.options.map(o => o.label), ["Use both", "Monitor only"], "Use both or Monitor only, nothing else")
    same(choice.value, "both", "with nothing listed, Use both")
    const switches = () => rows(view, "Use this display").map(t => t.enabled)
    same(switches(), [true, true], "in Use both, each display's own switch works")

    choice.changed("both")
    same(asked.length, 0, "the choice already made asks nothing")
    choice.changed("monitor-only")
    same(asked, [{ argv: ["nova-monitor", "plugged-in", "monitor-only"], changes: { pluggedIn: "monitor-only" } }],
      "Monitor only runs nova monitor plugged-in, and shows at once")

    view.listing = listing("monitor-only")
    same(choice.value, "monitor-only", "Monitor only, as listed")
    same(switches(), [true, false], "and the laptop's display's own switch is greyed: the setting turns it off and on")
    view.listing = listing("sideways")
    same(choice.value, "both", "anything else listed is Use both")

    console.log("DONE")
    Qt.quit()
  }
}
