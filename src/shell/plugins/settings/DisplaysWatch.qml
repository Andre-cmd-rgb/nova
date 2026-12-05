import QtQuick
import Quickshell
import Quickshell.Hyprland
import "DisplaysModel.js" as Model

// While <active> (Settings' window open), a moment after Hyprland says the
// displays may have changed (DisplaysModel.displaysEvent: one came or went,
// the config was loaded again, Nova's displays.lua moved or rescaled them),
// <reread>: Settings reads them again, so the arrangement and each display's
// settings are never left as they were before a plug, the lid or a scale
// key. A burst (a dock's displays, the rules settle sends) is one read,
// 300 ms after its last event, once Hyprland has applied them.
Item {
  id: watch

  property bool active: false
  signal reread()

  // Hyprland's to tell, and asked only where there is one: without,
  // Quickshell warns that it has no Hyprland to connect to.
  readonly property bool hyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")

  function heard(name, data) {
    if (!active || !Model.displaysEvent(String(name), String(data))) return
    soon.restart()
  }

  onActiveChanged: if (!active) soon.stop()

  // Kept as a property: tests/qml/displays-watch-test.qml sees it run.
  property Timer soon: Timer {
    interval: 300
    onTriggered: watch.reread()
  }

  Connections {
    target: watch.hyprland ? Hyprland : null
    enabled: watch.active
    function onRawEvent(event) {
      watch.heard(event.name, event.data)
    }
  }
}
