import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Settings' sidebar: the search, and under it the pages, or what the search
// found. Up and Down go along either, from the search field too.
FocusScope {
  id: sidebar

  property var pages: []
  property string page: ""
  property alias query: field.text
  // What the search found (SettingsSearch.find()), and the row in it that
  // Return opens.
  property var found: ({ rows: [], best: -1 })
  property int cursor: -1
  onFoundChanged: cursor = found.best

  // As high as it is with every page in sight.
  readonly property real wants: pages.reduce((high, one, at) => high + Style.spacing.rowHeight + list.spacing + (at > 0 && pages[at - 1].group !== one.group ? Style.spacing.lg : 0),
    field.height + 3 * Style.space(12) - list.spacing)

  signal opened(string page)
  signal picked(var row)

  // Starts a search, with <typed> put after what is there, or all of it
  // chosen.
  function search(typed) {
    field.forceActiveFocus()
    if (typed) field.text += typed
    else field.selectAll()
  }

  function step(by) {
    const at = pages.findIndex(one => one.id === page)
    if (pages.length) opened(pages[(at + by + pages.length) % pages.length].id)
  }

  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(Commons.Color.foreground, 0.03)
  }

  SearchField {
    id: field
    anchors { left: parent.left; right: parent.right; top: parent.top }
    anchors.margins: Style.space(12)
    Accessible.name: "Search Settings"
    Keys.onPressed: event => {
      const rows = sidebar.found.rows
      const by = event.key === Qt.Key_Down ? 1 : event.key === Qt.Key_Up ? -1 : 0
      if (by && text === "") list.forceActiveFocus()
      else if (by) sidebar.cursor = Math.max(0, Math.min(rows.length - 1, sidebar.cursor + by))
      else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && rows[sidebar.cursor]) sidebar.picked(rows[sidebar.cursor])
      else return
      event.accepted = true
    }
  }

  SearchList {
    anchors { left: parent.left; right: parent.right; top: field.bottom; bottom: parent.bottom }
    anchors.margins: Style.space(12)
    visible: field.text.trim() !== ""
    rows: sidebar.found.rows
    cursor: sidebar.cursor
    onPicked: index => {
      sidebar.cursor = index
      sidebar.picked(rows[index])
    }
  }

  ListView {
    id: list
    anchors { left: parent.left; right: parent.right; top: field.bottom; bottom: parent.bottom }
    anchors.margins: Style.space(12)
    visible: field.text.trim() === ""
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    spacing: Style.space(2)
    activeFocusOnTab: true
    Accessible.role: Accessible.List
    Accessible.name: "Pages"

    TouchpadScroll { flickable: list }

    model: sidebar.pages
    keyNavigationEnabled: false
    // The focus is on the row of the page, for a screen reader to say that one.
    currentIndex: shown
    highlightFollowsCurrentItem: false
    // The page's own entry in sight, in a window too short for them all.
    readonly property int shown: sidebar.pages.findIndex(one => one.id === sidebar.page)
    onShownChanged: Qt.callLater(follow)
    onHeightChanged: Qt.callLater(follow)
    function follow() {
      if (shown >= 0) positionViewAtIndex(shown, ListView.Contain)
    }

    Keys.onUpPressed: sidebar.step(-1)
    Keys.onDownPressed: sidebar.step(1)

    delegate: SidebarRow {
      required property var modelData
      required property int index
      width: ListView.view.width
      gap: index > 0 && sidebar.pages[index - 1].group !== modelData.group
      icon: modelData.icon
      label: modelData.label
      selected: index === list.shown
      focused: selected && list.activeFocus
      onClicked: sidebar.opened(modelData.id)
    }
  }
}
