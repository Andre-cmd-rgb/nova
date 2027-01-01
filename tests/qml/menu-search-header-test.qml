import QtQuick
import Quickshell
import "lib"
import "plugins/menu"

// The search of the menu, the clipboard and the emojis asks Hyprland for what
// was typed before it was there once its window has the keyboard, and not as
// soon as the field has the focus in a window that has not.
ShellRoot {
  id: test

  property var told: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  FloatingWindow {
    id: window
    implicitWidth: 500
    implicitHeight: 100
    visible: false

    SearchHeader {
      id: header
      width: 500
      look: MenuLook {}
      title: "Search"
      hyprland: ({ dispatch: what => test.told = test.told.concat(what) })
    }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    window.visible = true
    header.takeKeys()
    const field = header.Window.activeFocusItem
    check(field && field.cursorPosition === 0 && !header.Window.active && told.length === 0,
      "the field has the focus, its window no keyboard yet: nothing is asked for (" + [field, header.Window.active, told.join()].join("; ") + ")")
    waiter.when(() => header.Window.active && told.length > 0, "the window has the keyboard", () => {
      check(told.join() === "nova.give_keys", "and then it is, once (" + told.join() + ")")
      console.log("DONE")
      Qt.quit()
    })
  }
}
