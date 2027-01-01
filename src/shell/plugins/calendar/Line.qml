import QtQuick
import qs.Commons
import qs.Ui

// A row that is pressed, by the pointer or by Return once Tab is on it.
// <name> is what a screen reader says.
Pressable {
  id: line

  property string name: ""
  readonly property bool under: hover.hovered

  tabStop: true
  radius: Style.smallRadius
  fillState: _pointer.pressed ? "pressed" : _ringed ? "focus" : under ? "hover-cursor" : ""
  edgeState: _ringed ? "focus" : ""

  Accessible.role: Accessible.Button
  Accessible.name: name
  Accessible.onPressAction: clicked()

  HoverHandler { id: hover }
}
