import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A pane at a side of the window: beside the calendar where that leaves it
// room enough, and over it otherwise, sliding in from its side.
Item {
  id: pane

  required property var calendar
  property bool shown: false
  property bool over: false
  property bool atRight: false
  default property alias content: body.data

  // The width it takes from the calendar.
  readonly property real taken: shown && !over ? width : 0
  property real open: shown ? 1 : 0
  Behavior on open {
    enabled: pane.over
    NumberAnimation { duration: pane.shown ? Style.motion.pop : Style.motion.quick; easing.type: Easing.OutCubic }
  }

  x: (parent ? parent.width - width : 0) * (atRight ? 1 : 0) + (atRight ? 1 : -1) * (1 - open) * width
  z: over ? 15 : 0
  // A task dragged out of it is still held by it, out of sight.
  visible: open > 0 || calendar.dragging
  enabled: shown || calendar.dragging

  Rectangle {
    id: body
    anchors.fill: parent
    color: Qt.tint(Commons.Color.background, Qt.alpha(Commons.Color.foreground, 0.03))
  }
  PanelSeparator {
    upright: true
    x: pane.atRight ? 0 : parent.width - width
  }
}
