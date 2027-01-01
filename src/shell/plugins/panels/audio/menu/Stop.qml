import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A row of a quick menu that the cursor stops on: lit while the cursor is on
// it, and scrolled into view as it lands there.
CursorSurface {
  id: stop

  required property QuickMenu menu
  // Its name among the cursor's stops.
  property string place: ""

  width: parent ? parent.width : implicitWidth
  foreground: Commons.Color.popups.text
  hasCursor: menu.cursor.on(place)
  // Not under the pointer: a row at the edge would move away from it.
  onHasCursorChanged: if (hasCursor && !hover.hovered) menu.reveal(stop)

  HoverHandler {
    id: hover
    onHoveredChanged: if (hovered) stop.menu.cursor.point(stop.place)
  }
}
