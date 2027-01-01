//@ pragma NativeTextRendering
// platform: wayland
// scale: 1.25
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "lib"

// At 125% a word looks the same wherever it stands in a window: as Qt draws it,
// one between two pixels has letters with a row too few, an H without its bar.
// Every button here is on whole pixels, and so has the first one's very pixels.
ShellRoot {
  id: test

  readonly property int across: 4
  readonly property int down: 12
  readonly property string picture: Quickshell.env("HOME") + "/window.ppm"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 10 }

  FloatingWindow {
    id: window
    contentItem { x: Style.nudge; y: Style.nudge }
    color: "black"

    Grid {
      columns: test.across
      Repeater {
        id: buttons
        model: test.across * test.down
        Button { width: 200; height: 36; text: "Set Hours" }
      }
    }
  }

  Process {
    id: camera
    command: ["sh", "-c", 'sleep 0.5; exec grim -t ppm "$1"', "sh", test.picture]
    onExited: code => {
      test.check(code === 0, "the window is pictured")
      pixels.path = test.picture
      test.compare(new Uint8Array(pixels.data()))
    }
  }
  FileView { id: pixels; blockLoading: true; printErrors: false }

  Component.onCompleted: waiter.when(() => window.devicePixelRatio === 1.25 && window.width === 1024 && buttons.count === across * down,
    "the window is on a screen at 1.25", () => camera.running = true)

  function compare(bytes) {
    // P6, the width, the height and 255, then three bytes a pixel.
    const [, width, height] = String.fromCharCode(...bytes.slice(0, 20)).split(/\s+/).map(Number)
    const start = bytes.length - width * height * 3
    // Each has 250 pixels by 45.
    const row = (at, y) => start + ((Math.floor(at / across) * 45 + y) * width + at % across * 250) * 3
    const words = bytes.slice(row(0, 22), row(0, 22) + 750).filter((part, i) => i > 60 && i < 690 && part > 150)
    check(words.length > 0, "with its words")
    const others = []
    for (let at = 1; at < buttons.count; at++) {
      let off = 0
      for (let y = 0; y < 45; y++)
        for (let i = 0; i < 750; i++) if (Math.abs(bytes[row(at, y) + i] - bytes[row(0, y) + i]) > 24) off++
      if (off > 0) others.push(at + " (" + off + ")")
    }
    check(others.length === 0, "the words are the same in every button" + (others.length ? ", but not in " + others.join(", ") : ""))
    console.log("DONE")
    Qt.quit()
  }
}
