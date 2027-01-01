// stub: bin/nova-shortcuts nova-shortcuts
// warns: Window handle is not a QWaylandWindow
import QtQuick
import QtTest
import Quickshell
import "lib"
import "plugins/settings"

// Settings' Keyboard shortcuts by the keys alone: what is done on a row leaves
// them on that row, for the next Tab not to start over from the window's top.
ShellRoot {
  id: root

  PageTest { id: test }

  FloatingWindow {
    implicitWidth: 700
    implicitHeight: 900
    Item {
      anchors.fill: parent
      TestCase { id: hand; name: "hand"; when: false }
      ShortcutsView { id: view; width: 660 }
    }
  }

  function keysOf(label) {
    return test.all(test.row(view, label), item => item.takes === true)[0]
  }
  function restoreOf(label) {
    return test.all(test.row(view, label), item => item.tooltipText === "Restore default")[0]
  }

  Component.onCompleted: test.when(() => view.loaded && test.row(view, "Close window") && view.Window.window && view.Window.window.visible, "the page shows", keys)

  function keys() {
    view.Window.window.requestActivate()
    keysOf("Float or tile window").forceActiveFocus()
    hand.keyClick(Qt.Key_Return)
    test.same(view.recording, "float-or-tile", "Return on a shortcut's keys waits for the new ones")
    view.pressed({ key: Qt.Key_K, modifiers: Qt.MetaModifier, nativeScanCode: 45, accepted: false })
    test.same(test.button(view, "Replace").activeFocus, true, "where another has them, the question has the keys")
    hand.keyClick(Qt.Key_Escape)
    test.same([view.clash, keysOf("Float or tile window").activeFocus], [null, true], "Escape leaves it, and the row keeps them")

    restoreOf("Close window").forceActiveFocus()
    hand.keyClick(Qt.Key_Return)
    // As the list says it once it is read again.
    view.listing = Object.assign({}, view.listing, { shortcuts: view.listing.shortcuts.map(one => one.id === "close-window" ? Object.assign({}, one, { state: "default" }) : one) })
    test.same([restoreOf("Close window").enabled, keysOf("Close window").activeFocus], [false, true], "Restore default, off once it is done, leaves them on the shortcut's own")
    test.done()
  }
}
