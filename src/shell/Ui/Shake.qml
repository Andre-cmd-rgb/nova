import QtQuick
import qs.Commons

// A shake of the head, for a wrong password: <target>'s <property>, an offset
// across, goes left, right and back.
SequentialAnimation {
  id: shake

  property QtObject target: null
  property string property: "shake"
  readonly property real swing: Style.motion.reduced ? 0 : Style.space(8)

  component Swing: NumberAnimation { target: shake.target; property: shake.property; easing.type: Easing.InOutQuad }

  // style-values: a shake is quicker than any animation of Style.motion
  Swing { to: -shake.swing; duration: 35 }
  Swing { to: shake.swing; duration: 50 }
  Swing { to: 0; duration: 55 }
}
