import QtQuick
import QtQuick.Effects
import qs.Commons

// A tray icon as Quickshell hands it over, an image:// URL: pixels the app
// sent, or an icon's name, looked up in the theme and then in a folder the
// app names (its IconThemePath), or a file's path. The app names the file,
// and the folder, which may hold a pipe: those are shown from a copy, once
// made (Commons/Pictures.qml). A symbolic one, named
// "...-symbolic", is meant to take the colour of what it sits on: drawn as
// it is, its fill, often near white, would vanish on a light bar, so it is
// drawn in <tint> instead.
Item {
  id: glyph

  required property var source
  property color tint

  readonly property string url: String(source || "")
  readonly property bool symbolic: url.split("?")[0].endsWith("-symbolic")
  // Decoded at the screen's pixels: at the logical size a PNG blurs on
  // HiDPI.
  readonly property int pixels: Math.round(Math.min(width, height) * Screen.devicePixelRatio)

  Image {
    id: picture
    anchors.fill: parent
    source: Pictures.safe(glyph.url)
    sourceSize.width: glyph.pixels
    sourceSize.height: glyph.pixels
    fillMode: Image.PreserveAspectFit
    // A symbolic one shows through the effect, which reads it as a layer.
    visible: !glyph.symbolic
    layer.enabled: glyph.symbolic
  }

  MultiEffect {
    anchors.fill: picture
    source: picture
    visible: glyph.symbolic
    colorization: 1.0
    colorizationColor: glyph.tint
  }
}
