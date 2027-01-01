import QtQuick
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Ui
import "TrayIcons.js" as TrayIcons

// Menu Bar's tray icons: each in the tray now and each hidden one, with a
// switch.
Section {
  id: root
  title: "TRAY ICONS"

  // The state's bar.
  property var info: ({})
  property var run: null
  // The icons that ask to be seen, or a test's.
  property var items: SystemTray.items.values.filter(item => item.status !== Status.Passive)

  readonly property var hidden: info.hiddenTray || []
  readonly property var names: info.hiddenTrayNames || {}
  readonly property var rows: TrayIcons.rows(items, hidden, names)

  visible: rows.length > 0

  function set(key, value, path) {
    run(["nova-bar", "set", "nova.tray", key, JSON.stringify(value), "--json"], { [path]: value })
  }

  function hide(row) {
    const name = TrayIcons.nameOf(TrayIcons.itemOf(items, row.id))
    if (name) set("names", Object.assign({}, names, { [row.id]: name }), "hiddenTrayNames")
    set("hidden", hidden.concat([row.id]), "hiddenTray")
  }

  Repeater {
    model: root.rows
    delegate: Toggle {
      required property var modelData
      width: parent.width
      label: modelData.name
      detail: modelData.here ? "" : "Not running"
      checked: !modelData.hidden
      onClicked: checked ? root.hide(modelData) : root.set("hidden", TrayIcons.show(root.hidden, modelData.id, root.items), "hiddenTray")
    }
  }
}
