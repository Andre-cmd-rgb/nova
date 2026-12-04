import QtQuick
import Quickshell
import "services"

// The plugin registry against the real, generated plugin index, a config held
// in memory and Nova's default layout: what is on, where enabling puts a
// widget, and what each verb writes into shell.json.
ShellRoot {
  id: test

  property var config: ({
    version: 1,
    bar: {
      layout: {
        left: [{ id: "nova.menu" }, { id: "nova.workspaces" }],
        center: [{ id: "nova.indicators" }, { id: "nova.clock" }],
        right: [{ id: "nova.tray" }, { id: "nova.network" }, { id: "nova.audio" }]
      }
    },
    plugins: []
  })
  // The right of data/defaults/shell.json, and a center without the weather.
  property var defaults: ({
    version: 1,
    bar: {
      layout: {
        left: [{ id: "nova.menu" }, { id: "nova.workspaces" }],
        center: [{ id: "nova.indicators" }, { id: "nova.clock" }],
        right: [{ id: "nova.tray" }, { id: "nova.bluetooth" }, { id: "nova.mobile-data" }, { id: "nova.network" },
          { id: "nova.audio" }, { id: "nova.power" }]
      }
    }
  })
  property bool ran: false
  property int saves: 0

  property PluginRegistry registry: PluginRegistry {
    settings: QtObject {
      readonly property var current: test.config
      readonly property var defaults: test.defaults
      // As ShellJson's: a change that answers false is not saved.
      function edit(change) {
        var copy = JSON.parse(JSON.stringify(test.config))
        if (change(copy) === false) return false
        test.config = copy
        test.saves++
        return true
      }
    }
    onUpdated: if (ready && !test.ran) test.run()
  }

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // The widgets of a section that are on the bar: those switched off keep
  // their entry, and are not counted.
  function ids(section) {
    return config.bar.layout[section].filter(function(entry) { return entry.off !== true })
      .map(function(entry) { return entry.id }).join(" ")
  }

  function run() {
    ran = true
    var plugins = registry.manifests
    check(Object.keys(plugins).length === Number(Quickshell.env("TEST_PLUGIN_COUNT")),
      "every plugin in the index is installed")
    check(String(registry.entryUrl(plugins["nova.clock"], "barWidget"))
      === "file://" + Quickshell.env("TEST_PLUGINS") + "/panels/clock/BarWidget.qml",
      "an entry point resolves inside its plugin's directory")
    check(registry.entryUrl(plugins["nova.clock"], "panel") === "", "a kind without an entry point has no URL")

    check(registry.isOn("nova.bar") && registry.isOn("nova.idle") && registry.isOn("nova.weather"),
      "built-ins are on without being named")
    check(!registry.isOn("nova.screentime") && !registry.isOn("nova.screentime-today"), "Screen Time and its widget are off until named")
    check(registry.inBar("nova.clock") && !registry.inBar("nova.weather"), "inBar is the bar layout")

    // Recording and the widget are two plugins: either goes on and off
    // without the other.
    check(registry.setOn("nova.screentime", true) === "" && registry.isOn("nova.screentime") && !registry.isOn("nova.screentime-today")
      && ids("right") === "nova.tray nova.network nova.audio" && JSON.stringify(config.plugins) === '[{"id":"nova.screentime"}]',
      "Screen Time switched on records, and puts nothing on the bar: " + ids("right"))
    check(registry.setOn("nova.screentime-today", true) === "" && ids("right") === "nova.tray nova.screentime-today nova.network nova.audio",
      "enabling a widget puts it in its section, after the anchor: " + ids("right"))
    check(registry.isOn("nova.screentime-today") && registry.inBar("nova.screentime-today"), "an enabled widget is on and in the bar")
    check(registry.setOn("nova.screentime-today", false) === "" && !registry.inBar("nova.screentime-today") && registry.isOn("nova.screentime")
      && ids("right") === "nova.tray nova.network nova.audio", "Screen Time's widget off the bar, it records on")
    check(registry.setOn("nova.screentime", false) === "" && !registry.isOn("nova.screentime") && config.plugins.length === 0
      && registry.setOn("nova.screentime-today", true) === "" && registry.isOn("nova.screentime-today") && !registry.isOn("nova.screentime")
      && ids("right") === "nova.tray nova.screentime-today nova.network nova.audio",
      "Screen Time switched off stops, and its widget goes on the bar without it, where it was: " + ids("right"))
    check(registry.setOn("nova.screentime-today", false) === "" && !registry.isOn("nova.screentime-today"), "and off again")

    check(!registry.isOn("nova.cpu") && !registry.isOn("nova.graphics") && !registry.isOn("nova.memory")
      && registry.isOn("nova.readouts"), "the CPU, Graphics and Memory readouts are off until switched on; the service they read is on")
    check(registry.setOn("nova.memory", true) === "" && ids("right") === "nova.tray nova.memory nova.network nova.audio"
      && registry.isOn("nova.memory") && !registry.isOn("nova.cpu"), "switching on Memory puts it in the bar and nothing else: " + ids("right"))
    check(registry.setOn("nova.memory", false) === "" && !registry.inBar("nova.memory"), "and switching it off takes it out")

    check(registry.setOn("nova.idle", false) === "" && !registry.isOn("nova.idle")
      && JSON.stringify(config.disabledPlugins) === '["nova.idle"]', "switching off a built-in is recorded")
    check(registry.setOn("nova.idle", true) === "" && registry.isOn("nova.idle") && config.disabledPlugins === undefined,
      "switching it back on removes the record")

    check(registry.put("nova.weather", { section: "center", after: "nova.clock" }) === ""
      && ids("center") === "nova.indicators nova.clock nova.weather", "put places a widget: " + ids("center"))
    check(registry.put("nova.weather", { section: "center", before: "nova.indicators" }) === ""
      && ids("center") === "nova.indicators nova.clock nova.weather", "put leaves a placed widget alone")
    check(registry.put("nova.power", { after: "nova.nowhere" }) === ""
      && ids("right") === "nova.tray nova.network nova.audio nova.power",
      "put falls back to the default place when its anchor is missing: " + ids("right"))

    var saved = saves
    check(registry.setOn("nova.bluetooth", true, { before: "nova.nowhere" }) === "could not find target widget nova.nowhere"
      && !registry.inBar("nova.bluetooth"),
      "enable with a missing anchor fails and changes nothing")
    check(registry.move("nova.nowhere", { section: "left" }) === "could not find widget nova.nowhere"
      && registry.setOption("nova.clock", "format", "HH:mm", { section: "left" }) === "could not find widget nova.clock"
      && saves === saved, "verbs that fail save nothing: " + (saves - saved) + " saves")
    check(registry.move("nova.weather", { section: "right", before: "nova.audio" }) === ""
      && ids("right") === "nova.tray nova.network nova.weather nova.audio nova.power"
      && ids("center") === "nova.indicators nova.clock", "move: " + ids("right"))
    check(registry.setOption("nova.clock", "format", "HH:mm", {}) === ""
      && config.bar.layout.center[1].format === "HH:mm", "setBarWidget writes the entry's setting")
    // A bare id, which the clock's hours are read from as Nova's, takes a
    // setting too, made an object in its place.
    config.bar.layout.center[1] = "nova.clock"
    check(registry.setOption("nova.clock", "hours", 12, {}) === ""
      && JSON.stringify(config.bar.layout.center[1]) === '{"id":"nova.clock","hours":12}', "setBarWidget writes a bare id's setting")
    config.bar.layout.center[1] = { id: "nova.clock", format: "HH:mm" }

    // Turned back on with no place given, a widget goes where the default
    // layout has it, not after the weather.
    check(registry.setOn("nova.bluetooth", true) === ""
      && ids("right") === "nova.tray nova.bluetooth nova.network nova.weather nova.audio nova.power",
      "a widget comes back before its next default neighbour: " + ids("right"))
    check(registry.setOn("nova.bluetooth", false) === "" && registry.put("nova.bluetooth", {}) === ""
      && ids("right") === "nova.tray nova.bluetooth nova.network nova.weather nova.audio nova.power",
      "off and on again, it is back in the same place: " + ids("right"))
    check(registry.setOn("nova.microphone", true) === ""
      && ids("right") === "nova.tray nova.microphone nova.bluetooth nova.network nova.weather nova.audio nova.power",
      "one the default layout lacks goes to its manifest's section: " + ids("right"))
    check(registry.setOn("nova.bluetooth", false) === "" && registry.put("nova.bluetooth", { section: "left" }) === ""
      && ids("left") === "nova.menu nova.workspaces nova.bluetooth", "a section asked for wins over the default place: " + ids("left"))

    // A layout the owner arranged differently from Nova's default: switched
    // off and on, a widget is back exactly where it was, among the same
    // neighbours, in the section it was in.
    config = { version: 1, bar: { layout: {
      left: [{ id: "nova.menu" }, { id: "nova.media" }, { id: "nova.workspaces" }],
      center: [{ id: "nova.clock" }, { id: "nova.weather" }, { id: "nova.system-update" }],
      right: [{ id: "nova.tray" }, { id: "nova.screentime-today" }, { id: "nova.network" }, { id: "nova.bluetooth" },
        { id: "nova.audio" }, { id: "nova.power" }]
    } }, plugins: [] }
    var arranged = JSON.stringify(config.bar.layout)
    for (var id of ["nova.media", "nova.weather", "nova.screentime-today", "nova.bluetooth", "nova.power", "nova.tray"]) {
      check(registry.setOn(id, false) === "" && !registry.inBar(id), id + " switched off leaves the bar")
      check(registry.setOn(id, true) === "" && registry.inBar(id)
        && JSON.stringify(config.bar.layout) === arranged, id + " switched on is where it was: " + JSON.stringify(config.bar.layout))
    }
    check(registry.setOn("nova.bluetooth", false) === "" && registry.put("nova.bluetooth", {}) === ""
      && JSON.stringify(config.bar.layout) === arranged, "put brings a widget back to its place too")
    check(registry.setOn("nova.screentime-today", false) === "" && !registry.isOn("nova.screentime-today"),
      "a widget off by default switched off is off, though its entry stays")
    check(registry.setOn("nova.network", false) === "" && registry.move("nova.network", { section: "left" }) === ""
      && registry.setOn("nova.network", true) === "" && ids("left") === "nova.menu nova.media nova.workspaces nova.network",
      "moved while off, it comes back where it was moved to: " + ids("left"))

    var before = JSON.stringify(config)
    check(registry.setOn("nova.bar", false) !== "" && registry.isOn("nova.bar") && JSON.stringify(config) === before,
      "the bar has no off")
    check(registry.setOn("nova.lock", false) === "Lock Screen cannot be switched off"
      && registry.isOn("nova.lock") && JSON.stringify(config) === before, "nor has the lock")
    config.disabledPlugins = ["nova.lock"]
    check(registry.isOn("nova.lock"), "the lock stays on even when shell.json lists it as off")
    console.log("DONE")
    Qt.quit()
  }

  // Before the index has loaded, nothing that writes shell.json goes through.
  Component.onCompleted: {
    var before = JSON.stringify(config)
    check(registry.setOn("nova.weather", false) === "not ready"
      && registry.put("nova.weather", {}) === "not ready"
      && registry.move("nova.clock", { section: "left" }) === "not ready"
      && registry.setOption("nova.clock", "format", "HH:mm", {}) === "not ready"
      && JSON.stringify(config) === before, "every verb waits for the index")
    registry.pluginsDir = Quickshell.env("TEST_PLUGINS")
  }
}
