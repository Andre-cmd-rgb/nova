// stub: bin/nova-settings nova-settings
// stub: bin/nova-bar slow
// stub: bin/nova-dns slow
// stub: bin/nova-network-status answers
// stub: bin/nova-theme backgrounds
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "lib"
import "services"
// Panel.qml is loaded by its name, and needs the types beside it.
import "plugins/settings" as Beside

// Settings as the shell opens and closes it. Closed half way through its
// changes, it stays until each is made, out of sight, and a page left does
// too; then it goes. Open, it shows what another program changed.
ShellRoot {
  id: root

  PageTest { id: test; seconds: 6 }

  readonly property string home: Quickshell.env("HOME")
  FileView { id: stateFile; path: root.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: link; path: root.home + "/nova-network-status"; printErrors: false; blockWrites: true }
  FileView { id: calls; path: root.home + "/stub-calls"; printErrors: false; blockAllReads: true }

  Panels {
    id: panels
    registry: QtObject {
      readonly property var manifests: ({ "nova.settings": { id: "nova.settings", kinds: ["panel"] } })
      function isOn(id) { return id in manifests }
      function has(manifest, kind) { return manifest.kinds.indexOf(kind) >= 0 }
      function entryUrl(manifest, kind) { return Qt.resolvedUrl("plugins/settings/Panel.qml") }
    }
    shell: QtObject {
      property var bar: null
      property var shellConfig: ({})
      property var appLibrary: null
      function serviceFor(id) { return null }
      function hide(id) { return panels.hide(id) }
    }
  }

  function state(transparent, shown) {
    stateFile.setText(JSON.stringify({
      has: { wifi: false, bluetooth: false, battery: false, firmware: false, dictation: false },
      bar: { transparent: transparent, widgets: [{ id: "nova.cpu", name: "CPU" }], shown: shown, hiddenTray: [], hiddenTrayNames: {} }, about: { computer: "Test" }
    }))
  }

  function called(line) {
    calls.reload()
    return (calls.text() || "").split("\n").indexOf(line) >= 0
  }

  function settings() { return panels.itemOf("nova.settings") }
  function window() { return settings() ? settings().data.find(part => part && part.contentItem !== undefined) : null }
  function row(label) { return window() ? test.row(window().contentItem, label) : null }
  function open(page) { panels.summon("nova.settings", JSON.stringify({ page: page })) }

  Component.onCompleted: {
    state(true, [])
    link.setText("iface\tenp1s0\ntype\tethernet\nip\t192.0.2.20\n")
    panels.sync()
    open("bar")
    test.when(() => row("Transparent") && row("CPU"), "Settings opens", closing)
  }

  function closing() {
    row("Transparent").clicked()
    row("CPU").clicked()
    panels.hide("nova.settings")
    test.same([panels.isOpen("nova.settings"), window().visible], [false, false], "closed with two changes to make, it is gone at once")
    test.when(() => called("nova-bar transparent false") && called("nova-bar put nova.cpu"), "and both are made", () => {
      test.when(() => settings() === null, "after which it is unloaded", () => {
        open("bar")
        test.when(() => row("Transparent"), "it opens again", again)
      })
    })
  }

  // Opened again before its change is made, it is the same one.
  function again() {
    const before = settings()
    row("CPU").clicked()
    panels.hide("nova.settings")
    open("bar")
    test.same([settings() === before, window().visible], [true, true], "opened again at once, it is the one there was")
    test.when(() => !before.busy, "the change is made", () => test.stays(() => settings() === before && window().visible, "and it stays open", outside))
  }

  function outside() {
    state(false, ["nova.cpu"])
    panels.shell.shellConfig = { version: 1 }
    test.when(() => row("Transparent") && !row("Transparent").checked && row("CPU").checked, "what another program changes in the shell's settings shows", () => {
      state(true, ["nova.cpu"])
      Commons.Color.loadColors('accent = "#62a0ea"')
      test.when(() => row("Transparent") && row("Transparent").checked, "and what comes with another theme", leaving)
    })
  }

  // A page with a command of its own.
  function leaving() {
    open("network")
    const chooser = () => row("DNS") ? test.all(row("DNS"), item => item.options !== undefined)[0] : null
    test.when(() => chooser() && !settings().busy, "Network shows the connection", () => {
      chooser().changed("Google")
      settings().page = "about"
      test.when(() => called("nova-dns Google"), "a page left half way through a change makes it", () => {
        open("network")
        test.when(() => chooser(), "Network, again", () => {
          chooser().changed("Cloudflare")
          panels.hide("nova.settings")
          test.when(() => called("nova-dns Cloudflare") && settings() === null, "and so does one closed", test.done)
        })
      })
    })
  }
}
