import QtQuick
import qs.Commons
import qs.Commons as Commons

// A yes-or-no question over a menu-like surface (the menu, the clipboard),
// which keeps the keys and passes them to key(). <choice> is the answer lit,
// 0 Cancel, 1 <yes>; each asking starts on <startOn>. An answer sends kept()
// or confirmed(); Escape and a click beside the card keep. A key still held
// from what asked answers nothing.
Item {
  id: dialog

  property bool asking: false
  property string question: ""
  property string yes: "Confirm"
  property int choice: 1
  property int startOn: 1

  signal kept()
  signal confirmed()

  function _answer(which) { which === 1 ? confirmed() : kept() }

  // True for a key the question took.
  function key(event) {
    if (!asking) return false
    if (event.key === Qt.Key_Escape) kept()
    else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
      if (!event.isAutoRepeat) _answer(choice)
    } else if ([Qt.Key_Left, Qt.Key_Right, Qt.Key_Tab, Qt.Key_Backtab].includes(event.key)) choice = 1 - choice
    else return false
    return true
  }

  visible: asking
  onAskingChanged: if (asking) choice = startOn

  Accessible.role: Accessible.AlertMessage
  Accessible.name: question

  Rectangle {
    anchors.fill: parent
    color: Commons.Color.menu.scrim
    MouseArea { anchors.fill: parent; onClicked: dialog.kept() }
  }

  BorderSurface {
    id: card
    x: sharp((parent.width - width) / 2)
    y: sharp((parent.height - height) / 2)
    width: sharp(Math.min(parent.width - 2 * Style.spacing.xl, Style.space(360)))
    height: sharp(2 * padding + words.height + Style.spacing.huge + answers.height)
    padding: Style.spacing.xl
    radius: Style.cornerRadius
    color: Commons.Color.menu.background
    frame: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Style.normalBorderWidth)

    MouseArea { anchors.fill: parent }

    Text {
      id: words
      x: card.padding
      y: card.padding
      width: card.width - 2 * card.padding
      text: dialog.question
      textFormat: Text.PlainText
      // A long name in it leaves the answers in sight.
      wrapMode: Text.Wrap
      maximumLineCount: 6
      elide: Text.ElideRight
      color: Commons.Color.menu.text
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.title
    }

    Row {
      id: answers
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: card.padding
      spacing: Style.spacing.md

      Repeater {
        model: ["Cancel", dialog.yes]
        Button {
          required property string modelData
          required property int index
          text: modelData
          danger: index === 1
          edgeState: dialog.choice === index ? "focus" : "normal"
          foreground: Commons.Color.menu.text
          fontFamily: Style.font.menuFamily
          onHovered: isHovered => { if (isHovered) dialog.choice = index }
          onClicked: dialog._answer(index)
        }
      }
    }
  }
}
