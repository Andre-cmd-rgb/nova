import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons

// The hairline between two parts of a window, a panel's sections or a
// Section's rows, across or, <upright>, down the side of one: a whole number
// of the screen's pixels, as a control's border is, or one would be twice as
// wide as the next.
Rectangle {
  property color foreground: Commons.Color.foreground
  property bool upright: false
  property real strength: 0.12
  readonly property real _ratio: QsWindow.window?.devicePixelRatio || 1

  readonly property real _thin: Math.max(1, Math.round(_ratio)) / _ratio

  implicitWidth: upright ? _thin : Style.space(100)
  implicitHeight: upright ? Style.space(100) : _thin
  width: !upright && parent ? parent.width : implicitWidth
  height: upright && parent ? parent.height : implicitHeight
  color: Util.alpha(foreground, strength)
}
