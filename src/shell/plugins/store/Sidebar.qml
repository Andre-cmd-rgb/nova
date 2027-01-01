import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The App Center's pages, as Settings lists its own: one stop for Tab, and
// the arrows go through them.
Flickable {
  id: sidebar

  property var pages: []
  property string chosen: ""
  // A number beside a page: { id: number }, none for 0.
  property var counts: ({})

  signal picked(string id)

  contentHeight: entries.implicitHeight
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  activeFocusOnTab: true
  Accessible.role: Accessible.List
  Accessible.name: "Pages"

  TouchpadScroll { flickable: sidebar }

  Keys.onPressed: event => {
    var by = event.key === Qt.Key_Down ? 1 : event.key === Qt.Key_Up ? -1 : 0
    var to = pages[pages.findIndex(p => p.id === chosen) + by]
    if (by === 0 || !to) return
    event.accepted = true
    picked(to.id)
  }

  // The chosen entry in sight, in a window too short for them all.
  function reveal(item) {
    if (item.y < contentY) contentY = item.y
    else if (item.y + item.height > contentY + height) contentY = item.y + item.height - height
  }

  Column {
    id: entries
    width: parent.width
    spacing: Style.space(2)

    Repeater {
      model: sidebar.pages

      delegate: Item {
        id: entry
        required property var modelData
        readonly property bool selected: sidebar.chosen === modelData.id
        readonly property int count: sidebar.counts[modelData.id] || 0
        width: parent.width
        height: face.height + (modelData.group ? Style.space(14) : 0)
        onSelectedChanged: if (selected) Qt.callLater(sidebar.reveal, entry)

        Accessible.role: Accessible.ListItem
        Accessible.name: modelData.label + (count > 0 ? ", " + count : "")
        Accessible.selected: selected
        Accessible.focused: selected && sidebar.activeFocus
        Accessible.onPressAction: sidebar.picked(modelData.id)

        Rectangle {
          id: face
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: Math.max(Style.space(32), label.implicitHeight + Style.space(8))
          radius: Style.cornerRadius
          color: entry.selected ? Style.selectedFill : hover.hovered ? Style.hoverFill : "transparent"
          border.width: entry.selected && sidebar.activeFocus ? Math.max(1, Style.space(1)) : 0
          border.color: Commons.Color.accent

          HoverHandler { id: hover }
          TapHandler { onTapped: sidebar.picked(entry.modelData.id) }

          Text {
            id: glyph
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(18)
            text: entry.modelData.icon
            color: entry.selected ? Commons.Color.accent : Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.icon
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
          }
          Text {
            id: label
            anchors.left: glyph.right
            anchors.leftMargin: Style.space(10)
            anchors.right: badge.visible ? badge.left : parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: entry.modelData.label
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: entry.selected
            elide: Text.ElideRight
            textFormat: Text.PlainText
          }
          Rectangle {
            id: badge
            visible: entry.count > 0
            anchors.right: parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(height, number.implicitWidth + Style.space(10))
            height: number.implicitHeight + Style.space(4)
            radius: Style.cornerRadius > 0 ? height / 2 : 0
            color: Commons.Color.accent
            Text {
              id: number
              anchors.centerIn: parent
              text: String(entry.count)
              color: Commons.Color.background
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              textFormat: Text.PlainText
            }
          }
        }
      }
    }
  }
}
