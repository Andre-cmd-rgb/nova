import QtQuick
import qs.Commons
import qs.Commons as Commons

// A row of a window's sidebar: a page with its icon and, where it has any, a
// <count> of what waits there; or, without an icon, what a search found on the
// page above it, with a quieter <hint>.
Item {
  id: row

  property string icon: ""
  property string label: ""
  property string hint: ""
  property int count: 0
  property bool selected: false
  property bool focused: false
  // It starts a group, a little way from the row before.
  property bool gap: false

  signal clicked()

  width: parent ? parent.width : implicitWidth
  implicitHeight: face.height + (gap ? Style.spacing.lg : 0)
  Accessible.role: Accessible.ListItem
  Accessible.name: label + (count > 0 ? ", " + count : "")
  Accessible.selected: selected
  Accessible.focused: focused
  Accessible.onPressAction: clicked()

  Rectangle {
    id: face
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    height: Math.max(row.icon ? Style.spacing.rowHeight : Style.spacing.controlHeight, words.implicitHeight + Style.spacing.md)
    radius: Style.cornerRadius
    color: row.selected ? Qt.alpha(Commons.Color.accent, 0.16) : pointer.hovered ? Style.normalFillFor(Commons.Color.foreground) : "transparent"
    border.width: row.focused ? Style.focusBorderWidth : 0
    border.color: Commons.Color.accent

    HoverHandler { id: pointer }
    TapHandler { onTapped: row.clicked() }

    // Centred on its ink: a glyph's cell leaves some of them to one side.
    CentredGlyph {
      id: glyph
      anchors { left: parent.left; leftMargin: Style.spacing.md; verticalCenter: parent.verticalCenter }
      width: Style.space(20)
      height: width
      text: row.icon
      color: row.selected ? Commons.Color.accent : Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.75)
      fontSize: Style.font.icon
    }

    Column {
      id: words
      anchors { left: glyph.right; leftMargin: Style.spacing.md; right: badge.visible ? badge.left : parent.right; rightMargin: Style.spacing.md; verticalCenter: parent.verticalCenter }

      Text {
        width: parent.width
        text: row.label
        color: Commons.Color.foreground
        font.family: Style.font.words
        font.pixelSize: Style.font.body
        font.weight: row.selected && row.icon !== "" ? Font.DemiBold : Font.Medium
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }

      Text {
        width: parent.width
        visible: text !== ""
        text: row.hint
        color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.6)
        font.family: Style.font.words
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }
    }

    Rectangle {
      id: badge
      visible: row.count > 0
      anchors { right: parent.right; rightMargin: Style.spacing.md; verticalCenter: parent.verticalCenter }
      width: Math.max(height, number.implicitWidth + Style.spacing.md)
      height: number.implicitHeight + Style.spacing.xs
      radius: Style.cornerRadius > 0 ? height / 2 : 0
      color: Commons.Color.accent

      Text {
        id: number
        anchors.centerIn: parent
        text: String(row.count)
        color: Commons.Color.background
        font.family: Style.font.words
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        textFormat: Text.PlainText
      }
    }
  }
}
