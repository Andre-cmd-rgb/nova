import QtQuick
import QtQuick.Effects
import Quickshell
import qs.Commons

// An icon an app sends, as Quickshell hands it over: an image:// URL of
// pixels it holds, a name to look up in the theme or in the app's own folder,
// or a file, which is shown from a copy (Commons/Pictures.qml). One named
// "...-symbolic" is drawn in <tint>, and so is one in a single grey that would
// vanish here: a white one on a light bar, a black one on a dark bar. Where
// there is no picture to show, the initial of <name> stands in: an empty place
// would still take clicks.
Item {
  id: glyph

  required property var source
  property color tint
  property string name: ""

  readonly property string url: String(source || "")
  readonly property bool symbolic: url.split("?")[0].endsWith("-symbolic")
  // The one grey it is in, or null.
  property var grey: null
  // What a dark ink is for is light, and the other way round.
  readonly property color paper: Util.contrast(tint, "white") > Util.contrast(tint, "black") ? "white" : "black"
  readonly property bool inked: symbolic || (grey !== null && Util.contrast(grey, paper) < 3)
  // Decoded at the screen's own pixels and laid on whole ones (settle),
  // sharp at any scale. Qt's Screen takes 1.5 for 2; the window has it right.
  readonly property real ratio: QsWindow.window?.devicePixelRatio || Screen.devicePixelRatio
  readonly property int pixels: Math.round(Math.min(width, height) * ratio)
  // What Qt is asked for: it multiplies a provider's picture and an SVG by
  // the scale itself, and no other.
  readonly property int asked: /^image:|\.svgz?$/i.test(String(picture.source)) ? Math.round(pixels / ratio) : pixels

  // A size whose pixels are an odd number on this screen: a real icon has
  // them, the placeholder below one more.
  readonly property int odd: [1, 2, 3].find(n => Math.round(n * ratio) % 2) ?? 0
  readonly property bool missing: picture.status === Image.Error
    || (odd > 0 && Math.round(probe.implicitWidth * ratio) > Math.round(odd * ratio))
    || (picture.status === Image.Null && !Pictures.waiting(url, "", { room: pixels }))

  // Puts the picture in the middle, as near as the screen's pixels allow. Qt
  // draws a window into a whole number of them, so that one 26 high at 1.25
  // has 33 where 32.5 would do, and its scale is a little off its ratio.
  function settle() {
    const window = QsWindow.window
    const at = mapToItem(null, 0, 0)
    const whole = (start, room, drawn) => {
      const scale = drawn > 0 ? Math.round(drawn * ratio) / drawn : ratio
      return Math.round((start + (room - picture.width) / 2) * scale) / scale - start
    }
    picture.x = whole(at.x, width, window?.width)
    picture.y = whole(at.y, height, window?.height)
  }

  // Before each frame that is drawn, as what it stands in may have moved.
  Connections {
    target: glyph.Window.window
    function onAfterAnimating() { glyph.settle() }
  }

  Image {
    id: picture
    width: glyph.pixels / glyph.ratio
    height: width
    source: Pictures.safe(glyph.url, "", { room: glyph.pixels })
    sourceSize: Qt.size(glyph.asked, glyph.asked)
    fillMode: Image.PreserveAspectFit
    // One that has as many pixels as its place is drawn pixel by pixel.
    smooth: Math.round(Math.max(implicitWidth, implicitHeight)) !== glyph.asked
    asynchronous: Util.loadsAsync(source)
    // One in the tint shows through the effect, which reads it as a layer.
    visible: !glyph.inked && !glyph.missing
    layer.enabled: glyph.inked
  }

  // Reads the picture's pixels, drawn small: of one it has not loaded itself it
  // draws nothing. It asks for twice as many each way, as on a sharp screen it
  // has more; those it has not are clear.
  Canvas {
    id: reader
    readonly property string from: picture.status === Image.Ready ? String(picture.source) : ""
    visible: false
    width: 16
    height: 16
    onFromChanged: {
      if (from !== "") loadImage(from)
      requestPaint()
    }
    onImageLoaded: requestPaint()
    onPaint: {
      if (from === "" || !isImageLoaded(from)) return
      const pen = getContext("2d")
      pen.clearRect(0, 0, width, height)
      pen.drawImage(from, 0, 0, width, height)
      unloadImage(from)
      const bytes = pen.getImageData(0, 0, 2 * width, 2 * height).data
      let low = 255, high = 0
      for (let at = 0; at < bytes.length; at += 4) {
        if (bytes[at + 3] < 128) continue
        low = Math.min(low, bytes[at], bytes[at + 1], bytes[at + 2])
        high = Math.max(high, bytes[at], bytes[at + 1], bytes[at + 2])
      }
      const shade = (low + high) / 510
      glyph.grey = high >= low && high - low < 48 ? Qt.rgba(shade, shade, shade, 1) : null
    }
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
    visible: glyph.inked
    // It colours each pixel as far as that is light: all are made white first.
    contrast: -1
    brightness: 0.5
    colorization: 1.0
    colorizationColor: glyph.tint
  }
}
