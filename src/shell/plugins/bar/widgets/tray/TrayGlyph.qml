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
// drawn in <tint> instead. Loaded off the main thread, so that a picture
// that will not load holds up no more than itself. An icon with no picture
// (none can be copied, or it will not draw) shows its app's initial, of
// <name>, in <tint>: an empty place would still take clicks, unseen.
Item {
  id: glyph

  required property var source
  property color tint
  property string name: ""

  readonly property string url: String(source || "")
  readonly property bool symbolic: url.split("?")[0].endsWith("-symbolic")
  // Decoded at the screen's pixels: at the logical size a PNG blurs on
  // HiDPI.
  readonly property int pixels: Math.round(Math.min(width, height) * Screen.devicePixelRatio)

  Image {
    id: picture
    anchors.fill: parent
    // Drawn no larger than its pixels when its file is past twice that a
    // side (Pictures.safe's room).
    source: Pictures.safe(glyph.url, "", { room: glyph.pixels })
    sourceSize.width: glyph.pixels
    sourceSize.height: glyph.pixels
    fillMode: Image.PreserveAspectFit
    // A file's copy in the background; the pixels Quickshell holds, on the
    // main thread (Util.loadsAsync).
    asynchronous: Util.loadsAsync(source)
    // A symbolic one shows through the effect, which reads it as a layer.
    visible: !glyph.symbolic
    layer.enabled: glyph.symbolic
  }

  Text {
    id: initial
    anchors.centerIn: parent
    visible: picture.status === Image.Error || (picture.status === Image.Null && !Pictures.waiting(glyph.url, "", { room: glyph.pixels }))
    text: (glyph.name.trim().charAt(0) || "?").toUpperCase()
    color: glyph.tint
    font.family: Style.font.family
    font.pixelSize: Math.round(glyph.height * 0.9)
    font.bold: true
    textFormat: Text.PlainText
  }

  MultiEffect {
    anchors.fill: picture
    source: picture
    visible: glyph.symbolic
    colorization: 1.0
    colorizationColor: glyph.tint
  }
}
