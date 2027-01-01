import QtQuick
import QtQuick.Effects
import qs.Commons

// An icon an app sends, as Quickshell hands it over: an image:// URL of
// pixels it holds, a name to look up in the theme or in the app's own folder,
// or a file, which is shown from a copy (Commons/Pictures.qml). One named
// "...-symbolic" is drawn in <tint>, as its own colour may vanish on the bar.
// Where there is no picture to show, the initial of <name> stands in: an
// empty place would still take clicks.
Item {
  id: glyph

  required property var source
  property color tint
  property string name: ""

  readonly property string url: String(source || "")
  readonly property bool symbolic: url.split("?")[0].endsWith("-symbolic")
  // Decoded at the screen's pixels, sharp at any scale.
  readonly property int pixels: Math.round(Math.min(width, height) * Screen.devicePixelRatio)

  readonly property bool missing: picture.status === Image.Error
    || (picture.status === Image.Null && !Pictures.waiting(url, "", { room: pixels }))

  Image {
    id: picture
    anchors.fill: parent
    source: Pictures.safe(glyph.url, "", { room: glyph.pixels })
    sourceSize.width: glyph.pixels
    sourceSize.height: glyph.pixels
    fillMode: Image.PreserveAspectFit
    asynchronous: Util.loadsAsync(source)
    // A symbolic one shows through the effect, which reads it as a layer.
    visible: !glyph.symbolic
    layer.enabled: glyph.symbolic
  }

  Text {
    id: initial
    anchors.centerIn: parent
    visible: glyph.missing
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
