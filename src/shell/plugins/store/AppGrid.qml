import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Ui

// A page that is a list of apps in tiles. The arrows go through it, Return
// opens one.
GridView {
  id: grid

  property var store: null
  property string title: ""
  property string note: ""
  // A tile's icon stands in line with the title; its hover is wider.
  readonly property real margin: Style.space(28)
  readonly property real inset: Style.space(10)
  readonly property int columns: Math.max(1, Math.floor((width - 2 * margin) / Style.space(300)))

  clip: true
  // Nothing to go to on a page with no apps.
  activeFocusOnTab: count > 0 || activeFocus
  Accessible.role: Accessible.List
  Accessible.name: title
  keyNavigationEnabled: true
  leftMargin: margin - inset
  rightMargin: margin - inset
  bottomMargin: margin
  cellWidth: Math.floor((width - leftMargin - rightMargin) / columns)
  cellHeight: Math.max(Style.space(68), Style.space(28) + Math.ceil(2.9 * Style.font.body))
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar {}

  Keys.onReturnPressed: if (currentItem) store.show(currentItem.app)
  Keys.onEnterPressed: if (currentItem) store.show(currentItem.app)

  FocusInSight { view: grid }
  TouchpadScroll { flickable: grid }

  header: PageHead {
    width: grid.width - 2 * (grid.margin - grid.inset)
    inset: grid.inset
    title: grid.title
    note: grid.note
  }

  delegate: AppTile {
    required property var modelData
    width: grid.cellWidth
    height: grid.cellHeight
    app: modelData
    store: grid.store
    hasCursor: activeFocus
  }
}
