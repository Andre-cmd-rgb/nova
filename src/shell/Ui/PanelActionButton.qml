import QtQuick
import qs.Commons
import qs.Commons as Commons

// A small square button at the end of a panel's row: forget a network, unpair
// a device. Its <tooltipText> is its name. The row it sits in has the panel's
// cursor; where it is the cursor's target itself, the panel sets <hasCursor>
// and follows the pointer through hovered().
Pressable {
  id: action

  property color foreground: Commons.Color.foreground

  tint: foreground
  fillState: !enabled ? "" : _pointer.pressed ? "pressed" : _pointer.containsMouse || hasCursor || _ringed ? "hover-cursor" : ""
  edgeState: _ringed ? "focus" : ""
  implicitWidth: implicitHeight
  implicitHeight: Math.max(Style.space(24), Style.font.icon + Style.spacing.md)

  Connections {
    target: action._pointer
    function onContainsMouseChanged() { action.hovered(action._pointer.containsMouse) }
  }

  CentredGlyph {
    anchors.fill: parent
    text: action.iconText
    color: action.foreground
    fontFamily: action.fontFamily
    fontSize: Style.font.icon
  }
}
