import QtQuick
import qs.Commons
import qs.Commons as Commons

// An app's initial on a tile, in the place of an icon it has not got or
// that will not draw: the App Center's (store/AppIcon.qml) and the menu's
// (menu/MenuRow.qml). The tile fills the icon's square but for a little at
// each side, as an icon theme's pictures leave; its corners are rounded where
// the theme rounds its own, square in a square theme. <name> is the app's.
Item {
  id: tile

  property string name: ""

  implicitWidth: Style.font.iconLarge
  implicitHeight: implicitWidth

  Rectangle {
    anchors.fill: parent
    anchors.margins: tile.width * 0.06
    radius: Style.cornerRadius > 0 ? width * 0.22 : 0
    color: Qt.alpha(Commons.Color.foreground, 0.08)

    Text {
      anchors.centerIn: parent
      text: tile.name.charAt(0).toUpperCase()
      color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.7)
      font.family: Style.font.family
      font.pixelSize: Math.round(tile.width * 0.42)
      font.bold: true
      textFormat: Text.PlainText
    }
  }
}
