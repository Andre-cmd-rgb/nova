import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of Settings' sidebar: a page, with its icon, or under one what a
// search found on it, with a quieter <hint>.
Item {
  id: row

  property string icon: ""
  property string label: ""
  property string hint: ""
  property bool selected: false
  property bool focused: false
  // It starts a group, a little way from the row before.
  property bool gap: false

  signal clicked()

  implicitHeight: face.height + (gap ? Style.space(14) : 0)
  Accessible.role: Accessible.ListItem
  Accessible.name: label
  Accessible.selected: selected
  Accessible.focused: focused
  Accessible.onPressAction: clicked()

  Rectangle {
    id: face
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    height: Math.max(Style.space(row.icon ? 32 : 28), words.implicitHeight + Style.space(8))
    radius: Style.cornerRadius
    color: row.selected ? Style.selectedFill : pointer.hovered ? Style.hoverFill : "transparent"
    border.width: row.focused ? Style.chosenBorderWidth : 0
    border.color: Commons.Color.accent

    HoverHandler { id: pointer }
    TapHandler { onTapped: row.clicked() }

    // Centred on its ink: a glyph's cell leaves some of them to one side.
    CentredGlyph {
      anchors { left: parent.left; leftMargin: Style.space(10); verticalCenter: parent.verticalCenter }
      width: Style.space(18)
      height: width
      text: row.icon
      color: row.selected ? Commons.Color.accent : Commons.Color.foreground
      fontSize: Style.font.icon
    }

    Column {
      id: words
      anchors { left: parent.left; leftMargin: Style.space(38); right: parent.right; rightMargin: Style.space(8); verticalCenter: parent.verticalCenter }

      Text {
        width: parent.width
        text: row.label
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: row.selected && row.icon !== ""
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }

      Caption {
        width: parent.width
        visible: text !== ""
        text: row.hint
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
      }
    }
  }
}
