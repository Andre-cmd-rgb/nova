import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons

// The hairline between a panel's sections, or a Section's rows: a whole number
// of the screen's pixels, as a control's border is, or one would be twice as
// wide as the next.
Rectangle {
  property color foreground: Commons.Color.foreground
  readonly property real _ratio: QsWindow.window?.devicePixelRatio || 1

  implicitWidth: Style.space(100)
  implicitHeight: Math.max(1, Math.round(_ratio)) / _ratio
  width: parent ? parent.width : implicitWidth
  height: implicitHeight
  color: Util.alpha(foreground, 0.12)
}
