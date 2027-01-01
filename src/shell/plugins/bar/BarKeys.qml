import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The bar without a pointer (Super+B): a cursor on the first button of the
// right section, on the focused screen. Left, Right and Tab take it along the
// bar, past what shows only while the pointer is there too, and a card says
// what it is on. Return clicks that, Down opens its panel or its menu, and
// Escape gives the keys back to the window that had them.
Panel {
  id: walk

  // The button the cursor is on; one that goes takes the cursor along.
  property Item at: null
  readonly property Item lit: opened ? at : null
  readonly property bool there: !!at && at.visible && at.pressable
  onThereChanged: if (!there) close()

  // The buttons of the bar that <slot> is on, from left to right.
  function buttonsBeside(slot) {
    const x = button => button.mapToItem(null, 0, 0).x
    return bar.buttons.filter(button => button.visible && button.enabled && button.pressable && bar.inWindow(button, slot.QsWindow.window))
      .sort((a, b) => x(a) - x(b))
  }

  function slotOf(button) {
    let item = button
    while (item && !bar.slots.includes(item)) item = item.parent
    return item
  }

  function open() {
    const drawn = bar.slots.filter(slot => slot.drawn)
    const all = drawn.length > 0 ? buttonsBeside(drawn.find(slot => slot.screenName === bar.focusedScreen) ?? drawn[0]) : []
    if (all.length === 0) return
    at = all.find(button => slotOf(button)?.section === "right") ?? all[all.length - 1]
    opened = true
  }

  function switchPanel(by) {
    const all = buttonsBeside(at)
    at = all[(all.indexOf(at) + by + all.length) % all.length]
  }

  // A panel that opens takes this card's place, and so does an app's menu, but
  // only once the app has said what is in it: the keys are here until then.
  function press(which) {
    const widget = slotOf(at)?.widget
    if (widget?.menuOpen) return
    at.click(which)
    if (bar.popup === walk && !widget?.menuOpen) close()
  }

  function descend() {
    if (at.menuClick) press(at.menuClick)
    else if (bar.isPanel(slotOf(at)?.widget)) press(Qt.LeftButton)
  }

  PanelSurface {
    host: walk
    widget: walk.at
    keys: hands
    padding: Style.space(8)
    wantWidth: Math.min(Style.space(380), Math.ceil(name.implicitWidth) + 2 * (padding + Style.surfaceBorderWidth))
    wantHeight: name.implicitHeight

    PanelKeys {
      id: hands
      anchors.fill: parent
      panel: walk
      onStepped: (dx, dy) => {
        if (dx !== 0) walk.switchPanel(dx)
        else if (dy > 0) walk.descend()
      }
      onActivated: walk.press(Qt.LeftButton)

      Text {
        id: name
        width: parent.width
        text: walk.at?.Accessible.name ?? ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        color: walk.ink
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }
}
