import QtQuick

// The keyboard of a bar panel, wrapped round its content. Escape closes <panel>,
// Tab and Shift+Tab go to the panel beside it on the bar, and the rest is the
// panel's, which keeps its own cursor:
//   stepped(dx, dy) an arrow, or h, j, k, l
//   activated(key) Return, Enter or Space
//   erased()       x
//   struck(text)   any other character, which also goes on to the focus
//
// It hears the keys before the item with the focus. A panel with a field to type
// in sets <typing> while it shows, and every key goes to the focus. Closed for
// another panel, it still has the keyboard until that one is on screen: what is
// pressed then is for that one.
Item {
  id: keys

  property Item panel: null
  property bool typing: false

  signal stepped(int dx, int dy)
  signal activated(int key)
  signal erased()
  signal struck(string text)

  // h, j, k and l, as the arrows.
  readonly property var _vim: ({ h: [-1, 0], j: [0, 1], k: [0, -1], l: [1, 0] })

  readonly property bool closed: !!panel && panel.opened === false

  focus: true
  Keys.priority: Keys.BeforeItem
  Keys.forwardTo: closed && panel.bar?.popupSurface?.keys ? [panel.bar.popupSurface.keys] : []
  Keys.onPressed: event => {
    if (typing && !closed) return
    event.accepted = true
    if (closed) return
    const vim = _vim[event.text]
    switch (event.key) {
    case Qt.Key_Escape: if (panel) panel.close(); return
    case Qt.Key_Backtab: if (panel) panel.switchPanel(-1); return
    case Qt.Key_Tab: if (panel) panel.switchPanel(event.modifiers & Qt.ShiftModifier ? -1 : 1); return
    case Qt.Key_Return:
    case Qt.Key_Enter:
    case Qt.Key_Space: activated(event.key); return
    case Qt.Key_Left: stepped(-1, 0); return
    case Qt.Key_Right: stepped(1, 0); return
    case Qt.Key_Up: stepped(0, -1); return
    case Qt.Key_Down: stepped(0, 1); return
    }
    if (vim) stepped(vim[0], vim[1])
    else if (event.text === "x" || event.text === "X") erased()
    else {
      event.accepted = false
      if (event.text.length === 1) struck(event.text)
    }
  }
}
