import QtQuick
import qs.Commons
import qs.Ui

// The App Center's pages, as Settings lists its own: one stop for Tab, and
// the arrows go through them.
Flickable {
  id: sidebar

  property var pages: []
  property string chosen: ""
  // A number beside a page: { id: number }, none for 0.
  property var counts: ({})

  signal picked(string id)

  contentHeight: entries.implicitHeight
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  activeFocusOnTab: true
  Accessible.role: Accessible.List
  Accessible.name: "Pages"

  TouchpadScroll { flickable: sidebar }

  Keys.onPressed: event => {
    var by = event.key === Qt.Key_Down ? 1 : event.key === Qt.Key_Up ? -1 : 0
    var to = pages[pages.findIndex(p => p.id === chosen) + by]
    if (by === 0 || !to) return
    event.accepted = true
    picked(to.id)
  }

  // The chosen entry in sight, in a window too short for them all.
  function reveal(item) {
    if (item.y < contentY) contentY = item.y
    else if (item.y + item.height > contentY + height) contentY = item.y + item.height - height
  }

  Column {
    id: entries
    width: parent.width
    spacing: Style.space(2)

    Repeater {
      model: sidebar.pages

      delegate: SidebarRow {
        id: entry
        required property var modelData
        icon: modelData.icon
        label: modelData.label
        count: sidebar.counts[modelData.id] || 0
        gap: modelData.group === true
        selected: sidebar.chosen === modelData.id
        focused: selected && sidebar.activeFocus
        onSelectedChanged: if (selected) Qt.callLater(sidebar.reveal, entry)
        onClicked: sidebar.picked(modelData.id)
      }
    }
  }
}
