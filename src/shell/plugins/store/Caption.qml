import QtQuick
import qs.Commons
import qs.Commons as Commons

// Small, quiet text: a summary under a name, a few words of status.
Text {
  readonly property color quiet: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)

  // The theme's red, moved toward the text until it reads at this size.
  function warning() {
    for (let x = 0; x < 1; x += 0.05) {
      const shade = Qt.tint(Commons.Color.urgent, Qt.alpha(Commons.Color.foreground, x))
      if (Util.contrast(shade, Commons.Color.background) >= 4.5) return shade
    }
    return Commons.Color.foreground
  }

  color: quiet
  font.family: Style.font.family
  font.pixelSize: Style.font.bodySmall
  wrapMode: Text.WordWrap
  textFormat: Text.PlainText
}
