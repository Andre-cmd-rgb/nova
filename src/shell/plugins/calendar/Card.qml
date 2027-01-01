import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A card over the window, which the rest waits behind: <title>, what it
// holds, scrolled where the window is too low for it, and its <buttons>.
FocusScope {
  id: root

  property bool opened: false
  property string title: ""
  property real cardWidth: Style.space(440)
  default property alias content: form.data
  property alias buttons: answers.data
  signal canceled()

  // The second click of a double click on an item is not one on the scrim,
  // which would close the sheet again.
  property real openedAt: 0
  onOpenedChanged: if (opened) {
    openedAt = Date.now()
    forceActiveFocus()
  }

  anchors.fill: parent
  z: 20
  enabled: opened
  visible: opened || opacity > 0
  opacity: opened ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: root.opened ? Style.motion.pop : Style.motion.quick; easing.type: Easing.OutCubic } }

  // No key gets past it to the calendar behind, but Tab.
  Keys.onPressed: function (event) {
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) return
    if (event.key === Qt.Key_Escape) root.canceled()
    event.accepted = true
  }

  // A field reached with Tab, scrolled into view.
  readonly property Item focused: opened && Window.window ? Window.window.activeFocusItem : null
  onFocusedChanged: {
    for (var up = focused; up && up !== form; up = up.parent) {}
    if (!up) return
    var y = focused.mapToItem(form, 0, 0).y
    if (y < scroll.contentY || y + focused.height > scroll.contentY + scroll.height)
      scroll.contentY = Math.max(0, Math.min(scroll.contentHeight - scroll.height, y - Style.space(8)))
  }

  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(Commons.Color.background, 0.7)
  }
  MouseArea {
    anchors.fill: parent
    onClicked: if (Date.now() - root.openedAt > 500) root.canceled()
    onWheel: function (wheel) { wheel.accepted = true }
  }

  BorderSurface {
    id: card
    readonly property real room: root.height - Style.space(32) - inset.top - inset.bottom - heading.height - answers.height - 2 * Style.space(16)
    anchors.centerIn: parent
    scale: 0.97 + 0.03 * root.opacity
    width: Math.min(parent.width - Style.space(32), root.cardWidth)
    height: inset.top + heading.height + scroll.height + answers.height + 2 * Style.space(16) + inset.bottom
    padding: Style.space(20)
    color: Commons.Color.background
    frame: Border.flat(Commons.Color.accent, Style.normalBorderWidth)
    radius: Style.cornerRadius

    MouseArea { anchors.fill: parent }

    Words {
      id: heading
      x: card.inset.left
      y: card.inset.top
      width: card.width - card.inset.left - card.inset.right
      text: root.title
      font.pixelSize: Style.font.heading
      font.bold: true
    }
    Flickable {
      id: scroll
      anchors.top: heading.bottom
      anchors.topMargin: Style.space(16)
      x: card.inset.left
      width: heading.width
      height: Math.min(form.implicitHeight, Math.max(Style.space(40), card.room))
      contentHeight: form.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      interactive: contentHeight > height
      clip: interactive

      TouchpadScroll { z: -1; flickable: scroll }

      Column {
        id: form
        width: scroll.width
        spacing: Style.space(12)
      }
    }
    Item {
      id: answers
      anchors.top: scroll.bottom
      anchors.topMargin: Style.space(16)
      x: card.inset.left
      width: heading.width
      height: childrenRect.height
    }
  }
}
