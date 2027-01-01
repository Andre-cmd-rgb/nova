import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons

// A line to type in: Qt Quick Controls' TextField with Nova's face. <tint> is
// its ink, <paper> what it sits on.
TextField {
  id: field

  property color tint: Commons.Color.foreground
  property color paper: Commons.Color.background
  property real padX: Style.spacing.controlPaddingX
  property real padY: Style.spacing.xs

  leftPadding: padX
  rightPadding: padX
  topPadding: padY
  bottomPadding: padY
  implicitHeight: Style.onGrid(Math.max(Style.spacing.controlHeight, contentHeight + 2 * padY))
  verticalAlignment: TextInput.AlignVCenter

  font.family: Style.font.family
  font.pixelSize: Style.font.body
  color: tint
  selectedTextColor: tint
  selectionColor: Style.selectionFill
  placeholderTextColor: Commons.Color.quieter(tint, Qt.tint(paper, Style.focusFillFor(tint)), 0.62)
  opacity: enabled ? 1 : Style.disabledOpacity

  Accessible.name: placeholderText

  cursorDelegate: Caret {}
  background: ControlFace {
    readonly property string look: field.activeFocus ? "focus" : field.hovered ? "hover-cursor" : "normal"
    tint: field.tint
    fillState: look
    edgeState: look
  }
}
