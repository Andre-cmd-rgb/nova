import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A key of the Calculator: a digit faint, a function a little stronger, an
// operator and = in the theme's accent. <flashed> is the keyboard pressing
// it, shown as a press; <lit> a switch that is on (2nd).
Button {
  id: key

  required property string label
  required property string kind
  property string name: label
  property bool flashed: false

  readonly property bool strong: kind === "operator" || kind === "equals"

  fontSize: Style.font.heading
  edgeState: _ringed ? "focus" : ""
  tint: strong ? Commons.Color.background : Commons.Color.foreground
  color: strong ? Commons.Color.accent
    : lit ? Style.selectedFillFor(tint, accent)
    : Util.alpha(Commons.Color.foreground, kind === "digit" ? 0.06 : 0.12)

  Accessible.role: Accessible.Button
  Accessible.name: name
  Accessible.onPressAction: clicked()

  // The pointer's and the press's light over the key's own colour.
  Rectangle {
    anchors.fill: parent
    radius: key.radius
    color: key._pointer.pressed || key.flashed ? Style.pressedFillFor(key.tint, key.accent)
      : key.hot ? Style.hoverFillFor(key.tint, key.accent) : "transparent"

    Behavior on color {
      ColorAnimation { duration: Style.motion.quick }
    }
  }

  Text {
    visible: !glyph.active
    anchors.fill: parent
    anchors.margins: Style.space(4)
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    text: key.label
    color: key.tint
    font.family: Style.font.family
    font.pixelSize: key.fontSize
    fontSizeMode: Text.Fit
    minimumPixelSize: Style.font.caption
    textFormat: Text.PlainText
  }

  // An icon (Delete's), which the font draws to the right of its cell's middle.
  Loader {
    id: glyph
    anchors.fill: parent
    active: key.label.codePointAt(0) > 0xffff
    sourceComponent: CentredGlyph {
      text: key.label
      color: key.tint
      fontSize: key.fontSize
    }
  }
}
