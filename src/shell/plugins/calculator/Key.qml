import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A key of the Calculator: a digit faint, a function a little stronger, an
// operator and = in the theme's accent. <flashed> is the keyboard pressing
// it, shown as a press; <lit> a switch that is on (2nd).
Pressable {
  id: key

  required property string label
  required property string kind
  property string name: label
  property bool lit: false
  property bool flashed: false
  property real fontSize: Style.font.heading

  readonly property bool strong: kind === "operator" || kind === "equals"

  edgeState: _ringed ? "focus" : ""
  tint: strong ? Commons.Color.background : Commons.Color.foreground
  color: strong ? Commons.Color.accent
    : lit ? fillOf("selected")
    : Util.alpha(Commons.Color.foreground, kind === "digit" ? 0.06 : 0.12)

  Accessible.role: Accessible.Button
  Accessible.name: name
  Accessible.onPressAction: clicked()

  // The pointer's and the press's light over the key's own colour.
  Rectangle {
    anchors.fill: parent
    radius: key.radius
    color: key._pointer.pressed || key.flashed ? key.fillOf("pressed") : key._pointer.containsMouse ? key.fillOf("hover-cursor") : "transparent"

    Behavior on color {
      ColorAnimation { duration: Style.motion.quick }
    }
  }

  Text {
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
}
