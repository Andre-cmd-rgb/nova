import QtQuick
import qs.Ui
import "../audio/menu"

// The cursor of a menu of MenuRows: <aside> while it is on the small button at
// the end of its row, and the pointer's only as that really moves <within> the
// menu, not as rows slide under it.
MenuCursor {
  id: cursor

  required property Item within
  property bool aside: false
  // While the pointer moves it: that is on the row already, which stays put.
  property bool led: false
  readonly property PointerMoveGate gate: PointerMoveGate { within: cursor.within }

  // The pointer, at <at> on <item>: the row <stop>, or its button.
  function follow(stop, item, at, onButton) {
    if (!gate.moved(item, at)) return
    led = true
    point(stop)
    led = false
    aside = onButton
  }

  onAtChanged: aside = false
  onShownChanged: if (!shown) gate.rowsMoved()
}
