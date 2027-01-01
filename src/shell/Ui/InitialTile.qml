import QtQuick
import qs.Commons
import qs.Commons as Commons

// An app's initial on a tile, in place of an icon it has not got or that will
// not draw. The tile leaves a little at each side, as icon themes do.
Item {
  id: tile

  property string name: ""

  implicitWidth: Style.font.iconLarge
  implicitHeight: implicitWidth

  Rectangle {
    id: face
    anchors.fill: parent
    anchors.margins: tile.width * 0.06
    radius: Style.cornerRadius > 0 ? width * 0.22 : 0
    color: Style.hoverFillFor(Commons.Color.foreground)

    Text {
      anchors.centerIn: parent
      // A whole character: an emoji is two of a string's.
      text: tile.name.trim() ? String.fromCodePoint(tile.name.trim().codePointAt(0)).toUpperCase() : ""
      color: Commons.Color.quieter(Commons.Color.foreground, Qt.tint(Commons.Color.background, face.color), 0.7)
      font.family: Style.font.family
      font.pixelSize: Math.max(1, Math.round(tile.width * 0.5))
      font.bold: true
      textFormat: Text.PlainText
    }
  }
}
