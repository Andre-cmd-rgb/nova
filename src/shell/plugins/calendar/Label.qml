import QtQuick
import qs.Commons
import qs.Commons as Commons

// Words in the calendar: never read as markup, cut with … where they do not
// fit, and <quiet> in the muted colour.
Text {
  property bool quiet: false

  textFormat: Text.PlainText
  color: quiet ? Commons.Color.mutedText : Commons.Color.foreground
  font.family: Style.font.family
  font.pixelSize: Style.font.body
  elide: Text.ElideRight
}
