import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell
import qs.Ui
import "lib"

// A dropdown's open list: a click on its field closes it again, a long one
// shows that it scrolls, near the window's foot it opens upwards, whole, and
// Space takes an option, or is a part of the name being typed.
ShellRoot {
  id: test

  readonly property var many: Array.from({ length: 12 }, (_, i) => "Option " + i)
  property string taken: "New Zealand"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 400
    implicitHeight: 600
    color: "black"

    Item {
      id: page
      anchors.fill: parent
      Dropdown { id: high; name: "High"; y: 20; options: test.many; value: "Option 0" }
      Dropdown { id: low; name: "Low"; y: 540; options: test.many; value: "Option 0" }
      Dropdown { id: named; name: "Named"; y: 100; options: ["New Caledonia", "New Zealand", "Nepal"]; value: test.taken; onChanged: value => test.taken = value }
    }
  }

  function listOf(dropdown) { return Array.from(dropdown.children[0].data).find(child => child instanceof Popup) }
  function topOf(list) { return list.contentItem.mapToItem(null, 0, 0).y - list.padding }

  Component.onCompleted: waiter.when(() => window.visible && page.height === 600, "the window is there", () => {
    const list = listOf(high)
    input.mouseClick(high)
    waiter.when(() => list.opened, "a click opens the list", () => {
      const rows = (list.height - 2 * list.padding) / high.popupRowHeight
      check(rows > 8 && rows < 9, "a long list is cut through a row: " + rows)
      check(topOf(list) >= high.y + high.height, "it is below its field")
      input.mouseClick(high)
      waiter.when(() => !list.visible, "a second click closes it", () => waiter.stays(() => !list.visible, "a second click closes it, and it stays closed", foot))
    })
  })

  function foot() {
    const list = listOf(low)
    input.mouseClick(low)
    waiter.when(() => list.opened, "the list at the window's foot opens", () => {
      check(list.height === list.implicitHeight && list.height > 8 * low.popupRowHeight, "at the window's foot the list is as long: " + list.height)
      check(topOf(list) >= 0 && topOf(list) + list.height <= low.y, "above its field: " + topOf(list))
      input.mouseClick(page, 300, 10)
      waiter.when(() => !list.visible, "a click beside it closes it", typed)
    })
  }

  function typed() {
    named.open()
    waiter.when(() => listOf(named).opened, "the list of names opens", () => {
      for (const code of [Qt.Key_N, Qt.Key_E, Qt.Key_W, Qt.Key_Space, Qt.Key_C]) input.keyClick(code)
      input.keyClick(Qt.Key_Return)
      check(taken === "New Caledonia", "a space is a part of the name typed: " + taken)
      named.open()
      waiter.when(() => listOf(named).opened, "it opens again", () => {
        input.keyClick(Qt.Key_Down)
        input.keyClick(Qt.Key_Space)
        check(taken === "New Zealand", "Space takes the option the keys are on: " + taken)
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
