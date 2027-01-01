import QtQuick
import QtQuick.Controls as Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The notes of an item: lines of text, on the face of the kit's text field.
Controls.TextArea {
  id: root

  font.family: Style.font.family
  font.pixelSize: Style.font.body
  color: Commons.Color.foreground
  selectionColor: Style.selectionFill
  selectedTextColor: Commons.Color.foreground
  placeholderTextColor: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.62)
  wrapMode: TextEdit.Wrap
  leftPadding: face.inset.left
  rightPadding: face.inset.right
  topPadding: face.inset.top
  bottomPadding: face.inset.bottom

  cursorDelegate: Caret {}

  Accessible.name: placeholderText
  // Tab goes on to the next field, as everywhere.
  Keys.priority: Keys.BeforeItem
  Keys.onTabPressed: nextItemInFocusChain(true).forceActiveFocus(Qt.TabFocusReason)
  Keys.onBacktabPressed: nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason)

  background: BorderSurface {
    id: face
    readonly property string look: root.activeFocus ? "focus" : root.hovered ? "hover-cursor" : "normal"
    color: Style.fill(look, Commons.Color.foreground, Commons.Color.accent)
    frame: Border.controlSpec(look, Commons.Color.foreground, Commons.Color.accent)
    padX: Style.spacing.controlPaddingX
    padY: Style.spacing.inputPaddingY
    radius: Style.cornerRadius
  }
}
