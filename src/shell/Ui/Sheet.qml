import QtQuick
import qs.Commons
import qs.Commons as Commons

// A card over a window, which the rest waits behind: a question, a form.
// <title> and <text> head it, what it holds is its form, <actions> the
// buttons at its foot, Cancel first. Escape and a click beside it send
// canceled(); Return sends accepted(), unless a button has the focus or it is
// still held from what opened it. Tab stays among its controls, and closed, the
// focus goes back to where it was.
//
// A form taller than the window scrolls. The first field is to take the
// focus: <first>.
FocusScope {
  id: sheet

  property bool opened: false
  property string title: ""
  property string text: ""
  property Item first: null
  property real cardWidth: Style.spacing.sheetWidth
  default property alias content: form.data
  property alias actions: foot.data

  signal canceled()
  signal accepted()

  // A double click that opened it must not close it again.
  property real _openedAt: 0
  property Item _before: null

  function _holds(item) {
    for (; item; item = item.parent) if (item === card) return true
    return false
  }

  function _enter() {
    if (!opened || _holds(Window.activeFocusItem)) return
    const item = first || card.nextItemInFocusChain()
    if (_holds(item)) item.forceActiveFocus(Qt.TabFocusReason)
    else forceActiveFocus()
  }

  anchors.fill: parent
  z: 20
  visible: opened || back.opacity > 0
  enabled: opened

  onOpenedChanged: {
    if (opened) {
      _openedAt = Date.now()
      _before = Window.activeFocusItem
      Qt.callLater(_enter)
    } else if (_before) {
      _before.forceActiveFocus()
      _before = null
    }
  }

  Connections {
    target: sheet.opened ? sheet.Window.window : null
    function onActiveFocusItemChanged() { Qt.callLater(sheet._enter) }
  }

  // Nothing typed gets past it to the window behind.
  Keys.onPressed: event => {
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) return
    if (event.key === Qt.Key_Escape) canceled()
    else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !event.isAutoRepeat) accepted()
    event.accepted = true
  }

  Accessible.role: Accessible.Dialog
  Accessible.name: title
  Accessible.description: text

  Rectangle {
    id: back
    anchors.fill: parent
    color: Util.alpha(Commons.Color.background, 0.7)
    opacity: sheet.opened ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: sheet.opened ? Style.motion.enter : Style.motion.leave; easing.type: Easing.OutCubic } }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onClicked: if (Date.now() - sheet._openedAt > 500) sheet.canceled()
      onWheel: wheel => wheel.accepted = true
    }

    BorderSurface {
      id: card
      x: sharp((parent.width - width) / 2)
      y: sharp((parent.height - height) / 2)
      width: sharp(Math.min(parent.width - 2 * Style.spacing.xl, sheet.cardWidth))
      height: sharp(Math.min(parent.height - 2 * Style.spacing.xl, 2 * padding + head.height + body.contentHeight + foot.room))
      padding: Style.spacing.sheetPadding
      radius: Style.cornerRadius
      color: Commons.Color.background
      frame: Border.flat(Util.alpha(Commons.Color.foreground, 0.3), Style.normalBorderWidth)
      scale: sheet.opened ? 1 : 0.97
      Behavior on scale { NumberAnimation { duration: sheet.opened ? Style.motion.enter : Style.motion.leave; easing.type: Easing.OutCubic } }

      MouseArea { anchors.fill: parent }

      Column {
        id: head
        x: card.padding
        y: card.padding
        width: card.width - 2 * card.padding
        height: Style.onGrid(implicitHeight)
        spacing: Style.spacing.md
        bottomPadding: sheet.title !== "" || sheet.text !== "" ? Style.spacing.xl : 0

        Text {
          width: parent.width
          visible: text !== ""
          text: sheet.title
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.heading
          font.bold: true
        }

        Text {
          width: parent.width
          visible: text !== ""
          text: sheet.text
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Commons.Color.mutedText
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }

      Flickable {
        id: body
        x: card.padding
        y: head.y + head.height
        width: head.width
        height: card.height - y - foot.room - card.padding
        contentHeight: form.implicitHeight
        clip: contentHeight > height
        interactive: clip
        boundsBehavior: Flickable.StopAtBounds
        TouchpadScroll { z: -1; flickable: body }

        Column {
          id: form
          width: body.width
          spacing: Style.spacing.lg
        }
      }

      Row {
        id: foot
        readonly property real room: children.length > 0 ? height + (form.implicitHeight > 0 ? Style.spacing.huge : Style.spacing.md) : 0
        anchors.right: parent.right
        anchors.rightMargin: card.padding
        anchors.bottom: parent.bottom
        anchors.bottomMargin: card.padding
        spacing: Style.spacing.md
      }
    }
  }
}
