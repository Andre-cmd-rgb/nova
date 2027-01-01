import QtQuick
import qs.Commons
import qs.Commons as Commons

// A calendar's row: a box in its colour, ticked while it is shown, and its
// name. Pressed, it is shown or hidden.
Line {
  id: line

  required property var entry
  required property var store
  // Room kept free at the row's end.
  property real spare: 0
  readonly property color hue: Commons.Color.hue(entry.color)

  width: parent ? parent.width : 0
  height: Style.space(28)
  name: entry.name
  onClicked: store.setCalendar(entry.id, "shown", !entry.shown)

  Accessible.role: Accessible.CheckBox
  Accessible.checkable: true
  Accessible.checked: entry.shown

  Rectangle {
    id: box
    x: Style.space(6)
    anchors.verticalCenter: parent.verticalCenter
    width: Style.space(16)
    height: width
    radius: Style.smallRadius
    color: line.entry.shown ? line.hue : "transparent"
    border.width: Style.space(2)
    border.color: line.hue

    Label {
      anchors.centerIn: parent
      visible: line.entry.shown
      text: "󰄬"
      color: Commons.Color.background
      font.pixelSize: Style.font.caption
    }
  }

  Label {
    anchors.left: box.right
    anchors.leftMargin: Style.space(8)
    anchors.right: parent.right
    anchors.rightMargin: line.spare + Style.space(4)
    anchors.verticalCenter: parent.verticalCenter
    text: line.entry.name + (line.entry.readOnly && line.entry.kind === "caldav" ? " (read-only)" : "")
    quiet: !line.entry.shown
    font.pixelSize: Style.font.bodySmall
  }
}
