import QtQuick
import qs.Commons
import qs.Commons as Commons

// A key as it is printed on the keyboard, for a shortcut. <lit> is a key
// being typed for a new one, <faded> one of a shortcut turned off. A symbol
// alone (an arrow) is drawn larger, as a keyboard prints it.
Rectangle {
  id: cap

  property string text: ""
  property bool lit: false
  property bool faded: false

  readonly property bool symbol: text.length === 1 && text.toUpperCase() === text.toLowerCase() && !/[0-9]/.test(text)

  width: Math.max(height, name.implicitWidth + Style.spacing.xl)
  height: Math.max(Style.space(24), metrics.height + Style.spacing.md)
  // style-values: a key's picture is round as the key is, in a square theme too
  radius: Style.space(6)
  color: lit ? Qt.alpha(Commons.Color.accent, 0.14) : Style.normalFillFor(Commons.Color.foreground)
  border.width: Style.normalBorderWidth
  border.color: lit ? Commons.Color.accent : Style.normalBorderFor(Commons.Color.foreground)
  opacity: faded ? Style.disabledOpacity : 1

  Accessible.role: Accessible.StaticText
  Accessible.name: text

  FontMetrics {
    id: metrics
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  Text {
    id: name
    anchors.centerIn: parent
    text: cap.text
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: cap.symbol ? Style.font.heading : Style.font.bodySmall
    textFormat: Text.PlainText
  }
}
