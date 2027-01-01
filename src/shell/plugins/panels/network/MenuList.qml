import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Ui

// A menu's rows, scrolling where the card has no room for them all. Every row
// is made, and stays while the menu is shut: it opens at once, as tall as it
// will be, and a row's open prompt keeps what was typed while it is scrolled
// out of sight.
Flickable {
  id: list

  property alias model: rows.model
  property alias delegate: rows.delegate

  contentWidth: width
  contentHeight: stack.height
  clip: true
  boundsBehavior: Flickable.StopAtBounds
  interactive: contentHeight > height
  ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

  // Scrolled as far as shows the whole of row <index>.
  function reveal(index) {
    const row = rows.itemAt(index)
    if (!row) return
    contentY = Math.min(row.y, Math.max(contentY, row.y + row.height - height))
  }

  Column {
    id: stack
    width: list.width
    spacing: Style.space(4)
    Repeater { id: rows }
  }

  TouchpadScroll { flickable: list }
}
