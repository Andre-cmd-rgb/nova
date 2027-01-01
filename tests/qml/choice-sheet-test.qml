import QtQuick
import QtTest
import Quickshell
import qs.Ui
import "lib"

// A Sheet keeps the keys while it is up: its first field has them, Tab stays
// among its controls, Return accepts and Escape cancels, nothing typed
// reaches the page behind, and closed it gives the focus back. A click beside
// it cancels too, but not the second of a double click that opened it. A
// question with no field is answered by Return at once, and a list opened over
// a form keeps the keys.
ShellRoot {
  id: test

  property var said: []
  property int behind: 0
  property string about: "it"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  ConfirmDialog { id: dialog; asking: true; onConfirmed: test.said.push("confirmed") }
  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 700
    implicitHeight: 500
    color: "black"

    FocusScope {
      id: page
      anchors.fill: parent
      focus: true
      Keys.onPressed: test.behind++

      Button { id: opener; text: "Add"; tabStop: true; onClicked: sheet.opened = true }

      Sheet {
        id: sheet
        title: "Add a calendar"
        text: "From its address."
        first: field
        onCanceled: { test.said.push("canceled"); opened = false }
        onAccepted: test.said.push("accepted")

        TextField { id: field; width: parent.width; placeholderText: "Address" }
        actions: [
          Button { text: "Cancel"; tabStop: true; onClicked: sheet.canceled() },
          Button { text: "Add"; primary: true; tabStop: true; onClicked: sheet.accepted() }
        ]
      }
    }

    Sheet {
      id: doubt
      title: "Delete " + test.about + "?"
      onCanceled: { test.about = ""; opened = false }
      onAccepted: { test.said.push("deleted"); opened = false }

      Dropdown { id: kind; name: "Kind"; width: parent.width; options: ["One", "Two"]; value: "One"; onChanged: to => value = to }
      aside: Button { text: "Forget"; tabStop: true }
      actions: [
        Button { text: "Cancel"; tabStop: true },
        Button { text: "Delete"; danger: true; tabStop: true }
      ]
    }
  }

  function at() { return page.Window.activeFocusItem }
  function says(item, words) { return item.text === words || Array.from(item.children).some(one => says(one, words)) }

  function hold() {
    const took = dialog.key({ key: Qt.Key_Return, isAutoRepeat: true })
    check(took && said.length === 0, "a Return still held from what asked answers no question")
    dialog.key({ key: Qt.Key_Return, isAutoRepeat: false })
    check(said.join() === "confirmed", "pressed again, it does")
    said = []
  }

  Component.onCompleted: waiter.when(() => window.visible && page.activeFocus, "the window has the keys", () => {
    opener.forceActiveFocus()
    input.keyClick(Qt.Key_Return)
    input.mouseClick(page, 5, 400)
    waiter.when(() => field.activeFocus, "the first field has the keys", walk)
  })

  function walk() {
    hold()
    check(sheet.opened, "the second click of a double click leaves it open")
    input.keyClick(Qt.Key_Tab)
    check(at().Accessible.name === "Cancel", "Tab goes on to its buttons")
    input.keyClick(Qt.Key_Tab)
    input.keyClick(Qt.Key_Tab)
    waiter.when(() => at() === field, "and from the last one back to the field", () => {
      check(true, "and from the last one back to the field")
      behind = 0
      input.keyClick(Qt.Key_Return)
      input.keyClick(Qt.Key_F5)
      check(said.join() === "accepted" && behind === 0, "Return accepts, and no key goes behind: " + said + ", " + behind)
      input.keyClick(Qt.Key_Escape)
      check(said.join() === "accepted,canceled" && !sheet.opened, "Escape cancels: " + said)
      waiter.when(() => opener.activeFocus, "the focus is back where it was", () => {
        check(true, "the focus is back where it was")
        sheet.opened = true
        waiter.stays(() => sheet.opened, "it opens again", () => waiter.stays(() => sheet.opened, "and waits", () => {
          input.mouseClick(page, 5, 400)
          check(!sheet.opened, "a click beside it cancels")
          ask()
        }))
      })
    })
  }

  function ask() {
    said = []
    doubt.opened = true
    input.keyClick(Qt.Key_Return)
    check(said.join() === "deleted" && !doubt.opened, "Return answers a question that has no field: " + said)
    doubt.opened = true
    input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
    check(at().Accessible.name === "Delete", "Shift + Tab goes to its last button")
    input.keyClick(Qt.Key_Tab)
    waiter.when(() => at().Accessible.name === "Kind: One", "Tab goes on to its first control", () => {
      input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
      waiter.when(() => at().Accessible.name === "Delete", "and Shift + Tab back round", () => {
        input.keyClick(Qt.Key_Tab)
        waiter.when(() => at().Accessible.name === "Kind: One", "its list can be opened", choose)
      })
    })
  }

  function choose() {
    input.keyClick(Qt.Key_Space)
    waiter.stays(() => at().Accessible.role === Accessible.ListItem, "a list opened from it has the keys", () => {
      input.keyClick(Qt.Key_Down)
      input.keyClick(Qt.Key_Return)
      check(kind.value === "Two" && doubt.opened && said.length === 1, "and chooses, the question still up")
      waiter.when(() => at().Accessible.name === "Kind: Two", "the keys are the sheet's again", () => {
        input.keyClick(Qt.Key_Escape)
        check(!doubt.opened && says(doubt, "Delete it?"), "it still says what it was about as it goes")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
