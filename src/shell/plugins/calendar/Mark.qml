import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// An event or a task on the calendar, as a chip (Chip.qml) or a box in the
// hours (EventBox.qml): a click opens it, a drag carries it (Panel.qml), and
// with Tab on it Return opens it, Space ticks a task and Delete deletes it.
Rectangle {
  id: mark

  required property var occ
  required property var calendar
  // The day it is shown on: one over several days moves by as many as this
  // day of it is dragged.
  property real day: 0
  // Room at the left and at the bottom that takes clicks of its own.
  property real before: 0
  property real under: 0

  readonly property var item: occ.item
  readonly property bool isTask: item.kind === "task"
  readonly property string title: item.title || (isTask ? "Task" : "Event")
  readonly property color tint: calendar.colorOf(item)
  readonly property bool hot: hover.hovered
  readonly property bool dragged: calendar.dragging && calendar.dragOcc !== null && calendar.dragOcc.uid === occ.uid &&
    calendar.dragOcc.instance === occ.instance && calendar.dragOcc.item.calendar === item.calendar

  color: "transparent"
  opacity: dragged ? 0.4 : 1
  activeFocusOnTab: true

  Accessible.role: isTask ? Accessible.CheckBox : Accessible.Button
  Accessible.checked: item.done
  Accessible.name: title + ", " + calendar.when(occ)
  Accessible.onPressAction: calendar.openItem(occ)

  Keys.onPressed: function (event) {
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return
    if (event.key === Qt.Key_Space && isTask) calendar.toggleTask(item)
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) calendar.openItem(occ)
    else if (event.key === Qt.Key_Delete && !item.readOnly) calendar.deleteItem(occ)
    else return
    event.accepted = true
  }

  HoverHandler { id: hover }

  Rectangle {
    anchors.fill: parent
    z: 2
    visible: mark.activeFocus
    radius: mark.radius
    color: "transparent"
    border.width: Style.space(2)
    border.color: Commons.Color.foreground
  }

  MouseArea {
    anchors.fill: parent
    anchors.leftMargin: mark.before
    anchors.bottomMargin: mark.under
    z: 1
    preventStealing: true
    cursorShape: Qt.PointingHandCursor
    property point pressedAt
    onPressed: function (mouse) {
      pressedAt = mapToItem(mark, mouse.x, mouse.y)
      mark.calendar.refused = null
      mark.calendar.focusKeys()
    }
    onPositionChanged: function (mouse) {
      if (mark.calendar.refused === mark) return
      var at = mapToItem(mark, mouse.x, mouse.y)
      if (!mark.calendar.dragging && Math.abs(at.x - pressedAt.x) + Math.abs(at.y - pressedAt.y) > Style.space(6))
        mark.calendar.beginDrag(mark.occ, mark, pressedAt, mark.day)
      if (mark.calendar.dragging) mark.calendar.moveDrag(mapToItem(mark.calendar.content, mouse.x, mouse.y))
    }
    onReleased: {
      if (mark.calendar.refused === mark) mark.calendar.refused = null
      else if (mark.calendar.dragging) mark.calendar.endDrag()
      else mark.calendar.openItem(mark.occ)
    }
    onCanceled: mark.calendar.cancelDrag()
  }

  // Made again under the pointer when the calendar changes on disk: the
  // release would never come.
  Component.onDestruction: if (calendar.dragSource === mark) calendar.cancelDrag()
}
