// stub: bin/nova-power-profile record
import QtQuick
import Quickshell
import "lib"
import "services"

// The services of the plugins that are on: one running object each, made one
// after the other, once however often they are synced, and destroyed when
// their plugin is switched off; or one alone, before the others. One whose
// manifest names no file holds up none of the others. The battery's service
// stands in.
ShellRoot {
  id: test

  property var off: ({})

  property QtObject registry: QtObject {
    property var manifests: ({
      "nova.fileless": { id: "nova.fileless", kinds: ["service"] },
      "nova.one": { id: "nova.one", kinds: ["service"] },
      "nova.two": { id: "nova.two", kinds: ["service"] },
      "nova.panel": { id: "nova.panel", kinds: ["panel"] }
    })
    function has(manifest, kind) { return manifest.kinds.indexOf(kind) >= 0 }
    function isOn(id) { return !test.off[id] }
    function entryUrl(manifest, kind) { return manifest.id === "nova.fileless" ? "" : Qt.resolvedUrl("plugins/services/battery/Service.qml") }
  }

  property PluginServices services: PluginServices {
    registry: test.registry
    shell: test
  }

  Waiter { id: waiter }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function settled() { return !services.making && services.queue.length === 0 }

  property var one: null

  Component.onCompleted: {
    services.sync("nova.two")
    waiter.when(settled, "one is made before the others", () => {
      const two = services.serviceFor("nova.two")
      check("that one alone", [services.serviceFor("nova.one"), !!two], [null, true])
      services.sync()
      services.sync()
      waiter.when(settled, "the services are made", () => {
        check("the one made before stays", services.serviceFor("nova.two") === two, true)
        made()
      })
    })
  }

  function made() {
    one = services.serviceFor("nova.one")
    check("a service is made for each plugin that is on", [!!one, !!services.serviceFor("nova.two")], [true, true])
    check("a plugin with no service has none", services.serviceFor("nova.panel"), null)
    services.sync()
    check("synced again, the same service stays", services.serviceFor("nova.one") === one, true)
    off = { "nova.one": true }
    services.sync()
    check("a plugin switched off loses its service", [services.serviceFor("nova.one"), !!services.serviceFor("nova.two")], [null, true])
    off = {}
    services.sync()
    off = { "nova.one": true }
    services.sync()
    waiter.when(settled, "the service stops loading", () => {
      check("one switched off while it loads is not made", services.serviceFor("nova.one") === null, true)
      off = {}
      services.sync()
      waiter.when(settled, "the service is made again", () => {
        check("switched on again, a new one", !!services.serviceFor("nova.one") && services.serviceFor("nova.one") !== one, true)
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
