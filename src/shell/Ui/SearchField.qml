import QtQuick
import qs.Commons
import qs.Commons as Commons

// A field to search in: a TextField with a lens before the words and, once
// there are any, a button that clears them, as Escape does; both are heard as
// textEdited(), like typing. An Escape with nothing typed goes on to what holds
// the field.
TextField {
  id: field

  function _erase() {
    clear()
    textEdited()
  }

  placeholderText: "Search"
  leftPadding: padX + lens.width + Style.spacing.controlGap
  rightPadding: eraser.visible ? eraser.width + 2 * Style.spacing.xxs : padX
  Accessible.searchEdit: true

  Keys.onEscapePressed: event => {
    event.accepted = text !== ""
    if (event.accepted) _erase()
  }

  Text {
    id: lens
    x: field.padX
    anchors.verticalCenter: parent.verticalCenter
    text: "\u{F0349}"
    textFormat: Text.PlainText
    color: field.placeholderTextColor
    font.family: Style.font.family
    font.pixelSize: Style.font.icon
  }

  PanelActionButton {
    id: eraser
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.xxs
    anchors.verticalCenter: parent.verticalCenter
    visible: field.text !== ""
    iconText: "\u{F0156}"
    tooltipText: "Clear"
    foreground: field.tint
    onClicked: {
      field._erase()
      field.forceActiveFocus()
    }
  }
}
