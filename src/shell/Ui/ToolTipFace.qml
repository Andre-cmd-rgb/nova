import QtQuick
import qs.Commons
import qs.Commons as Commons

// A tooltip's card, as big as its words: the words at the small body size,
// the controls' padding inside the theme's [tooltip] border, in its colours.
// PanelToolTip shows one for anything in a panel; the bar shows one in a
// window of its own (ScreenBar.qml), as a tooltip in the bar's window would
// be cut off at the bar's edge. A <square> one (Button's) has no rounded
// corners and, where [tooltip] gives no border width, a border of at least a
// pixel.
BorderSurface {
  id: face

  property string text: ""
  property string fontFamily: Style.font.family
  property bool square: false
  property alias horizontalAlignment: words.horizontalAlignment

  implicitWidth: inset.left + words.implicitWidth + inset.right
  implicitHeight: inset.top + words.implicitHeight + inset.bottom
  padX: Style.spacing.controlPaddingX
  padY: Style.spacing.controlPaddingY
  radius: square ? 0 : Style.cornerRadius
  color: Commons.Color.tooltip.background
  frame: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border,
    Math.max(square ? 1 : 0, Style.normalBorderWidth))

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
