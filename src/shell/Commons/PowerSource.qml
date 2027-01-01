pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower

// Whether the computer runs on its battery, as the power modes go by it: UPower's
// word. A test has no UPower, and writes "ac" or "battery" to the file
// NOVA_POWER_SOURCE names.
QtObject {
  id: source

  property string applied: ""
  readonly property bool battery: applied === "battery" || (applied === "" && UPower.onBattery)

  function take(text) {
    const read = String(text || "").trim()
    applied = read === "ac" || read === "battery" ? read : ""
  }

  property WatchedFile file: WatchedFile {
    path: Quickshell.env("NOVA_POWER_SOURCE") || ""
    onLoaded: source.take(text())
    onLoadFailed: source.take("")
  }
}
