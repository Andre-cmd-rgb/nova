// platform: wayland
import QtQuick
import Quickshell
import "lib"
import "plugins/panels/network"

// The network panel, the real Panel.qml on a fake bar, opened and driven by
// its keys and by a click. There is no system bus under the test, so
// Quickshell.Networking reports no NetworkManager and no devices: the panel
// is in the state of a computer with no network service, which is the one
// whose header it has to get right, with nothing under it to act on.
ShellRoot {
  id: test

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
    property var buttons: []
    property var ran: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
    }
    function listButton(button, on) {}
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) { ran = ran.concat([command]) }
  }

  property Panel panel: Panel { bar: test.fakeBar }

  Waiter { id: waiter }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The panel's PanelSurface, made at login and kept (Ui/Panel.qml).
  function surface() {
    return panel.surfaceItem
  }

  // The first Item under <item>, the surface's content included, for which
  // <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  function header() {
    return find(surface(), item => item.title !== undefined && item.note !== undefined)
  }

  // The MouseArea of the row that says <text>.
  function rowArea(text) {
    const words = find(surface(), item => item.text === text)
    for (let row = words; row; row = row.parent) {
      const area = find(row, item => item.hoverEnabled !== undefined && typeof item.clicked === "function")
      if (area) return area
    }
    return null
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("closed at first", panel.opened, false)

    // The card is made at login and kept (Ui/CardLoader.qml's <kept>), once
    // the widget is up: Quickshell readies its loader a turn after the
    // widget is made, as in the bar it is long before a click.
    waiter.when(() => surface() !== null, "the card is made before the panel opens", () => {
      check("the card is made before the panel opens", surface().visible, false)
      panel.open()
      opened()
    })
  }

  function opened() {
    const card = surface()
    check("opened: the surface is up", card.open, true)
    check("opened: the bar knows it is the panel open", fakeBar.popup === panel, true)
    check("the header's title with no NetworkManager", header()?.title, "Network")
    check("the header's note with no NetworkManager", header()?.note, "Not connected")

    const keys = card.keys
    keys.stepped(0, 1)
    keys.stepped(0, -1)
    keys.stepped(1, 0)
    keys.stepped(-1, 0)
    keys.stepped(0, 1)
    check("the cursor's moves leave the panel open", panel.opened, true)
    keys.struck("r")
    keys.struck("w")
    keys.struck("R")
    keys.struck("q")
    check("r, w and other letters leave the panel open and run nothing", [panel.opened, fakeBar.ran], [true, []])

    keys.activated(Qt.Key_Return)
    check("Return with nothing under the cursor leaves the panel open and runs nothing", [panel.opened, fakeBar.ran], [true, []])
    check("no row leads to Settings", rowArea("Wi-Fi Settings"), null)
    check("no scanning heading", find(surface(), item => item.text === "SCANNING WI-FI…"), null)

    // A network that leaves range while it is being joined or left: nothing
    // will ever say it arrived, so the action ends then, and no row waits
    // out the 30 seconds, as on Settings' Wi-Fi page.
    panel.doing = { ssid: "Cafe", verb: "connect" }
    panel.syncRows()
    check("an action on a network gone from range ends there", [panel.busy, panel.doing], [false, null])

    card.close()
    check("the surface's own close closes the panel", panel.opened, false)
    check("closed: the bar's open panel is given back", fakeBar.popup, null)

    console.log("DONE")
    Qt.quit()
  }
}
