import QtQuick
import qs.Commons
import qs.Commons as Commons

// A page's name, and the larger of two sizes its parts have under it.
Text {
  property bool part: false

  color: Commons.Color.foreground
  font.family: Style.font.family
  font.pixelSize: part ? Style.font.heading : Style.font.display
  font.bold: true
  elide: Text.ElideRight
  textFormat: Text.PlainText
  Accessible.role: Accessible.Heading
  Accessible.name: text
}
