// stub: bin/nova-privacy nova-privacy
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/settings" as Settings

// Settings → Privacy as the menu's apps change while it is open. An app's
// desktop entry that comes (an install) gives its rows its name and its
// icon, the switches' and the sandboxed apps' list's alike, and the page
// reads nova privacy again, so that a Flatpak installed meanwhile is
// listed; one that goes takes the name and the icon away, back to the
// id's last part.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }
  function all(item, t) {
    let found = []
    for (const child of item.children) {
      if (t(child)) found.push(child)
      found = found.concat(all(child, t))
    }
    return found
  }
  function rows() {
    return all(page, i => i.label !== undefined && i.icon !== undefined && i.visible && i.parent.visible)
  }
  function labels(part) {
    return rows().map(i => i.label).filter(l => l.indexOf(part) >= 0)
  }
  function iconed(part) {
    return rows().filter(i => i.icon !== "").map(i => i.label).filter(l => l.indexOf(part) >= 0)
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 2400
    color: "black"
    Settings.PrivacyView { id: page; width: 600; shell: test.fakeShell }
  }

  property QtObject fakeShell: QtObject {
    function serviceFor(id) { return null }
    property QtObject appLibrary: QtObject {
      function iconSource(name) { return "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/nova-calculator.svg" }
    }
  }

  // What nova privacy says once a Flatpak more is installed.
  FileView { id: listFile; path: test.home + "/privacy-list"; printErrors: false; onSaved: test.installed() }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.same(false, true, what)
        test.end()
      }
    }
  }

  Component.onCompleted: {
    Privacy.entries = []
    Privacy.groups = []
    Qt.callLater(() => when(() => page.listed, "the page reads nova privacy", listed))
  }

  function listed() {
    same(labels("Maps"), ["Maps", "Maps"], "before: Maps by its id's last part, a switch and a row")
    same(iconed(""), [], "  and no icons")
    listFile.setText(JSON.stringify({ store: true, apps: [
      { id: "org.example.Maps", flatpak: true, direct: [], permissions: { location: "no" } },
      { id: "org.example.New", flatpak: true, direct: [], permissions: { location: "yes" } }
    ], location: { service: false, weather: "", nightlight: "" } }) + "\n")
  }

  function installed() {
    Privacy.entries = [
      { id: "org.example.Maps", name: "Maps and Places", icon: "maps", startupClass: "", command: ["maps"] },
      { id: "org.example.New", name: "New", icon: "new", startupClass: "", command: ["new"] }
    ]
    same(labels("Maps"), ["Maps and Places", "Maps and Places"], "an entry that comes names Maps' switch and row")
    same(iconed("Maps"), ["Maps and Places", "Maps and Places"], "  and gives both its icon")
    when(() => labels("New").length === 2, "a Flatpak installed while the page is open is listed", () => {
      same(labels("New"), ["New", "New"], "a Flatpak installed while the page is open is listed: the page reads nova privacy again")
      Privacy.entries = []
      same(labels("Maps"), ["Maps", "Maps"], "an entry that goes: its id's last part again")
      same(iconed(""), [], "  and no icons")
      end()
    })
  }

  function end() {
    // Not left holding this test's entries as the test ends.
    Privacy.entries = []
    console.log("DONE")
    Qt.quit()
  }
}
