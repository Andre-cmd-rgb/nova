import QtQuick
import Quickshell.Io
import qs.Commons
import "Layout.js" as Layout

// Nova's plugins: which are installed, from the package's index
// (plugins/index.json, by tools/plugin-index), and which of them are on, by
// shell.json; and the verbs that switch one on or off and place, move and set
// up bar widgets.
QtObject {
  id: registry

  // shell.json (ShellJson): `current` is the config in effect, `defaults`
  // Nova's own, and edit(change) changes the former and saves it.
  required property var settings

  // The installed plugins' directory, which shell.qml sets once it has read
  // both shell.json files. The index is read then, and until it has been,
  // every verb answers "not ready": nothing is written from half a config.
  property string pluginsDir: ""
  property bool ready: false

  // { id: manifest }, in the index's order.
  property var manifests: ({})
  // { id: the plugin's directory }.
  property var dirs: ({})

  // Sent once the index has loaded, and whenever the config in effect
  // changes: what is on may have changed with it.
  signal updated()

  property Connections settingsWatch: Connections {
    target: registry.settings
    function onCurrentChanged() { registry.updated() }
  }

  function has(manifest, kind) {
    return !!manifest && manifest.kinds.indexOf(kind) >= 0
  }

  // The file:// URL of the plugin's entry point for <kind>, or "".
  function entryUrl(manifest, kind) {
    var file = manifest && Util.isPlainObject(manifest.entryPoints) ? manifest.entryPoints[kind] : ""
    var dir = manifest ? dirs[manifest.id] : ""
    return file && dir ? Util.fileUrl(dir + "/" + file) : ""
  }

  // A plugin that has no off: the bar, which is the desktop, and the lock.
  function fixed(manifest) {
    return !!manifest && manifest.alwaysOn === true
  }

  // Whether the plugin's parts load. Plugins are on unless shell.json lists
  // them in disabledPlugins; one whose manifest says "enabledByDefault":
  // false is on only while shell.json names it, in plugins or in the bar.
  function isOn(id) {
    var manifest = manifests[String(id)]
    if (!manifest) return false
    if (fixed(manifest)) return true
    var config = settings.current
    if (Layout.isOff(config, id)) return false
    return manifest.enabledByDefault !== false || Layout.named(config, id)
  }

  // Whether the widget is in the bar: not the same as on, as a widget off
  // the bar still loads, to be put back, and a plugin that is a widget and
  // more (the menu) works on without its button.
  function inBar(id) {
    return Layout.shown(settings.current, id)
  }

  // The section a widget's manifest asks for, else the center.
  function askedSection(manifest) {
    var asked = manifest && Util.isPlainObject(manifest.barWidget) ? String(manifest.barWidget.defaultSection || "") : ""
    return Layout.SECTIONS.indexOf(asked) >= 0 ? asked : "center"
  }

  // ------------------------------------------------------------- the verbs
  //
  // Each answers "" when done and what was wrong otherwise, and saves
  // shell.json only when done.

  function move(id, placement) {
    if (!ready) return "not ready"
    if (settings.blocked) return settings.blocked
    var error = ""
    settings.edit(function(config) {
      Layout.shape(config)
      error = Layout.move(config, id, placement || {})
      return error === ""
    })
    return error
  }

  // The unattended verb: a widget in the bar already stays where its owner
  // put it, and a placement next to a widget this bar lacks gives way to
  // the default place.
  function put(id, placement) {
    if (!ready) return "not ready"
    if (inBar(id)) return ""
    var wish = Util.isPlainObject(placement) ? Object.assign({}, placement) : {}
    var neighbour = String(wish.before || wish.after || "")
    if (neighbour && !Layout.find(settings.current, neighbour, String(wish.section || ""))) {
      delete wish.before
      delete wish.after
    }
    return setOn(id, true, wish)
  }

  function setOption(id, key, value, selector) {
    if (!ready) return "not ready"
    if (settings.blocked) return settings.blocked
    var error = ""
    settings.edit(function(config) {
      Layout.shape(config)
      error = Layout.setOption(config, id, key, value, selector)
      return error === ""
    })
    return error
  }

  // Switches a plugin on or off. A bar widget goes where <placement> says, else where
  // Nova's layout has it, else to its manifest's section. Another plugin is named in
  // plugins or disabledPlugins, whichever differs from its default.
  function setOn(id, on, placement) {
    if (!ready) return "not ready"
    if (settings.blocked) return settings.blocked
    var key = String(id)
    var manifest = manifests[key]
    if (on && !manifest) {
      console.warn("PluginRegistry.setOn: unknown plugin " + key)
      return "unknown"
    }
    if (fixed(manifest)) return on ? "" : manifest.name + " cannot be switched off"
    var error = ""
    settings.edit(function(config) {
      Layout.shape(config)
      if (on) error = switchOn(config, key, manifest, placement)
      else switchOff(config, key, manifest)
      return error === ""
    })
    return error
  }

  function switchOn(config, key, manifest, placement) {
    var neighbour = placement ? String(placement.before || placement.after || "") : ""
    if (neighbour && !Layout.find(config, neighbour, String(placement.section || "")))
      return "could not find target widget " + neighbour
    var widget = has(manifest, "bar-widget")
    var named = Layout.locate(config, key) !== null
    Layout.unmarkOff(config, key)
    // A widget switched off kept its place in the bar.
    if (widget && named) Layout.setHidden(config, key, false)
    if (widget && !named) {
      var spot = (Layout.namesPlace(placement) ? null : Layout.homePlace(config, settings.defaults, key))
        || Layout.place(config, placement || {}, askedSection(manifest))
      config.bar.layout[spot.section].splice(spot.index, 0, { id: key })
      return ""
    }
    if (!named && manifest.enabledByDefault === false) config.plugins.push({ id: key })
    if (widget && placement && Object.keys(placement).length > 0) Layout.move(config, key, placement)
    return ""
  }

  // <manifest> is null for an id no plugin has, which is taken off the bar
  // and out of plugins all the same.
  function switchOff(config, key, manifest) {
    // A widget in the bar keeps its entry, marked off, so that it comes back
    // to the same place.
    if (has(manifest, "bar-widget") && Layout.setHidden(config, key, true)) return
    var spot = Layout.locate(config, key)
    if (spot) spot.list.splice(spot.index, 1)
    // A widget is off once it is out of the bar; anything else built in is
    // on until it is listed as off.
    if (manifest && manifest.enabledByDefault !== false && !has(manifest, "bar-widget")) Layout.markOff(config, key)
  }

  // ---------------------------------------------------------- the index

  // index.json is [{ "dir": "<dir under plugins/>", "manifest": {...} }].
  property var own: null
  // with-dictation.json is another, which comes and goes with a package of its
  // own (src/dictation/install.mk) while the shell runs.
  property var added: []
  onOwnChanged: load()
  onAddedChanged: load()

  function entries(text) {
    try {
      return [].concat(JSON.parse(text || "[]"))
    } catch (e) {
      console.warn("PluginRegistry: a plugin index is not JSON: " + e)
      return []
    }
  }

  function load() {
    if (!own) return
    var found = ({})
    var where = ({})
    for (var entry of own.concat(added)) {
      var manifest = entry ? entry.manifest : null
      if (!Util.isPlainObject(manifest) || !manifest.id || !Array.isArray(manifest.kinds)) continue
      found[manifest.id] = manifest
      where[manifest.id] = pluginsDir + "/" + String(entry.dir || "")
    }
    dirs = where
    manifests = found
    ready = true
    updated()
  }

  // Read at once: the bar is drawn from it.
  onPluginsDirChanged: {
    addedIndex.path = pluginsDir ? pluginsDir + "/with-dictation.json" : ""
    addedIndex.waitForJob()
    index.path = pluginsDir ? pluginsDir + "/index.json" : ""
    index.waitForJob()
  }

  property WatchedFile addedIndex: WatchedFile {
    onLoaded: registry.added = registry.entries(text())
    onLoadFailed: registry.added = []
  }

  property FileView index: FileView {
    printErrors: false
    onLoaded: registry.own = registry.entries(text())
    onLoadFailed: function(error) {
      console.error("PluginRegistry: cannot read " + path + ": " + error)
      registry.own = []
    }
  }
}
