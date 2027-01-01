import QtQuick
import qs.Commons
import qs.Commons as Commons

// The hairline between a panel's sections, or a Section's rows.
Rectangle {
  property color foreground: Commons.Color.foreground

  implicitWidth: Style.space(100)
  implicitHeight: 1
  width: parent ? parent.width : implicitWidth
  height: implicitHeight
  color: Util.alpha(foreground, 0.12)
}
