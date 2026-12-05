// stub: bin/nova-settings nova-settings
// stub: bin/nova-power-profile nova-power-profile
// stub: bin/nova-battery nova-battery
// stub: bin/nova-shortcuts nova-shortcuts
// stub: bin/nova-monitor nova-monitor-list
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "lib"

// Settings' window and Hyprland's display events (Panel.qml's
// DisplaysWatch): open, a display plugged in has Settings read the displays
// again (`nova-monitor list --json`, SettingsState.loadDisplays) and show
// them; closed, it reads nothing. The events come from a stand-in for
// Hyprland, as Quickshell's Hyprland sends them (rawEvent).
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  Waiter { id: waiter }

  FileView { id: stateFile; path: test.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: listFile; path: test.home + "/monitor-list.json"; printErrors: false; blockWrites: true }
  FileView { id: calls; path: test.home + "/monitor-calls"; printErrors: false; blockAllReads: true }

  QtObject {
    id: hyprland
    signal rawEvent(var event)
  }

  Settings.Panel { id: settings }

  property var watch: null

  function display(name, x) {
    return { name: name, label: name, enabled: true, focused: false, x: x, y: 0, width: 1920, height: 1200,
      logicalWidth: 1920, logicalHeight: 1200, mirrorOf: "", saved: false, modes: [], scales: [1] }
  }

  function callCount() {
    calls.reload()
    return calls.text().split("\n").filter(l => l !== "").length
  }

  function shown() {
    const listing = settings.info.displays
    return listing && listing.displays ? listing.displays.map(d => d.name) : []
  }

  function begin() {
    stateFile.setText(JSON.stringify({ displays: { displays: [display("eDP-1", 0)], pending: null } }))
    listFile.setText(JSON.stringify({ displays: [display("eDP-1", 0), display("DP-5", 1920)], pending: null }))
    watch = all(settings, item => item.objectName === "displaysWatch")[0] || null
    same(watch !== null, true, "Settings has the watch")
    watch.source = hyprland
    same(watch.active, false, "closed, it does not listen")
    hyprland.rawEvent({ name: "monitoradded", data: "DP-5" })
    waiter.stays(() => callCount() === 0, "closed, a display plugged in reads nothing", opened)
  }

  function opened() {
    settings.open(JSON.stringify({ page: "displays" }))
    same(watch.active, true, "open, it listens")
    waiter.when(() => settings.loaded && shown().length === 1, "the state is read as it opens", () => {
      hyprland.rawEvent({ name: "monitoraddedv2", data: "3,DP-5,Lenovo Group Limited L27h-4A UPHTD4K5" })
      waiter.when(() => callCount() === 1 && shown().length === 2, "a display plugged in: the displays read again, and shown", () => {
        same(calls.text().trim(), "list --json", "through nova-monitor list --json")
        same(shown(), ["eDP-1", "DP-5"], "both displays shown")
        settings.close()
        same(watch.active, false, "closed again, it stops listening")
        finish()
      })
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
