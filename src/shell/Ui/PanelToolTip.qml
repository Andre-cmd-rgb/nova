import QtQuick
import QtQuick.Controls
import qs.Commons

// A tooltip for anything in a panel or a window, inside the item it explains
// and shown while the pointer is over that.
ToolTip {
  id: tip

  property string fontFamily: Style.font.family

  delay: 500
  padding: 0
  background: null
  enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Style.motion.quick } }
  exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: Style.motion.quick } }
  contentItem: ToolTipFace {
    text: tip.text
    fontFamily: tip.fontFamily
  }
}
