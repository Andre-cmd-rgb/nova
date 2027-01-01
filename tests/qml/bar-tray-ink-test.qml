// platform: wayland
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/bar/widgets/tray" as Tray

// An app's icon can be seen on any bar: one in white on a light bar, or a
// symbolic one in a dark grey on a dark bar, is drawn in the bar's ink; one
// that reads, and one with colours or several shades, stays as the app drew it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  // [the icon's name, its discs' fills from the outer in, the bar, its ink,
  // the colour its middle has to have, what that is]
  readonly property var icons: [
    ["white", ["#e6e6e6"], "#ffffff", "#4c4f69", "#4c4f69", "a white one on a light bar is in the bar's ink"],
    ["black", ["#101010"], "#000000", "#e0def4", "#e0def4", "a black one on a dark bar too"],
    ["dark-symbolic", ["#2e3436"], "#000000", "#e0def4", "#e0def4", "a symbolic one in a dark grey is in the whole of the ink"],
    ["light-symbolic", ["#ffffff"], "#ffffff", "#4c4f69", "#4c4f69", "one in white is no lighter than the ink"],
    ["reads", ["#e6e6e6"], "#000000", "#ffffff", "#e6e6e6", "a white one on a dark bar stays as it is"],
    ["colours", ["#d02020", "#ffffff"], "#ffffff", "#4c4f69", "#ffffff", "white in an icon with colours stays white"],
    ["shades", ["#101010", "#ffffff"], "#ffffff", "#4c4f69", "#ffffff", "and white in a black one"]
  ]

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 8 }

  FloatingWindow {
    implicitWidth: 32 * test.icons.length
    implicitHeight: 32

    Row {
      id: cells
      Repeater {
        id: repeater
        model: made.done ? test.icons : []
        Rectangle {
          required property var modelData
          readonly property alias glyph: glyph
          width: 32
          height: 32
          color: modelData[2]
          Tray.TrayGlyph {
            id: glyph
            anchors.centerIn: parent
            width: 16
            height: 16
            source: "image://icon/nova-test-" + modelData[0] + "?path=" + test.home + "/icons"
            tint: modelData[3]
          }
        }
      }
    }
  }

  Process {
    id: made
    property bool done: false
    running: true
    command: ["sh", "-c", 'mkdir -p "$HOME/icons" && while [ $# -gt 0 ]; do printf %s "$2" >"$HOME/icons/nova-test-$1.svg" || exit; shift 2; done', "sh"]
      .concat(...test.icons.map(([name, fills]) => [name, '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32">'
        + fills.map((fill, at) => '<circle cx="16" cy="16" r="' + (14 - 6 * at) + '" fill="' + fill + '"/>').join("") + "</svg>"]))
    onExited: code => {
      test.check(code === 0, "the icons are written")
      done = true
      waiter.when(() => repeater.count === test.icons.length && test.glyphs().every(glyph => glyph.children[0].status === Image.Ready), "the icons are there",
        () => waiter.when(() => test.glyphs()[0].inked, "the white one is known to vanish", test.grab))
    }
  }

  function glyphs() { return Array.from({ length: repeater.count }, (_, at) => repeater.itemAt(at).glyph) }

  FileView {
    id: grabbed
    blockLoading: true
    printErrors: false
  }

  function grab() {
    cells.grabToImage(result => {
      const path = home + "/cells.ppm"
      check(result.saveToFile(path), "the icons are drawn")
      grabbed.path = path
      const bytes = new Uint8Array(grabbed.data())
      // P6, the width, the height and 255, then three bytes a pixel.
      const [, width, height] = String.fromCharCode(...bytes.slice(0, 20)).split(/\s+/).map(Number)
      const scale = height / 32, start = bytes.length - width * height * 3
      icons.forEach(([, , , , want, what], at) => {
        const first = start + (16 * scale * width + (32 * at + 16) * scale) * 3
        const got = Array.from(bytes.slice(first, first + 3))
        const wanted = [1, 3, 5].map(digit => parseInt(want.slice(digit, digit + 2), 16))
        check(got.length === 3 && got.every((part, i) => Math.abs(part - wanted[i]) < 12), what + ": " + got + " for " + wanted)
      })
      console.log("DONE")
      Qt.quit()
    })
  }
}
