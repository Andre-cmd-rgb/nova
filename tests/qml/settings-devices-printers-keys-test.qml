// stub: bin/nova-printers nova-printers
import QtQuick
import QtTest
import Quickshell
import "lib"
import "plugins/settings"

// Settings' Printers by the keys alone: Cancel keeps them while the documents
// before it print, and Make Default, which goes once it is done, hands them on.
ShellRoot {
  id: root

  PageTest { id: test }

  FloatingWindow {
    implicitWidth: 640
    implicitHeight: 900
    Item {
      id: stage
      anchors.fill: parent
      TestCase { id: hand; name: "hand"; when: false }
      PrintersView { id: view; width: 600; overlayParent: stage }
    }
  }

  Component.onCompleted: test.when(() => view.loaded && view.Window.window && view.Window.window.visible, "the page shows", () => {
    view.select("Office")
    test.when(() => view.shown.name === "Office" && test.row(view, "Budget.pdf"), "the printer's documents show", keys)
  })

  function keys() {
    view.Window.window.requestActivate()
    const cancel = test.button(test.row(view, "Budget.pdf"), "Cancel")
    cancel.forceActiveFocus()
    view.detail = Object.assign({}, view.detail, { jobs: view.detail.jobs.slice(1).map(job => Object.assign({}, job)) })
    test.when(() => !test.row(view, "report.pdf"), "the first is printed", () => {
      test.same([cancel.activeFocus, test.button(test.row(view, "Budget.pdf"), "Cancel") === cancel], [true, true], "Cancel of the one after it still has the keys")

      test.button(view, "Make Default").forceActiveFocus()
      hand.keyClick(Qt.Key_Return)
      view.listing = Object.assign({}, view.listing, { default: "Office" })
      test.same([test.button(view, "Make Default"), test.button(view, "Print Test Page").activeFocus], [null, true], "Make Default goes, and the button over it has them")
      test.done()
    })
  }
}
