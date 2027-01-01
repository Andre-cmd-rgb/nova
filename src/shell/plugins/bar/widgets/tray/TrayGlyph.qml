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

  // A size whose pixels are an odd number on this screen: a real icon has
  // them, the placeholder below one more.
  readonly property int odd: [1, 2, 3].find(n => Math.round(n * Screen.devicePixelRatio) % 2) ?? 0
  readonly property bool missing: picture.status === Image.Error
    || (odd > 0 && Math.round(probe.implicitWidth * Screen.devicePixelRatio) > Math.round(odd * Screen.devicePixelRatio))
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
    visible: !glyph.symbolic && !glyph.missing
    layer.enabled: glyph.symbolic
  }

  // For an icon with no pixels at all Quickshell draws a placeholder, purple
  // and black, of an even number of pixels a side, also where an odd one was
  // asked for.
  Image {
    id: probe
    visible: false
    source: glyph.url.startsWith("image://qspixmap/") ? picture.source : ""
    sourceSize: Qt.size(glyph.odd, glyph.odd)
    asynchronous: Util.loadsAsync(source)
  }

  Text {
    id: initial
    anchors.centerIn: parent
    visible: glyph.missing
    // A whole character: an emoji is two of a string's.
    text: String.fromCodePoint((glyph.name.trim() || "?").codePointAt(0)).toUpperCase()
    color: glyph.tint
    font.family: Style.font.family
    font.pixelSize: Math.round(glyph.height * 0.9)
    font.bold: true
    textFormat: Text.PlainText
    renderType: Text.NativeRendering
  }

  MultiEffect {
    anchors.fill: picture
    source: picture
    visible: glyph.symbolic
    colorization: 1.0
    colorizationColor: glyph.tint
  }
}
