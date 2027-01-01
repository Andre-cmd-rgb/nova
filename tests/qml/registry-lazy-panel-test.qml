import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "services"

// A panel its manifest calls lazy: loaded at its first summon, and then kept.
ShellRoot {
  id: test

  readonly property string panel: Quickshell.env("HOME") + "/Lazy.qml"

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  property Panels panels: Panels {
    registry: QtObject {
      readonly property var manifests: ({
        "nova.lazy": { id: "nova.lazy", kinds: ["panel"], keepLoaded: true, lazy: true, entryPoints: { panel: "Lazy.qml" } }
      })
      function isOn(id) { return id in manifests }
      function has(manifest, kind) { return manifest.kinds.indexOf(kind) >= 0 }
      function entryUrl(manifest, kind) { return "file://" + test.panel }
    }
    shell: QtObject { readonly property var bar: null }
  }

  FileView {
    id: file
    path: test.panel
    preload: false
    printErrors: false
    onSaved: test.begin()
  }

  Component.onCompleted: file.setText("import QtQuick\nItem {\n  property var shell\n  property bool opened: false\n"
    + "  function open(payload) { opened = true }\n  function close() { opened = false }\n}\n")

  function begin() {
    panels.sync()
    waiter.stays(() => panels.itemOf("nova.lazy") === null, "not loaded at the start", () => {
      check(panels.summon("nova.lazy", "{}"), "it answers a summons")
      waiter.when(() => panels.isOpen("nova.lazy"), "which loads and opens it", () => {
        const first = panels.itemOf("nova.lazy")
        panels.hide("nova.lazy")
        check(!panels.isOpen("nova.lazy") && panels.itemOf("nova.lazy") === first, "hidden, it is closed and kept")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
