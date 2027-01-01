// platform: wayland
// scale: 1.5
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "plugins/capture" as Capture
import "plugins/settings" as Settings
import "lib"

// At 150% and at 125% every edge of a section's frame, its rows and what they
// hold is on a whole pixel of the screen, whatever the heights of the words
// over it: on half a one it would be drawn over three, smeared. Its hairlines
// are all as wide as a border, and the two beside a row under the pointer go.
// A bar panel's card is on whole pixels too, as are a sheet's and a question's
// with what they hold, the capture's tools and Settings' tiles at any width.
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
    Sheet {
      id: sheet
      title: "Add a calendar"
      text: "From its address."
      TextField { width: parent.width; placeholderText: "Address" }
      TextField { width: parent.width; placeholderText: "Name"; padY: Style.spacing.xl }
      aside: Button { text: "Forget"; bordered: true }
      actions: [Button { text: "Cancel"; bordered: true }, Button { text: "Add"; primary: true }]
    }
    ConfirmDialog { id: dialog; anchors.fill: parent; question: "Delete it?" }
    Item {
      id: tools
      visible: false
      Capture.Tools {
        room: 600
        picker: ({ purpose: "record", can: { recording: false }, able: true, sound: true, microphone: false })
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
    return Array.from(item.children).filter(child => child.visible && child.opacity > 0).reduce((found, child) => found.concat([child], all(child)), [])
  }
  function whole(px) { return Math.abs(px - Math.round(px)) < 0.02 }

  property real scale: 1.5

  Component.onCompleted: start()
  function start() {
    waiter.when(() => window.visible && window.devicePixelRatio === scale && cuts().length === 3, "the window is on a screen at " + scale, edges)
  }

  Process {
    id: smaller
    command: ["swaymsg", "output HEADLESS-1 scale 1.25"]
    stdout: StdioCollector {}
    onExited: {
      test.scale = 1.25
      test.start()
    }
  }

  function drawn(item) {
    const round = item => item.width === item.height && item.radius === item.height / 2
    return all(item).filter(item => item.radius !== undefined && !round(item) && (item.border.width > 0 || item.color.a > 0))
  }
  // The sides of <items> that are between two pixels.
  function soft(items) {
    const off = []
    for (const item of items) {
      const at = item.mapToItem(null, 0, 0)
      const sides = [at.x, at.y, at.x + item.width, at.y + item.height].map(side => side * scale)
      if (!sides.every(whole)) off.push(sides.map(side => side.toFixed(2)).join(" "))
    }
    return off.join(", ")
  }

  function edges() {
    waiter.when(() => {
      const off = soft(drawn(page))
      if (off) throw new Error(off)
      return drawn(page).length >= 31
    }, "every edge is on a whole pixel", () => {
      check(true, "every edge is on a whole pixel")
      check(cuts().every(cut => whole(cut.height * scale)), "the hairlines are whole pixels: " + cuts()[0].height)
      panel.host.opened = true
      waiter.when(() => panel.visible && panel.devicePixelRatio === scale, "a panel opens", card)
    })
  }

  function card() {
    const at = panel._cardAt
    const sides = [at.x, at.y, at.y + panel._cardHeight].map(side => side * scale)
    check(at.y > 28 && sides.every(whole), "a panel's card is on whole pixels: " + sides)
    panel.host.opened = false
    waiter.when(() => !panel.visible, "the panel closes", over)
  }

  // A sheet, then a question, over the window, whose own edge is the
  // compositor's: what has round corners.
  function over() {
    const held = item => drawn(item).filter(item => item.radius > 0)
    const sharp = (item, least) => {
      const off = soft(held(item))
      if (off) throw new Error(off)
      return held(item).length >= least
    }
    sheet.opened = true
    waiter.when(() => sharp(sheet, 6), "a sheet, its fields and its buttons are on whole pixels", () => {
      sheet.opened = false
      dialog.asking = true
      waiter.when(() => sharp(dialog, 3), "and so are a question and its answers", () => {
        check(true, "a sheet and a question are on whole pixels, with what they hold")
        dialog.asking = false
        tools.visible = true
        waiter.when(() => sharp(tools, 7), "and the capture's tools", () => {
          check(true, "the capture's tools too")
          tools.visible = false
          waiter.when(() => !sheet.visible, "they go", hover)
        })
      })
    })
  }

  function hover() {
    input.mouseMove(link)
    waiter.when(() => link.lit && cuts().length === 1, "the hairlines beside a row under the pointer go", () => {
      check(true, "the hairlines beside a row under the pointer go")
      if (scale === 1.5) {
        input.mouseMove(page, page.width - 1, page.height - 1)
        smaller.running = true
        return
      }
      console.log("DONE")
      Qt.quit()
    })
  }

  // The first section's hairlines.
  function cuts() { return all(first).filter(item => item.start !== undefined) }
}
