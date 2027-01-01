import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Ui

// A page that scrolls, its parts under each other.
Flickable {
  id: page

  default property alias parts: column.data
  property alias spacing: column.spacing
  readonly property real margin: Style.space(28)
  readonly property real inner: width - 2 * margin

  function reveal(item) { insight.show(item) }

  contentHeight: column.implicitHeight + 2 * margin
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  ScrollBar.vertical: ScrollBar {}

  Keys.onPressed: event => {
    var most = Math.max(0, contentHeight - height)
    var to = ({
      [Qt.Key_Up]: contentY - Style.space(48),
      [Qt.Key_Down]: contentY + Style.space(48),
      [Qt.Key_PageUp]: contentY - height * 0.9,
      [Qt.Key_PageDown]: contentY + height * 0.9,
      [Qt.Key_Home]: 0,
      [Qt.Key_End]: most
    })[event.key]
    if (to === undefined || event.modifiers & Qt.ControlModifier) return
    event.accepted = true
    contentY = Math.max(0, Math.min(most, to))
  }

  FocusInSight {
    id: insight
    view: page
  }
  TouchpadScroll { flickable: page }

  Column {
    id: column
    x: page.margin
    y: page.margin
    width: page.inner
    spacing: Style.space(28)
  }
}
