import QtQuick
import qs.Commons
import qs.Commons as Commons

// A key as it is printed on the keyboard, for a shortcut's keys: Settings'
// Keyboard Shortcuts and the welcome's. <lit> draws it in the accent, as a key
// being typed for a new shortcut; <faded> dims it, as a shortcut turned off.
// A symbol alone (an arrow, a comma) is drawn a size larger, as a keyboard
// prints it, in a cap as tall as the others.
Rectangle {
  id: cap

  property string text: ""
  property bool lit: false
  property bool faded: false

  readonly property bool symbol: text.length === 1 && text.toUpperCase() === text.toLowerCase() && !/[0-9]/.test(text)

  width: Math.max(height, name.implicitWidth + Style.space(16))
  height: metrics.height + Style.space(10)
  // style-values: a key's picture is round as the key is, in a square theme too
  radius: Math.max(Style.space(4), Style.cornerRadius)
  color: lit ? Qt.alpha(Commons.Color.accent, 0.14) : Qt.alpha(Commons.Color.foreground, 0.06)
  border.width: 1
  border.color: lit ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.2)
  opacity: faded ? 0.45 : 1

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
    font.pixelSize: cap.symbol ? Math.round(Style.font.bodySmall * 1.5) : Style.font.bodySmall
    textFormat: Text.PlainText
  }
}
