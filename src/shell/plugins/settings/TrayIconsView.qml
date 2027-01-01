import QtQuick
import Quickshell.Services.SystemTray
import qs.Commons
import qs.Ui
import "TrayIcons.js" as TrayIcons

// Settings' Menu Bar's tray icons: each one in the tray now, by its app's
// name, and each one hidden, with a switch that shows or hides it. A hidden
// one's name is kept with it, for once its app has gone.
Section {
  id: root
  title: "TRAY ICONS"

  // The state's bar: hiddenTray, the icons hidden (TrayKey.js's keys), and
  // hiddenTrayNames.
  property var bar: ({})
  // The icons that ask to be seen now (a passive one is not in the bar):
  // the tray's, or a test's stand-ins.
  property var items: SystemTray.items.values.filter(item => item.status !== Status.Passive)
  // A command to run, and what it sets in <bar>, by its path.
  signal command(var argv, var changes)

  readonly property var rows: TrayIcons.rows(items, bar.hiddenTray, bar.hiddenTrayNames)

  visible: rows.length > 0

  function hide(row) {
    const item = TrayIcons.itemOf(root.items, row.id) || { title: row.name }
    const names = TrayIcons.named(root.bar.hiddenTrayNames, row.id, item)
    const hidden = TrayIcons.hide(root.bar.hiddenTray, row.id)
    root.command(["nova-bar", "set", "nova.tray", "names", JSON.stringify(names), "--json"], { hiddenTrayNames: names })
    root.command(["nova-bar", "set", "nova.tray", "hidden", JSON.stringify(hidden), "--json"], { hiddenTray: hidden })
  }

  function show(row) {
    const hidden = TrayIcons.show(root.bar.hiddenTray, row.id, root.items)
    root.command(["nova-bar", "set", "nova.tray", "hidden", JSON.stringify(hidden), "--json"], { hiddenTray: hidden })
  }

  Repeater {
    model: root.rows
    delegate: Toggle {
      required property var modelData
      width: parent.width
      label: modelData.name
      detail: modelData.here ? "" : "Not running"
      checked: !modelData.hidden
      onClicked: checked ? root.hide(modelData) : root.show(modelData)
    }
  }
}
