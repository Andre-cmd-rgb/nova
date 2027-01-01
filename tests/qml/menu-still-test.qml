// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"

// The menu once it is open, and nobody does anything: it is not drawn again.
// Its window is the whole screen, and each time costs as much.
ShellRoot {
  id: test

  Waiter { id: waiter }

  Component {
    id: made
    Menu {}
  }
  property Item stage: Item {}
  property var menu: null
  property var window: null
  property int drawn: 0

  Connections {
    target: test.window ? test.window.list.Window.window : null
    function onFrameSwapped() { test.drawn++ }
  }

  // Nova's menu.jsonc, as the user's: the test has no NOVA_PATH.
  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "$HOME/.config/nova" && cp "$1" "$HOME/.config/nova/menu.jsonc"', "sh",
      Quickshell.env("TEST_PLUGINS") + "/../../default/menu.jsonc"]
    onExited: {
      test.menu = made.createObject(test.stage, { shell: {
        appLibrary: { apps: [], iconSource: icon => "", removable: id => true, launch: app => {}, scanner: "true" }
      } })
      test.window = Array.from(test.menu.data).find(part => part && part.list !== undefined)
      waiter.when(() => test.menu.ready, "the menu reads its files", test.open)
    }
  }

  function open() {
    menu.open("{}")
    waiter.when(() => drawn > 0 && menu.rows.length > 4, "the menu is drawn", () => {
      // What asks the system which rows to show has answered by then.
      waiter.stays(() => menu.opened, "it stays open", () => {
        drawn = 0
        waiter.stays(() => drawn < 3, "open and left alone, it is not drawn again", () => {
          console.log("DONE")
          Qt.quit()
        })
      })
    })
  }
}
