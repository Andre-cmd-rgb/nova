// platform: wayland
// scale: 1.5
import QtQuick
import QtTest
import Quickshell
import qs.Commons
import qs.Ui
import "plugins/settings" as Settings
import "lib"

// At a scale of 1.5 every edge of a section's frame, its rows and what they
// hold is on a whole pixel of the screen, whatever the heights of the words
// over it: on half a one it would be drawn over three, smeared. Its hairlines
// are all as wide as a border, and the two beside a row under the pointer go.
// A bar panel's card is on whole pixels too, and Settings' tiles at any width.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  FloatingWindow {
    id: window
    color: "black"
    Column {
      id: page
      width: 600
      Section {
        id: first
        title: "Screen"
        ListRow { label: "Resolution"; Dropdown { options: ["1920 × 1200"]; value: "1920 × 1200" } }
        ListRow { label: "Scale"; detail: "Looks like 1280 × 800"; ButtonGroup { options: ["100%", "125%", "150%"]; value: "150%" } }
        ListRow { id: link; label: "Colours"; clickable: true }
        ListRow { label: "Add"; detail: "Another one"; Button { text: "Choose…"; bordered: true } }
        footer: Text { text: "A note"; font.pixelSize: Style.font.caption; color: "white" }
      }
      Section {
        title: "Night Light"
        Toggle { label: "Night Light"; checked: true }
        ListRow { label: "Schedule"; ButtonGroup { options: ["Off", "Set Hours"]; value: "Off" } }
      }
      Settings.Tiles {
        width: 585
        Repeater {
          model: 8
          Settings.Tile { required property int index; name: "Look " + index; named: true; chosen: index === 1 }
        }
      }
    }
  }

  PanelWindow {
    id: strip
    anchors { top: true; left: true; right: true }
    implicitHeight: 28
    Item { id: spot; x: 301; width: 28; height: 28 }
  }

  PanelSurface {
    id: panel
    host: Item {
      property bool opened: false
      property QtObject bar: QtObject {
        readonly property int thickness: 28
        readonly property var popup: null
        readonly property var buttons: []
        function claimPopup(key, open) {}
      }
      function close() { opened = false }
    }
    widget: spot
    wantHeight: 101
  }

  function all(item) {
    return Array.from(item.children).filter(child => child.visible).reduce((found, child) => found.concat([child], all(child)), [])
  }
  function whole(px) { return Math.abs(px - Math.round(px)) < 0.02 }

  Component.onCompleted: waiter.when(() => window.visible && window.devicePixelRatio === 1.5 && cuts().length === 3, "the window is on a screen at 1.5", edges)

  function edges() {
    const round = item => item.width === item.height && item.radius === item.height / 2
    const drawn = all(page).filter(item => item.radius !== undefined && !round(item) && (item.border.width > 0 || item.color.a > 0))
    const off = []
    for (const item of drawn) {
      const at = item.mapToItem(null, 0, 0)
      const sides = [at.x, at.y, at.x + item.width, at.y + item.height].map(side => side * 1.5)
      if (!sides.every(whole)) off.push(sides.map(side => side.toFixed(2)).join(" "))
    }
    check(drawn.length >= 31, "all that has an edge is found: " + drawn.length)
    check(off.length === 0, "every edge is on a whole pixel" + (off.length ? ": " + off.join(", ") : ""))
    check(cuts().every(cut => whole(cut.height * 1.5)), "the hairlines are whole pixels: " + cuts()[0].height)
    panel.host.opened = true
    waiter.when(() => panel.visible && panel.devicePixelRatio === 1.5, "a panel opens", card)
  }

  function card() {
    const at = panel._cardAt
    const sides = [at.x, at.y, at.y + panel._cardHeight].map(side => side * 1.5)
    check(at.y > 28 && sides.every(whole), "a panel's card is on whole pixels: " + sides)
    panel.host.opened = false
    waiter.when(() => !panel.visible, "the panel closes", hover)
  }

  function hover() {
    input.mouseMove(link)
    waiter.when(() => link.lit && cuts().length === 1, "the hairlines beside a row under the pointer go", () => {
      check(true, "the hairlines beside a row under the pointer go")
      console.log("DONE")
      Qt.quit()
    })
  }

  // The first section's hairlines.
  function cuts() { return all(first).filter(item => item.start !== undefined) }
}
