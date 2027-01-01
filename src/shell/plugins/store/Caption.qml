import QtQuick
import qs.Commons
import qs.Commons as Commons

// Small, quiet text: a summary under a name, a few words of status.
Text {
  readonly property color quiet: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)

  color: quiet
  font.family: Style.font.family
  font.pixelSize: Style.font.bodySmall
  wrapMode: Text.WordWrap
  textFormat: Text.PlainText
}
