import QtQuick

// The services of the plugins that are on: one running object each, by plugin
// id. They are made one after the other, each loaded in the background, so
// that the shell draws and answers between two. One switched off is destroyed.
Item {
  id: pluginServices
  visible: false

  required property var registry
  // What each service is handed as `shell`.
  required property var shell

  // { id: service }, and the ids still to be made. Each a new object at a
  // change, so that what is bound to them is told.
  property var running: ({})
  property var queue: []
  // The component of the service being made. It is kept here, as one nothing
  // holds is the garbage collector's.
  property Component making: null

  function serviceFor(id) {
    return running[String(id)] || null
  }

  // With <only>, the one service of that id is made, and no other yet.
  function sync(only) {
    const kept = {}
    let stopped = false
    for (const id in running) {
      if (registry.isOn(id)) {
        kept[id] = running[id]
      } else {
        running[id].destroy()
        stopped = true
      }
    }
    if (stopped) running = kept
    queue = Object.keys(registry.manifests).filter(id => (!only || id === only) && !running[id] && registry.isOn(id)
      && registry.has(registry.manifests[id], "service") && registry.entryUrl(registry.manifests[id], "service") !== "")
    if (!making) makeNext()
  }

  function makeNext() {
    const id = queue[0]
    if (!id) return
    const component = Qt.createComponent(registry.entryUrl(registry.manifests[id], "service"), Component.Asynchronous, pluginServices)
    function made() {
      if (component.status === Component.Loading) return
      component.statusChanged.disconnect(made)
      pluginServices.start(id, component)
      pluginServices.making = null
      pluginServices.queue = pluginServices.queue.filter(other => other !== id)
      pluginServices.makeNext()
    }
    making = component
    component.statusChanged.connect(made)
    made()
  }

  function start(id, component) {
    if (component.status !== Component.Ready) {
      console.warn("service " + id + " does not load: " + component.errorString())
      return
    }
    // Switched off while it loaded.
    if (!registry.isOn(id)) return
    const service = component.createObject(pluginServices)
    if (!service) return
    if ("shell" in service) service.shell = shell
    if ("manifest" in service) service.manifest = registry.manifests[id]
    running = Object.assign({}, running, { [id]: service })
  }
}
