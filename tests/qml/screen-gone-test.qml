// platform: wayland
// unplugs
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/wl-paste clipboard-watch
// stub: bin/wl-copy record
// stub: bin/nova-clipboard-capture record
// stub: bin/nova-clipboard-paste record
// stub: bin/nova-clipboard-open record
// stub: bin/nova-menu-emoji-insert record
// stub: bin/nova-theme record
// stub: bin/nova-file-picker file-picker
// warns: QWaylandTextInputv3
// warns: Module path contains invalid characters
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/clipboard" as Clipboard
import "plugins/emojis" as Emojis
import "plugins/emojis/EmojiSearch.js" as EmojiSearch
import "plugins/image-picker" as Picker
import "plugins/menu" as Menu

// What covers a screen, as that screen is unplugged: the menu, the clipboard,
// the emoji and the pictures are then closed, and their next key opens them on
// the screen that is left, rather than closing what nobody sees.
ShellRoot {
  id: test

  Waiter {
    id: waiter
    seconds: 10
  }

  property Item stage: Item {}
  property var menu: null
  Component {
    id: made
    Menu.Menu {}
  }
  Clipboard.Clipboard { id: clipboard }
  Emojis.Emojis { id: emojis }
  Picker.ImagePicker { id: pictures }

  readonly property var things: [
    ["the menu", () => menu, () => menu.open("{}")],
    ["the clipboard", () => clipboard, () => clipboard.open()],
    ["the emoji", () => emojis, () => emojis.open()],
    ["the pictures", () => pictures, () => pictures.start("", "/nowhere/a.png\n/nowhere/b.png", "", "", "")]
  ]

  function onScreen(thing) {
    return thing.opened && Array.from(thing.data).some(part => part && part.backingWindowVisible === true)
  }

  Process {
    id: sway
    property var then: null
    function run(script, then) {
      sway.then = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: code => {
      if (code !== 0) console.log("FAIL " + command[2])
      then()
    }
  }

  // Each opens on the first screen, which goes, and then on the second: that
  // is the first for the next.
  function next(at) {
    if (at === things.length) {
      console.log("DONE")
      return Qt.quit()
    }
    const [name, get, open] = things[at]
    sway.run("swaymsg -q create_output", () => waiter.when(() => Quickshell.screens.length === 2, "a second screen", () => {
      const first = Quickshell.screens[0].name
      sway.run("swaymsg -q focus output " + first, () => {
        open()
        waiter.when(() => onScreen(get()), name + " opens", () => sway.run("swaymsg -q output " + first + " unplug", () =>
          waiter.when(() => Quickshell.screens.length === 1 && !get().opened, name + " is closed as its screen goes", () => {
            console.log("ok   " + name + " is closed as its screen goes")
            open()
            waiter.when(() => onScreen(get()), name + " opens again", () => {
              console.log("ok   and opens on the one left")
              get().close()
              next(at + 1)
            })
          })))
      })
    }))
  }

  // Nova's menu.jsonc, as the user's: the test has no NOVA_PATH.
  Component.onCompleted: {
    emojis.all = EmojiSearch.parse('[{"e":"🥴","k":"woozy face"},{"e":"😺","k":"grinning cat"}]')
    Qt.callLater(() => sway.run('mkdir -p "$HOME/.config/nova" && cp "$TEST_PLUGINS/../../default/menu.jsonc" "$HOME/.config/nova/"', () => {
      menu = made.createObject(stage, { shell: { appLibrary: { apps: [], iconSource: () => "", removable: () => false, launch: () => {}, scanner: "" } } })
      waiter.when(() => menu.ready, "the menu reads its files", () => next(0))
    }))
  }
}
