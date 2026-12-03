import QtQuick
import QtQuick.Controls
import qs.Commons

// A tooltip in the theme's [tooltip] colours and border, for anything in a
// panel. It goes inside the item it explains, shown while the pointer is
// over that item:
//   PanelToolTip {
//     visible: pointer.containsMouse
//     text: "Forget network"
//   }
// Its card is ToolTipFace, the bar's tooltip's too. A <square> one
// (Button's) has no rounded corners and, where [tooltip] gives no border
// width, a border of at least a pixel.
ToolTip {
  id: tip

  property string fontFamily: Style.font.family
  property bool square: false

  delay: 400
  // The card holds its own padding and border.
  topPadding: 0
  rightPadding: 0
  bottomPadding: 0
  leftPadding: 0
  background: null
  contentItem: ToolTipFace {
    text: tip.text
    fontFamily: tip.fontFamily
    square: tip.square
  }
}
