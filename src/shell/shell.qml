// A shell started without its library (src/shell/alloc), which keeps the
// caches of compiled QML and shaders where no app can write, keeps none.
//@ pragma DefaultEnv QML_DISK_CACHE = aot
//@ pragma DefaultEnv QT_DISABLE_SHADER_DISK_CACHE = 1
//@ pragma DefaultEnv QSG_RHI_DISABLE_DISK_CACHE = 1
//@ pragma DefaultEnv MESA_SHADER_CACHE_DISABLE = true
//@ pragma DefaultEnv __GL_SHADER_DISK_CACHE = 0
// Text is drawn by FreeType with slight hinting, as the apps draw theirs: Qt
// Quick's own way is soft at scale 1.
//@ pragma NativeTextRendering

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray

import qs.Commons
import qs.Ui

import "plugins/bar"
import "plugins/menu" as TheMenu
import "services"
import "services/Layout.js" as Layout

// Nova's shell. Its parts:
//
//   ShellJson       shell.json, Nova's and the user's: the config in effect
//   PluginRegistry  the installed plugins, which are on, and the verbs
//   PluginServices  a running object for each service that is on
//   Panels          a loader for each panel, overlay and menu that is on
//   BarWidgets      a component for each bar widget that is on
//   ShellKeys       the keys Hyprland hands to the shell
//
// and the bar. This file wires them together, and has what the plugins reach
// of the shell (they are handed it as `shell`) and nova-shell's verbs.
ShellRoot {
  id: nova

  readonly property string pluginsDir: Quickshell.env("NOVA_PATH") + "/shell/plugins"

  // --------------------------------------------------- what plugins reach

  // The menu's apps (plugins/menu/MenuApps.qml); null until the bar is there.
  readonly property TheMenu.MenuApps appLibrary: rest.item ? rest.item.apps : null

  // The config in effect, and its bar part.
  readonly property var shellConfig: shellJson.current
  readonly property var barConfig: shellConfig.bar

  readonly property var bar: barItem

  function serviceFor(id) {
    return pluginServices.serviceFor(id)
  }

  function summon(id, payload) {
    return panels.summon(id, payload)
  }

  function hide(id) {
    return panels.hide(id)
  }

  function toggle(id, payload) {
    return panels.toggle(id, payload)
  }

  // Toggles the panel of the widget at <index> in a bar <section>: a hotkey
  // can mean "the third panel on the right", and keep meaning it when the
  // bar is rearranged. Answers the id toggled, or "" when no panel is there.
  function togglePanelAt(section, index) {
    var plugin = bar.panelAt(section, index)
    if (plugin) panels.toggle(plugin, "{}")
    return plugin || ""
  }

  // Writes a plugin's settings into its entries in shell.json. True, and
  // saved, only when one changes.
  function updateEntryInline(pluginId, settings) {
    return shellJson.edit(function(config) {
      return Layout.writeSettings(config, String(pluginId || ""), settings)
    })
  }

  // --------------------------------------------------------- the parts

  readonly property ShellJson shellJson: ShellJson { }

  readonly property PluginRegistry registry: PluginRegistry {
    settings: nova.shellJson
    pluginsDir: nova.shellJson.ready ? nova.pluginsDir : ""
  }

  readonly property BarWidgets barWidgets: BarWidgets {
    registry: nova.registry
  }

  readonly property Panels panels: Panels {
    registry: nova.registry
    shell: nova
  }

  PluginServices {
    id: pluginServices
    registry: nova.registry
    shell: nova
  }

  // The desktop's picture comes first, then the bar with its widgets in it:
  // before them it is an empty strip on nothing. Everything else is made once
  // both are there, or two seconds after the start if they never are. Each
  // window takes Qt a moment to set up, AnimationClock's too.
  readonly property bool pictured: !registry.isOn("nova.background") || pluginServices.running["nova.background"]?.up === true
  readonly property bool whole: pictured && Object.keys(barWidgets.widgets).length > 0
  property bool drawn: false

  LazyLoader {
    id: rest

    Scope {
      readonly property TheMenu.MenuApps apps: TheMenu.MenuApps { shell: nova }

      AnimationClock { }
      ShellKeys { shell: nova }
    }
  }

  // The picture is asked for before the bar's widgets: it is read while they
  // load.
  function syncPlugins() {
    if (!drawn) pluginServices.sync("nova.background")
    barWidgets.sync()
    if (!drawn) return
    pluginServices.sync()
    panels.sync()
  }

  onDrawnChanged: {
    barItem.shown = true
    rest.active = true
    syncPlugins()
  }

  Connections {
    target: nova.registry
    function onUpdated() { nova.syncPlugins() }
  }

  // The bar's frame is on its way a moment after it is shown.
  onWholeChanged: if (whole) barItem.shown = true
  Timer {
    interval: 50
    running: nova.whole && !nova.drawn
    onTriggered: nova.drawn = true
  }

  // Not a Timer: with the bar as the only window those stand still while the
  // screen is off (Ui/AnimationClock.qml), and the lock is still to come.
  SystemClock {
    property int beats: 0
    enabled: !nova.drawn
    precision: SystemClock.Seconds
    onDateChanged: if (++beats === 3) nova.drawn = true
  }

  // The tray's host and watcher, made before its widget: an app that starts
  // with the session and finds no watcher shows no icon. Only while the tray
  // is in the bar, or an app closed to its icon would be out of reach.
  readonly property var trayHost: nova.registry.isOn("nova.tray") && nova.registry.inBar("nova.tray") ? SystemTray : null

  Bar {
    id: barItem
    shown: false
    widgets: nova.barWidgets.widgets
    config: nova.barConfig
    shell: nova
  }

  // ---------------------------------------------------------------- IPC

  // A verb's answer: "ok" when done, else what was wrong, and JSON among its
  // words that does not parse "invalid <what>: <the error>".
  function ipcAnswer(what, verb) {
    try {
      return verb() || "ok"
    } catch (e) {
      return "invalid " + what + ": " + e
    }
  }

  // nova-theme's way in (src/theme/src/picker.rs): the picker's request, its
  // rows in a file, as thousands are more than a command line takes.
  IpcHandler {
    target: "image-picker"

    function open(rowsFile: string, selectedImage: string, selectionFile: string, doneFile: string): string {
      var request = { rowsFile, selectedImage, selectionFile, doneFile }
      return nova.panels.summon("nova.image-picker", JSON.stringify(request)) ? "ok" : "unknown"
    }
  }

  // nova-shell's verbs.
  IpcHandler {
    target: "shell"

    function ping(): string {
      return "ok"
    }

    function reloadConfig(): string {
      nova.shellJson.reload()
      return "ok"
    }

    function setPluginEnabled(plugin: string, on: string): string {
      return nova.registry.setOn(plugin, on === "true") || "ok"
    }

    // Switches the widget on, and leaves one on the bar where it is.
    function putBarWidget(plugin: string, placement: string): string {
      return nova.ipcAnswer("placement", () => nova.registry.put(plugin, JSON.parse(placement || "{}")))
    }

    function moveBarWidget(plugin: string, placement: string): string {
      return nova.ipcAnswer("placement", () => nova.registry.move(plugin, JSON.parse(placement || "{}")))
    }

    function setBarWidget(plugin: string, key: string, value: string, selector: string): string {
      return nova.ipcAnswer("widget setting", () => nova.registry.setOption(plugin, key, JSON.parse(value), JSON.parse(selector || "{}")))
    }

    // The installed plugins as JSON, by name. A widget is on while it is in
    // the bar.
    function listPlugins(): string {
      var registry = nova.registry
      var rows = Object.keys(registry.manifests).map(id => {
        var manifest = registry.manifests[id]
        var fixed = registry.fixed(manifest)
        var on = registry.has(manifest, "bar-widget") ? registry.inBar(id) : registry.isOn(id)
        return { id: id, name: manifest.name, kinds: manifest.kinds, enabled: fixed || on, canDisable: !fixed }
      })
      var label = row => String(row.name || row.id)
      rows.sort((a, b) => label(a) !== label(b) ? (label(a) < label(b) ? -1 : 1) : String(a.id).localeCompare(String(b.id)))
      return JSON.stringify(rows)
    }

    function summon(plugin: string, payload: string): string {
      return nova.panels.summon(plugin, payload) ? "ok" : "unknown"
    }

    function hide(plugin: string): void {
      nova.panels.hide(plugin)
    }

    function toggle(plugin: string, payload: string): void {
      nova.toggle(plugin, payload)
    }

    // The id toggled, or "unknown".
    function togglePanelAt(section: string, index: string): string {
      return nova.togglePanelAt(section, index) || "unknown"
    }

    // A method of a loaded plugin.
    function call(plugin: string, method: string, arg: string): string {
      return nova.panels.call(plugin, method, arg)
    }
  }
}
