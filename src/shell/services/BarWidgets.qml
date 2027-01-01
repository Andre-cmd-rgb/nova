import QtQuick

// The bar's widgets from the plugins: a component for each bar-widget plugin
// that is on, { id: { component } }, which the bar fills its slots from. Those
// that load together come together, so the bar is drawn once, whole.
QtObject {
  id: barWidgets

  required property var registry

  property var widgets: ({})
  // { id: component }, for those still loading.
  property var making: ({})
  // Whether any is.
  property bool busy: false

  // One whose manifest names no file is left out: there is no component to
  // make of it, and the others wait for none.
  function wanted(id) {
    const manifest = registry.manifests[id]
    return registry.has(manifest, "bar-widget") && registry.isOn(id) && registry.entryUrl(manifest, "barWidget") !== ""
  }

  function sync() {
    for (const id in registry.manifests) {
      if (wanted(id) && !widgets[id] && !making[id]) make(id, registry.entryUrl(registry.manifests[id], "barWidget"))
    }
    settle()
  }

  // A component is this object's child: one without a parent is the garbage
  // collector's once the slot it filled is gone.
  function make(id, url) {
    const component = Qt.createComponent(url, Component.Asynchronous, barWidgets)
    making[id] = component
    if (component.status === Component.Loading) component.statusChanged.connect(settle)
  }

  // Once all have loaded, hands over those still wanted.
  function settle() {
    busy = Object.values(making).some(component => component.status === Component.Loading)
    if (busy) return
    const next = {}
    let changed = false
    for (const id in widgets) {
      if (wanted(id)) next[id] = widgets[id]
      else changed = true
    }
    for (const id in making) {
      if (making[id].status !== Component.Ready) console.warn("widget " + id + " does not load: " + making[id].errorString())
      else if (wanted(id)) {
        next[id] = { component: making[id] }
        changed = true
      }
    }
    making = {}
    if (changed) widgets = next
  }
}
