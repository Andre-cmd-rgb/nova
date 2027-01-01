import QtQuick
import qs.Commons
import qs.Commons as Commons

// A tooltip's card, as big as its words: PanelToolTip's in a panel, and the
// bar's in a window of its own (ScreenBar.qml), as one in the bar's window
// would be cut off at the bar's edge.
BorderSurface {
  id: face

  property string text: ""
  property string fontFamily: Style.font.family
  property alias horizontalAlignment: words.horizontalAlignment

  implicitWidth: inset.left + words.implicitWidth + inset.right
  implicitHeight: inset.top + words.implicitHeight + inset.bottom
  padX: Style.spacing.md
  padY: Style.spacing.xs
  radius: Style.cornerRadius > 0 ? Style.space(6) : 0
  color: Commons.Color.tooltip.background
  frame: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border, Style.normalBorderWidth)

  Text {
    id: words
    x: face.inset.left
    y: face.inset.top
    width: Math.max(0, face.width - face.inset.left - face.inset.right)
    height: Math.max(0, face.height - face.inset.top - face.inset.bottom)
    verticalAlignment: Text.AlignVCenter
    text: face.text
    textFormat: Text.PlainText
    color: Commons.Color.tooltip.text
    font.family: face.fontFamily
    font.pixelSize: Style.font.bodySmall
  }
}
