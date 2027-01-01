//@ pragma NativeTextRendering
// platform: wayland
// scale: 1.25
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "lib"

// At 125% a word looks the same wherever it stands in a window: as Qt draws
// it, one just between two pixels has letters with a row or a column too few,
// an H without its bar. A column's words stand on whole pixels of the screen, or
// each one to three quarters further: down it, all have the first one's pixels.
ShellRoot {
  id: test

  readonly property int down: 15
  readonly property string picture: "/tmp/nova-shots/look/words.ppm"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 10 }

  component Words: Repeater {
    id: many
    property int from: 0
    model: 4 * test.down
    Text {
      required property int index
      readonly property int column: index % 4 + many.from
      readonly property int line: Math.floor(index / 4)
      x: (column * 157 + line + index % 4 / 4) / 1.25
      y: (line * 47 + index % 4 / 4) / 1.25
      text: "Set Hours"
      color: "white"
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
  }

  FloatingWindow {
    id: window
    contentItem { x: Style.nudge; y: Style.nudge }
    color: "black"

    Words { id: words }
    // TEMPORARY: as they are without the nudge.
    Item { x: -Style.nudge; y: -Style.nudge; Words { from: 4 } }
  }

  Process {
    id: camera
    command: ["sh", "-c", 'mkdir -p "${1%/*}"; sleep 0.5; exec grim -t ppm "$1"', "sh", test.picture]
    onExited: code => {
      test.check(code === 0, "the window is pictured")
      pixels.path = test.picture
      test.compare(new Uint8Array(pixels.data()))
    }
  }
  FileView { id: pixels; blockLoading: true; printErrors: false }

  Component.onCompleted: waiter.when(() => window.devicePixelRatio === 1.25 && window.width === 1024 && words.count === 4 * down,
    "the window is on a screen at 1.25", () => camera.running = true)

  function compare(bytes) {
    // P6, the width, the height and 255, then three bytes a pixel.
    const [, width, height] = String.fromCharCode(...bytes.slice(0, 20)).split(/\s+/).map(Number)
    const start = bytes.length - width * height * 3
    const at = (column, line, x, y) => bytes[start + ((line * 47 + y) * width + column * 157 + line + x) * 3]
    const other = column => {
      const off = []
      let ink = 0
      for (let line = 0; line < down; line++) {
        let n = 0
        for (let y = 0; y < 30; y++) for (let x = 0; x < 130; x++) {
          if (at(column, 0, x, y) > 150) ink++
          if (Math.abs(at(column, line, x, y) - at(column, 0, x, y)) > 24) n++
        }
        if (n > 0) off.push(line + " (" + n + ")")
      }
      return ink > 0 ? off : ["no words"]
    }
    for (let column = 0; column < 4; column++) {
      const off = other(column)
      check(off.length === 0, column + " quarters of a pixel further, the words are the same all the way down" + (off.length ? ", but not in " + off.join(", ") : ""))
    }
    console.log("DONE")
    Qt.quit()
  }
}
