import QtQuick
import QtQml.Models
import Quickshell

// The panels, overlays and menus of the plugins that are on: a loader each,
// active from the plugin's summon to its hide. One whose manifest says
// `keepLoaded` stays loaded, so that it opens at once: from the start, or
// with `lazy` too from its first summon on. A bar widget's panel (audio,
// network, power...) lives in the bar, and the verbs pass those on to it.
QtObject {
  id: panels

  required property var registry
  // What each panel is handed as `shell`, and where the bar and the
  // services are found.
  required property var shell

  // The plugins called up, as { id: true }, and those that ever were. Each a
  // new object at a change, so that the loaders' bindings are told.
  property var called: ({})
  property var known: ({})
  // What each summon sent, waiting for the plugin's item to load, as
  // { id: [payload, ...] }: two calls before it has loaded both reach its
  // open(), in order.
  property var waiting: ({})
  // The loaders whose item has loaded, { id: loader }.
  property var loaders: ({})
  // A loader for each of these: [{ id, manifest, kind, keepLoaded, lazy }].
  property var panelList: []

  // The first of panel, overlay and menu that the plugin is, or "".
  function kindOf(manifest) {
    var kinds = manifest && Array.isArray(manifest.kinds) ? manifest.kinds : []
    return ["panel", "overlay", "menu"].find(function(kind) { return kinds.indexOf(kind) >= 0 }) || ""
  }

  // Whether the plugin's panel is the bar's: a bar widget that is not a
  // panel, overlay or menu as well (as the menu is).
  function barOwns(id) {
    var manifest = registry.manifests[id]
    return registry.has(manifest, "bar-widget") && !kindOf(manifest)
  }

  // One switched off loses its loader, whether it was called up and what was
  // sent to it: switched on again, it stays closed until it is called up.
  function sync() {
    var list = []
    for (var id in registry.manifests) {
      var manifest = registry.manifests[id]
      var kind = kindOf(manifest)
      if (kind && registry.isOn(id)) list.push({ id: id, manifest: manifest, kind: kind, keepLoaded: manifest.keepLoaded === true, lazy: manifest.lazy === true })
    }
    panelList = list
    var present = ({})
    list.forEach(function(entry) { present[entry.id] = true })
    for (var queued in waiting) {
      if (!present[queued]) delete waiting[queued]
    }
    var stillCalled = ({})
    var dropped = false
    for (var name in called) {
      if (present[name]) stillCalled[name] = true
      else dropped = true
    }
    if (dropped) called = stillCalled
  }

  // Opens the plugin's panel and hands <payload> to its open() once it has
  // loaded; a bar widget's panel takes none. False for a plugin that is
  // unknown, switched off, a widget not in the bar, or has nothing to open.
  function summon(id, payload) {
    id = String(id || "")
    if (id === "") return false
    var manifest = registry.manifests[id]
    if (!manifest) return refuse("summon: unknown plugin " + id)
    if (!registry.isOn(id)) return refuse("summon: plugin not enabled, not summoning: " + id)
    if (barOwns(id)) return askBar("openPanel", id) || refuse("summon: no live bar widget for: " + id)
    if (!kindOf(manifest)) return refuse("summon: nothing to open for " + id)
    called = Object.assign({}, called, { [id]: true })
    if (!known[id]) known = Object.assign({}, known, { [id]: true })
    var queue = waiting[id] || (waiting[id] = [])
    queue.push(payload || "")
    deliver(id)
    return true
  }

  function hide(id) {
    id = String(id || "")
    if (id === "") return false
    if (barOwns(id)) return askBar("closePanel", id) || refuse("hide: no live bar widget for: " + id)
    invoke(id, "close", null)
    forget(id)
    return true
  }

  // No longer called up: its loader unloads, unless it is kept loaded, and
  // what was sent to it while it loaded goes, not to reach the next open.
  function forget(id) {
    delete waiting[id]
    if (!called[id]) return
    var rest = Object.assign({}, called)
    delete rest[id]
    called = rest
    if (!keptLoaded(id)) owed = true
    closed()
  }

  function keptLoaded(id) {
    return panelList.some(function(entry) { return entry.id === id && entry.keepLoaded })
  }

  // What a window's JavaScript held (the App Center's catalog, the calendar's
  // events) is freed at the engine's next collection, which comes only when
  // it wants memory again: 80 MB after a few windows. One is asked for a
  // second after the last window closes, as it stops everything on screen
  // for up to 30 ms.
  property bool owed: false

  function closed() {
    if (owed && !anyOpen()) collector.restart()
  }

  function anyOpen() {
    var bar = shell.bar
    if (bar && bar.popup) return true
    return panelList.some(function(entry) { return isOpen(entry.id) })
  }

  property Timer collector: Timer {
    interval: 1000
    onTriggered: {
      if (panels.anyOpen()) return
      panels.owed = false
      gc()
    }
  }

  // The bar's panels and cards close without the shell's hide.
  property Connections barPopup: Connections {
    target: panels.shell.bar
    ignoreUnknownSignals: true
    function onPopupChanged() { panels.closed() }
  }

  // Whether the panel is open: as its item says, when it has loaded and
  // says (opened), else whether it was called up.
  function isOpen(id) {
    id = String(id || "")
    if (barOwns(id)) return askBar("panelOpen", id)
    var item = itemOf(id)
    if (item && item.opened !== undefined) return item.opened === true
    return called[id] === true
  }

  function toggle(id, payload) {
    return isOpen(id) ? hide(id) : summon(id, payload)
  }

  // The answer of the loaded item's <method>(arg), for the IPC: "ok" for
  // none, "unknown" when it has not loaded or has no such method, "error"
  // when it throws. A close asked for this way is a hide.
  function call(id, method, arg) {
    id = String(id || "")
    var answer = invoke(id, method, arg)
    if (method === "close" && answer !== "unknown") forget(id)
    return answer
  }

  function invoke(id, method, arg) {
    var item = itemOf(id)
    if (!item || typeof item[method] !== "function") return "unknown"
    try {
      var answer = item[method](arg)
      return answer === undefined || answer === null ? "ok" : String(answer)
    } catch (e) {
      console.warn("plugin " + id + " " + method + "() threw: " + e)
      return "error"
    }
  }

  function itemOf(id) {
    return loaders[id] ? loaders[id].item : null
  }

  // What the bar of the moment answers to <method>(id), for a bar
  // widget's panel.
  function askBar(method, id) {
    var bar = shell.bar
    return !!bar && typeof bar[method] === "function" && bar[method](id) === true
  }

  // Logs why a verb says no, and says it.
  function refuse(why) {
    console.warn(why)
    return false
  }

  // Hands the item what summon() sent while it loaded; the payloads go
  // then, whether it has an open() or not.
  function deliver(id) {
    var item = itemOf(id)
    var queue = waiting[id]
    if (!item || !queue || queue.length === 0) return
    delete waiting[id]
    if (typeof item.open !== "function") return
    for (var payload of queue) {
      try {
        item.open(payload)
      } catch (e) {
        console.warn("plugin " + id + " open() threw: " + e)
      }
    }
  }

  // Matched by id: a panel stays open while another comes or goes.
  property Instantiator loaderSet: Instantiator {
    model: ScriptModel {
      values: panels.panelList
      objectProp: "id"
    }

    delegate: QtObject {
      id: panel

      required property var modelData
      readonly property string plugin: modelData.id
      readonly property string url: panels.registry.entryUrl(modelData.manifest, modelData.kind)
      // Its item says that it has something to finish (Settings, a change
      // made just before it was closed): it is unloaded after.
      property bool busy: false

      property Loader loader: Loader {
        source: panel.url
        active: panel.url !== "" && (panels.called[panel.plugin] === true || panel.busy
          || panel.modelData.keepLoaded && (!panel.modelData.lazy || panels.known[panel.plugin] === true))
        asynchronous: true
        onLoaded: {
          if (!item) return
          if ("shell" in item) item.shell = panels.shell
          if ("manifest" in item) item.manifest = panel.modelData.manifest
          // A panel that goes with a service of the same plugin reads its
          // state from it.
          if ("service" in item) item.service = panels.shell.serviceFor(panel.plugin)
          panels.loaders[panel.plugin] = this
          panels.deliver(panel.plugin)
        }
        onStatusChanged: {
          if (status !== Loader.Error) return
          console.warn("panel plugin " + panel.plugin + " failed to load: " + (sourceComponent ? sourceComponent.errorString() : ""))
          // Hidden once `active` has been set: one that failed before fails
          // at once. A closure each, as callLater runs a function only once.
          var id = panel.plugin
          Qt.callLater(function() { panels.hide(id) })
        }
        Component.onDestruction: delete panels.loaders[panel.plugin]
      }

      // One kept loaded mostly closes its own window, without the shell's
      // hide: its opened says when.
      property Connections closing: Connections {
        target: panel.loader.item
        ignoreUnknownSignals: true
        function onOpenedChanged() { panels.closed() }
        function onBusyChanged() {
          if (target.busy) panel.busy = true
          // After the handler: this may unload the item that is telling.
          else Qt.callLater(function() { if (panel) panel.busy = !!panel.loader.item && panel.loader.item.busy === true })
        }
      }
    }
  }
}
