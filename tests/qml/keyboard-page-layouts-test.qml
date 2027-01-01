// stub: bin/nova-input answers
import QtQuick
import QtTest
import Quickshell
import "lib"
import "plugins/settings"

// Settings' keyboard layouts by the keys alone: a layout moved keeps them, one
// taken out gives them to the next, and a button that would change nothing is
// off, with why. In a window too low for Add a Layout, Tab brings its buttons
// in sight.
ShellRoot {
  id: root

  property var sent: []

  PageTest { id: test }

  FloatingWindow {
    implicitWidth: 640
    implicitHeight: 900
    Item {
      id: stage
      anchors.fill: parent
      Item { id: low; width: 600; height: 300 }
      TestCase { id: hand; name: "hand"; when: false }
      KeyboardView {
        id: view
        width: 600
        overlayParent: stage
        run: argv => root.sent.push(argv.slice(2).join(" "))
      }
    }
  }

  function row(code) {
    return test.rows(view).find(row => row.modelData === code)
  }
  // Which button has the keys: the layout's row and the button's step.
  function at() {
    const has = test.rows(view).filter(row => row.movers !== undefined).map(row => [row.modelData, row.movers.find(one => one.activeFocus)]).find(one => one[1])
    return has ? has[0] + " " + has[1].step : ""
  }
  function on(code) {
    return row(code).movers.map(one => one.enabled)
  }

  Component.onCompleted: {
    view.info = { layouts: ["us", "de", "fr"], nonLatin: ["gr"], touchpad: null }
    test.when(() => row("fr") && view.Window.window && view.Window.window.visible, "the page shows", keys)
  }

  function keys() {
    view.Window.window.requestActivate()
    row("fr").movers[0].forceActiveFocus()
    hand.keyClick(Qt.Key_Return)
    test.same([view.layouts, at()], [["us", "fr", "de"], "fr -1"], "moved up, the layout keeps the keys")
    hand.keyClick(Qt.Key_Return)
    test.same([view.layouts, at()], [["fr", "us", "de"], "fr 1"], "and first, on the button that moves it down")
    row("us").movers[2].forceActiveFocus()
    hand.keyClick(Qt.Key_Return)
    test.same([view.layouts, at()], [["fr", "de"], "de 0"], "one taken out gives them to the next")
    hand.keyClick(Qt.Key_Return)
    test.same([view.layouts, test.button(view, "Add Layout…").activeFocus], [["fr"], true], "and the last but one to Add Layout")

    view.sent = null
    root.sent = []
    view.info = { layouts: ["us", "gr"], nonLatin: ["gr"], touchpad: null }
    test.same([on("us"), on("gr")], [[false, false, false], [false, false, true]], "the US that Nova's keys need before Greek cannot be moved or removed")
    test.same([row("us").detail !== "", row("gr").detail], [true, ""], "and says so")

    view.overlayParent = low
    test.button(view, "Add Layout…").clicked()
    hand.keyClick(Qt.Key_Tab)
    const cancel = test.button(low, "Cancel")
    test.same(cancel.activeFocus, true, "Tab goes from the search to Cancel")
    test.when(() => inSight(cancel), "and brings it in sight", test.done)
  }
  function inSight(item) {
    let sight = item
    while (sight.contentY === undefined) sight = sight.parent
    const y = item.mapToItem(sight, 0, 0).y
    return y >= 0 && y + item.height <= sight.height
  }
}
