// platform: wayland
// stub: bin/nova-theme record
// stub: bin/nova-settings record
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs.Ui
import "lib"
import "plugins/background"

// A right click on the empty desktop (plugins/background): a menu where the
// pointer is, by the pointer and by the keys, that stays on the screen, goes
// with a click beside it, and costs the background no frame.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string shots: Quickshell.env("TEST_PLUGINS") + "/../../../../../../nova-shots/background"
  readonly property var background: loader.item
  readonly property var desktop: background?.desktops.instances[0] ?? null
  readonly property var menu: background?.menu ?? null

  AnimationClock { }
  Waiter { id: waiter; seconds: 8 }
  TestCase { id: input; name: "input"; when: false }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  LazyLoader {
    id: loader
    Background {}
  }

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  function calls() {
    callsFile.reload()
    return callsFile.text().trim().split("\n").filter(call => call && !call.startsWith("nova-theme bg list"))
  }

  Process {
    running: true
    command: ["sh", "-c", "{ printf 'P6\\n64 40\\n255\\n'; head -c 7680 /dev/zero | tr '\\000' '\\120'; } >\"$HOME/a.ppm\"; mkdir -p \"$1\" \"$HOME/.local/state/nova/current\"; ln -s \"$HOME/a.ppm\" \"$HOME/.local/state/nova/current/background\"", "sh", test.shots]
    onExited: {
      loader.active = true
      waiter.when(() => test.desktop?.visible && !test.desktop.updatesEnabled, "the desktop is up, and still", test.opens)
    }
  }

  function rightClick(x, y) {
    input.mouseClick(desktop.contentItem, x, y, Qt.RightButton)
  }

  function press(key) {
    input.parent = menu.contentItem
    input.keyClick(key)
  }

  function shown(what, then) {
    waiter.when(() => menu !== null && menu.backingWindowVisible && menu.card.opacity === 1, what, then)
  }

  property int frames: 0
  Connections {
    target: test.desktop?.contentItem.Window.window ?? null
    function onFrameSwapped() { test.frames++ }
  }

  function opens() {
    frames = 0
    rightClick(300, 200)
    shown("a right click opens a menu", () => {
      check(Math.abs(menu.card.x - 300) < 2 && Math.abs(menu.card.y - 200) < 2, "where the pointer is (" + menu.card.x + ", " + menu.card.y + ")")
      check(frames === 0 && !desktop.updatesEnabled, "the background is not drawn again for it (" + frames + " frames)")
      const names = menu.entries.map(entry => entry.label)
      check(names.join() === "Change wallpaper…,Displays,Settings", "it has what the desktop is asked for (" + names + ")")
      camera.running = true
    })
  }

  Process {
    id: camera
    command: ["grim", test.shots + "/menu.png"]
    onExited: code => {
      test.check(code === 0, "a picture of it")
      const row = test.menu.rows.children[1]
      input.mouseMove(row, 20, 10)
      test.check(test.menu.cursor === 1, "the pointer lights a row")
      input.mouseClick(row, 20, 10)
      waiter.when(() => test.menu === null, "a click on one closes it", () => test.ran("nova-settings displays", test.keys))
    }
  }

  function ran(call, then) {
    waiter.when(() => calls().length > 0, "  and it is done", () => {
      check(calls().join() === call, "  " + call + " (" + calls() + ")")
      forget.then = then
      forget.running = true
    })
  }
  Process {
    id: forget
    property var then: null
    command: ["rm", test.home + "/stub-calls"]
    onExited: then()
  }

  function keys() {
    const { width, height } = desktop
    rightClick(width - 5, height - 5)
    shown("in the corner of the screen", () => {
      const card = menu.card
      check(card.x + card.width < width && card.y + card.height < height && card.x > 0 && card.y > 0, "  all of it is on the screen")
      press(Qt.Key_Down)
      check(menu.cursor === 0, "the arrows choose")
      press(Qt.Key_Return)
      waiter.when(() => menu === null, "and Return does it", () => ran("nova-theme bg pick", beside))
    })
  }

  function beside() {
    rightClick(300, 200)
    shown("once more", () => {
      input.mouseClick(menu.contentItem, 50, 50)
      waiter.when(() => menu === null, "a click beside it closes it", () => {
        check(calls().length === 0, "  and does nothing else (" + calls() + ")")
        rightClick(300, 200)
        shown("again", () => {
          press(Qt.Key_Escape)
          waiter.when(() => menu === null, "Escape closes it", () => {
            input.mouseDoubleClickSequence(desktop.contentItem, 400, 300)
            ran("nova-theme bg pick", finish)
          })
        })
      })
    })
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }
}
