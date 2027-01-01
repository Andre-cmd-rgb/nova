import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Ui
import "StoreModel.js" as Model

// What is installed, by name, with Open and Remove at hand. The arrows go
// through the rows, Tab to a row's buttons, Return to its page.
ListView {
  id: list

  property var store: null
  readonly property real margin: Style.space(28)
  readonly property real inset: Style.space(10)

  clip: true
  activeFocusOnTab: true
  keyNavigationEnabled: true
  leftMargin: margin - inset
  rightMargin: margin - inset
  bottomMargin: margin
  boundsBehavior: Flickable.StopAtBounds
  ScrollBar.vertical: ScrollBar {}
  // By ID, so that a list read again keeps its place and its rows.
  model: ScriptModel {
    values: Model.installedApps(list.store.apps, list.store.installed).map(app => app.id)
  }

  FocusInSight { view: list }
  TouchpadScroll { flickable: list }

  header: PageHead {
    width: list.width - 2 * (list.margin - list.inset)
    inset: list.inset
    title: "Installed"
    note: list.count > 0 || list.store.installed ? "" : "Loading…"
  }

  EmptyState {
    parent: list
    visible: list.count === 0 && list.store.installed !== null
    glyph: "\u{F003B}"
    title: "No apps installed yet"
    hint: "Discover has a few to start with."
  }

  delegate: AppRow {
    id: row
    required property string modelData
    width: list.width - 2 * (list.margin - list.inset)
    store: list.store
    app: list.store.catalog.byId[modelData] || null
    st: app ? list.store.statusOf(app) : ({ action: "", error: "" })
    line: Model.installedText(app, list.store.installed)

    AppButtons {
      app: row.app
      store: list.store
      st: row.st
      from: Model.installedFrom(row.app, list.store.installed)
      room: row.room
    }
  }
}
