import QtQuick
import qs.Commons

// Scrolls <view> as little as shows all of what the keyboard went to in it.
QtObject {
  id: insight

  required property Flickable view
  readonly property Item focused: view.Window.activeFocusItem

  function show(item) {
    var top = item.mapToItem(view.contentItem, 0, 0).y - Style.space(12)
    var bottom = top + item.height + Style.space(24)
    if (top < view.contentY) view.contentY = Math.max(view.originY - view.topMargin, top)
    else if (bottom > view.contentY + view.height) view.contentY = Math.min(top, bottom - view.height)
  }

  onFocusedChanged: {
    for (var item = focused; item; item = item.parent)
      if (item.parent === view.contentItem) return show(focused)
  }
}
