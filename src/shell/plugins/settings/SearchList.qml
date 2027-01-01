import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What Settings' search found: each page with something on it, and under it
// what was found there.
ListView {
  id: list

  // SettingsSearch.find()'s rows, and the one Return opens.
  property var rows: []
  property int cursor: -1

  signal picked(int index)

  model: rows
  currentIndex: cursor
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  spacing: Style.space(2)
  onCursorChanged: if (cursor >= 0 && cursor < count) positionViewAtIndex(cursor, ListView.Contain)

  TouchpadScroll { flickable: list }

  delegate: SidebarRow {
    required property var modelData
    required property int index
    width: ListView.view.width
    gap: index > 0 && modelData.kind === "page"
    icon: modelData.icon
    label: modelData.label
    hint: modelData.hint
    selected: index === list.cursor
    onClicked: list.picked(index)
  }

  Caption {
    x: Style.space(10)
    y: Style.space(6)
    width: list.width - 2 * x
    visible: list.count === 0
    text: "No results"
    font.pixelSize: Style.font.body
  }
}
