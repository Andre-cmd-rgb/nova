// stub: home/shell-keys.tsv shell-keys.tsv
// warns: Failed to create wl_display
// warns: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
import QtQuick
import Quickshell
import Quickshell.Io
import "services"

// The shell's keys that Hyprland hands over as global shortcuts
// (services/ShellKeys.qml), each pressed: the shell does what the key's
// command asked of it over IPC (tests/qml/stubs/shell-keys.tsv), once. And
// with no shell, or no service, a key does nothing, as its command did.
ShellRoot {
  id: root

  property var calls: []
  property var told: []

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // The shell, as the keys ask it: its own functions, and a service by id,
  // written down as the last column of the table has them. A toggle says
  // whether there was a panel to open or close.
  QtObject {
    id: shell
    property bool services: true
    property bool widgets: true
    property var popup: null
    readonly property var bar: ({ popup: popup, keys: { toggle: () => { root.calls.push("bar keys toggle") } } })
    function toggle(id, payload) { root.calls.push("shell toggle " + id + " " + payload); return widgets }
    function summon(id, payload) { root.calls.push("shell summon " + id + " " + payload); return true }
    function togglePanelAt(section, index) { root.calls.push("shell togglePanelAt " + section + " " + index); return "" }
    function serviceFor(id) {
      if (!services) return null
      return id === "nova.notifications" ? notifications : id === "nova.media" ? media : null
    }
  }

  QtObject {
    id: notifications
    function dismissNewest() { root.calls.push("nova.notifications dismissNewest"); return true }
    function dismissAll() { root.calls.push("nova.notifications dismissAll") }
    function invokeNewest() { root.calls.push("nova.notifications invokeNewest"); return true }
    function showHistory() { root.calls.push("nova.notifications showHistory") }
  }

  QtObject {
    id: media
    function press(verb) { root.calls.push("nova.media press " + verb); return true }
    function stepSource(step) { root.calls.push("nova.media stepSource " + step); return true }
  }

  ShellKeys {
    id: keys
    shell: shell
    hyprland: ({ dispatch: what => { root.told.push(what) } })
  }

  FileView {
    id: table
    path: Quickshell.env("HOME") + "/shell-keys.tsv"
    blockLoading: true
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  // Each shortcut pressed, as its onPressed does (keys.press(name), which
  // tests/unit/shell/keys.bats checks each has), and what the shell was
  // asked.
  function pressAll() {
    var made = {}
    for (var i = 0; i < keys.shortcuts.length; i++) {
      root.calls = []
      keys.press(keys.shortcuts[i].name)
      made[keys.shortcuts[i].name] = root.calls
    }
    return made
  }

  function run() {
    var rows = table.text().split("\n").filter(line => line !== "" && line[0] !== "#").map(line => line.split("\t"))
    check(rows.length === 31 && keys.shortcuts.length === 31, "31 keys, 31 shortcuts (" + rows.length + ", " + keys.shortcuts.length + ")")
    check(keys.shortcuts.every(shortcut => shortcut.appid === "nova" && shortcut.description !== ""), "each of Nova's, with a description")
    check(Object.keys(keys.actions).length === 31 && keys.shortcuts.every(shortcut => typeof keys.actions[shortcut.name] === "function"),
          "each does something, and nothing is done for a name no shortcut has")

    var made = pressAll()
    for (var row of rows) {
      var did = made[row[0]]
      check(did !== undefined && did.length === 1 && did[0] === row[4],
            row[0] + " does what `" + row[2] + "` did: " + row[4] + (did && did[0] !== row[4] ? " (it did: " + did.join("; ") + ")" : ""))
    }

    // A service not there (switched off, not made yet): its keys do nothing,
    // the shell's own still work.
    shell.services = false
    made = pressAll()
    check(made["notification-dismiss"].length === 0 && made["media-next"].length === 0 && made["media-next-player"].length === 0,
          "with no service, its keys do nothing")
    check(made["menu-root"].length === 1 && made["panel-right-3"][0] === "shell togglePanelAt right 3", "the shell's own keys go on")

    // A widget taken off the bar, or never on it: its key opens Settings'
    // page of the same, rather than nothing.
    shell.widgets = false
    made = pressAll()
    var pages = { audio: "sound", bluetooth: "bluetooth", network: "wifi", power: "battery", monitor: "displays", weather: "bar" }
    for (var panel in pages) {
      var asked = made["panel-" + panel][1]
      check(asked === 'shell summon nova.settings {"page":"' + pages[panel] + '"}', "with no widget for it, panel-" + panel + " opens Settings: " + asked)
    }

    // Hyprland keeps what is pressed next for a panel's key, and is told where
    // no panel came.
    var untold = names => names.filter(name => {
      root.told = []
      keys.press(name)
      return root.told.join() !== "nova.drop_keys"
    })
    var panelled = keys.shortcuts.map(shortcut => shortcut.name).filter(name => /^(bar-keys|notification-history|panel-(?!emojis).*)$/.test(name))
    check(panelled.length === 17 && untold(panelled).length === 0, "where a key opens no panel, Hyprland keeps no keys for one: " + untold(panelled).join())
    shell.popup = keys
    check(untold(panelled).length === 17, "  and where it does, it goes on keeping them")
    shell.popup = null
    check(untold(["menu-root", "panel-emojis"]).length === 2, "  as it does for the menu and the emojis")

    // No shell: nothing at all, and no error.
    keys.shell = null
    made = pressAll()
    check(Object.keys(made).every(name => made[name].length === 0), "with no shell, no key does anything")

    console.log("DONE")
    Qt.quit()
  }
}
