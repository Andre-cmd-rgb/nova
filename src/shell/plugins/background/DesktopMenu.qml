import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What a right click on the empty desktop opens, where the pointer is. A
// window of its own, over the whole screen: the background under it draws
// nothing. The arrows, Return and Escape work it, and a click beside it closes
// it. Made for one click, it is <gone> once it has faded.
PanelWindow {
  id: menu
  contentItem { x: Style.nudge; y: Style.nudge }

  // The screen, and where on it was clicked.
  required property var place
  // { glyph, label, run }, from the top.
  required property var entries

  signal gone()

  readonly property alias card: card
  readonly property alias rows: rows
  property int cursor: -1
  property bool open: false
  property bool closing: false

  function close() {
    if (closing) return
    closing = true
    open = false
    if (card.opacity === 0) gone()
  }

  function choose(entry) {
    if (closing) return
    Quickshell.execDetached(entry.run)
    close()
  }

  function step(by) {
    cursor = cursor < 0 ? (by > 0 ? 0 : entries.length - 1) : (cursor + by + entries.length) % entries.length
  }

  // From <at> on, or back from it where the screen ends too soon.
  function start(at, size, length) {
    const gap = Style.gapsOut
    return Style.onPixel(at + size + gap > length ? Math.max(gap, Math.min(length - gap, at) - size) : Math.max(gap, at), devicePixelRatio)
  }

  screen: place.screen
  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "nova-keyboard-panel"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: closing ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive
  onClosed: gone()

  Component.onCompleted: {
    open = true
    Qt.callLater(() => keys.forceActiveFocus())
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onPressed: menu.close()
  }

  PopupFace {
    id: card
    x: menu.start(menu.place.x, width, menu.place.screen.width)
    y: menu.start(menu.place.y, height, menu.place.screen.height)
    width: Style.space(200)
    height: rows.implicitHeight + verticalInset
    padding: Style.space(6)
    shown: menu.open
    onOpacityChanged: if (menu.closing && opacity === 0) menu.gone()

    Accessible.role: Accessible.PopupMenu
    Accessible.name: "Desktop"

    Item {
      id: keys
      anchors.fill: parent
      focus: true
      Keys.onPressed: event => {
        event.accepted = true
        switch (event.key) {
        case Qt.Key_Escape: return menu.close()
        case Qt.Key_Up:
        case Qt.Key_Backtab: return menu.step(-1)
        case Qt.Key_Down:
        case Qt.Key_Tab: return menu.step(1)
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space: if (menu.cursor >= 0) menu.choose(menu.entries[menu.cursor])
        }
      }

      Column {
        id: rows
        width: parent.width

        Repeater {
          model: menu.entries

          CursorSurface {
            id: row
            required property var modelData
            required property int index

            width: rows.width
            height: Style.spacing.popupRowHeight
            hasCursor: menu.cursor === index
            foreground: Commons.Color.popups.text

            Accessible.role: Accessible.MenuItem
            Accessible.name: modelData.label
            Accessible.onPressAction: menu.choose(modelData)

            CentredGlyph {
              id: mark
              x: Style.space(8)
              width: Style.space(16)
              height: parent.height
              text: row.modelData.glyph
              fontSize: Style.font.icon
              color: Commons.Color.popups.text
            }

            Text {
              x: mark.x + mark.width + Style.space(8)
              width: parent.width - x - Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: row.modelData.label
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: Commons.Color.popups.text
              font { family: Style.font.family; pixelSize: Style.font.body }
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onPositionChanged: menu.cursor = row.index
              onExited: if (menu.cursor === row.index) menu.cursor = -1
              onClicked: menu.choose(row.modelData)
            }
          }
        }
      }
    }
  }
}
