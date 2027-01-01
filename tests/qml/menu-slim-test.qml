// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/menu"

// The menu's card is slim, and still none of its menus has a word cut short,
// its questions too; a chooser whose options have a line under them is wider.
// Pictures of them go to /tmp/nova-shots/menu.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  Component {
    id: made
    Menu {}
  }
  property Item stage: Item {}
  property var menu: null
  property var window: null

  property bool taken: false
  Process {
    id: camera
    onExited: test.taken = true
  }
  function shoot(name, then) {
    taken = false
    camera.command = ["sh", "-c", "mkdir -p /tmp/nova-shots/menu && grim \"/tmp/nova-shots/menu/$1.png\"", "sh", name]
    camera.running = true
    waiter.when(() => taken, "  a picture of it", then)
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
      waiter.when(() => test.menu.ready, "the menu reads its files", () => test.next(0))
    }
  }

  function cut(item) {
    if (!item.visible) return []
    return Array.from(item.children).reduce((all, child) => all.concat(cut(child)), item.truncated === true ? [item.text] : [])
  }

  readonly property var menus: ["root", "capture", "toggle", "style", "power", "system", "system.logout", "system.reboot", "system.shutdown"]

  function next(at) {
    if (at === menus.length) return chooser()
    menu.open(JSON.stringify({ menu: menus[at] }))
    waiter.when(() => menu.here === menus[at] && menu.rows.length > 0 && window.list.count === menu.rows.length && window.card.width === 340, menus[at] + " is open, and slim", () => {
      waiter.stays(() => cut(window.card).length === 0, "  with all its words whole", () => {
        if (at === 0 || at === 2) shoot(menus[at], () => next(at + 1))
        else next(at + 1)
      })
    })
  }

  function chooser() {
    menu.open(JSON.stringify({ mode: "select", prompt: "Timer", options: ["5 minutes", "10 minutes"] }))
    waiter.when(() => menu.choosing && window.card.width === 340, "a list of short options is slim too", () => {
      menu.open(JSON.stringify({ mode: "select", prompt: "Force quit, without saving", options: ["X\tNotes of Monday\tEditor  ·  workspace 2", "X\tEssay\tfoot  ·  workspace 2"] }))
      waiter.when(() => window.list.count === 2 && window.card.width === 460, "and one with lines under them wide", () => {
        waiter.stays(() => cut(window.card).length === 0, "  with all its words whole", () => {
          shoot("chooser", () => {
            menu.close()
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
