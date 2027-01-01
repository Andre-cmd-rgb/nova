import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Ui

// A quick menu's card: its sections in a column, which scrolls where it is
// taller than the screen lets it be, and the keys: up and down move the
// <cursor>, left and right are moved() on the stop it is on, Return and Space
// pressed(), and any other letter struck().
PanelSurface {
  id: menu

  required property MenuCursor cursor
  default property alias sections: sheet.data
  // A field in the menu has the keys.
  property alias typing: handler.typing

  signal moved(int dx)
  signal pressed()
  signal struck(string letter)

  keys: handler
  wantHeight: sheet.implicitHeight
  onOpenChanged: if (open) view.contentY = 0

  // The keys back from a field.
  function listen() {
    handler.forceActiveFocus()
  }

  // <item> scrolled into view, clear of the edge.
  function reveal(item) {
    const gap = Style.space(8)
    const top = item.mapToItem(sheet, 0, 0).y - gap
    const bottom = top + item.height + 2 * gap
    if (top < view.contentY) view.contentY = Math.max(0, top)
    else if (bottom > view.contentY + view.height) view.contentY = Math.max(0, Math.min(bottom, view.contentHeight) - view.height)
  }

  PanelKeys {
    id: handler
    anchors.fill: parent
    panel: menu.host
    onStepped: (dx, dy) => {
      if (dy !== 0 || !menu.cursor.shown) menu.cursor.move(dy)
      else menu.moved(dx)
    }
    onActivated: if (menu.cursor.shown) menu.pressed()
    onStruck: letter => menu.struck(letter.toLowerCase())

    Flickable {
      id: view
      anchors.fill: parent
      clip: true
      contentWidth: width
      contentHeight: sheet.implicitHeight
      interactive: contentHeight > height
      boundsBehavior: Flickable.StopAtBounds
      ScrollBar.vertical: ScrollBar { policy: view.interactive ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

      Column {
        id: sheet
        width: view.width
        spacing: Style.spacing.panelGap
      }

      TouchpadScroll { z: -1; flickable: view }
    }
  }
}
