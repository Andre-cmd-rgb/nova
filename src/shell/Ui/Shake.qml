import QtQuick
import qs.Commons

// A shake of the head, for an answer that was wrong (a password): <target>'s
// <property>, an offset across, goes left, right, and back, in a seventh of
// a second. The polkit card and the prompts shake alike.
SequentialAnimation {
  id: shake

  property QtObject target: null
  property string property: "shake"
  readonly property real swing: Style.space(8)

  // style-values: a shake is quicker than any animation of Style.motion
  NumberAnimation { target: shake.target; property: shake.property; to: -shake.swing; duration: 35; easing.type: Easing.OutQuad }
  // style-values: as above
  NumberAnimation { target: shake.target; property: shake.property; to: shake.swing; duration: 50; easing.type: Easing.InOutQuad }
  // style-values: as above
  NumberAnimation { target: shake.target; property: shake.property; to: 0; duration: 55; easing.type: Easing.OutQuad }
}
