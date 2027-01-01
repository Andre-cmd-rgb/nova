import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib"
import "plugins/calendar" as Calendar
import "plugins/menu" as Menu

// Typing looks the same in every field, a form's, the notes and the menu's: one
// caret in the accent, before the words of an empty field and inside a full
// one; and what is selected is in the accent too.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 400
    implicitHeight: 300

    Column {
      width: 200
      TextField { id: line; width: 200; placeholderText: "Name" }
      Calendar.NotesField { id: notes; width: 200; placeholderText: "Notes" }
      Menu.SearchHeader {
        id: header
        width: 200
        look: Menu.MenuLook {}
        title: "Search"
        hyprland: null
      }
    }
  }

  Component.onCompleted: Qt.callLater(next, [line, notes, header])

  // The thin lines in the accent that <field> draws, and where: [x, width].
  function carets(field) {
    return Array.from(field.children).filter(part => part.visible && part.children.length === 1).map(part => [part, part.children[0]])
      .filter(([part, line]) => line.width < 4 && Qt.colorEqual(line.color ?? "transparent", Commons.Color.accent))
      .map(([part, line]) => [part.x + line.x - field.leftPadding, line.width])
  }

  function next([item, ...others]) {
    if (!item) {
      console.log("DONE")
      return Qt.quit()
    }
    const name = ["the form's", "the notes'", "the menu's"][2 - others.length] + " field"
    if (item === header) header.takeKeys()
    else item.forceActiveFocus()
    waiter.when(() => window.contentItem.Window.activeFocusItem?.cursorVisible && window.contentItem.Window.activeFocusItem.cursorPosition === 0, name + " has the keys", () => {
      const field = window.contentItem.Window.activeFocusItem
      check(JSON.stringify(carets(field)) === "[[-4,2]]", name + ": a caret in the accent, before the words of what it is for: " + JSON.stringify(carets(field)))
      check(Qt.colorEqual(field.selectionColor, Style.selectionFill), name + ": what is selected is as everywhere")
      if (item === notes) return next(others)
      field.text = "a name that is far too long for a field as short as this one is"
      field.cursorPosition = field.text.length
      waiter.when(() => carets(field).length === 1 && carets(field)[0][0] > 100, name + " is full", () => {
        const [[x, width]] = carets(field)
        check(x + width <= field.width - field.leftPadding - field.rightPadding + 0.01, name + ": the caret is whole at its end: " + x)
        next(others)
      })
    })
  }
}
