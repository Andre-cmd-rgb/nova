pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.UPower

// Which power policy holds, the battery's or the plugged-in one: what the
// power modes go by (nova-power-profile), as against whether the battery is
// charging, which is UPower's. Where Nova's power policy runs (the ThinkPad
// P1 Gen 4i), it is the one nova-power last applied, which is the battery's
// on a USB-C charger too (docs/power.md); elsewhere UPower's plugged in or
// not. NOVA_POWER_SOURCE names another file, for the tests.
QtObject {
  id: source

  // "ac" or "battery" as nova-power wrote it; "" with no such file.
  property string applied: ""
  readonly property bool battery: applied === "battery" || (applied === "" && UPower.onBattery)

  function take(text) {
    const read = String(text || "").trim()
    applied = read === "ac" || read === "battery" ? read : ""
  }

  property WatchedFile file: WatchedFile {
    path: Quickshell.env("NOVA_POWER_SOURCE") || "/run/nova-power.source"
    onLoaded: source.take(text())
    onLoadFailed: source.take("")
  }
}
