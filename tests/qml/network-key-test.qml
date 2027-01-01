// warns: Failed to create wl_display
// warns: $HYPRLAND_INSTANCE_SIGNATURE is unset. Cannot connect to hyprland.
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
import QtQuick
import Quickshell
import Quickshell.Networking
import "lib"
import "plugins/services/network" as Network

// The Wi-Fi key: the kernel switches the radio, and the shell says which way it
// went, once. Where the kernel's switch did nothing for it, NetworkManager is
// asked; with no Wi-Fi in the computer the key says nothing.
ShellRoot {
  id: test

  property var shown: []

  function check(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  QtObject {
    id: manager
    property int connectivity: NetworkConnectivity.Full
    property bool wifiEnabled: true
    property bool wifiHardwareEnabled: true
    property var devices: ({ values: [{ type: DeviceType.Wifi, connected: false }] })
  }

  Network.Service {
    id: service
    networking: manager
    shell: QtObject {
      function serviceFor(id) { return null }
      function summon(id, fields) { test.shown = test.shown.concat([id + " " + JSON.parse(fields).message]) }
    }
  }

  Waiter { id: waiter }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    manager.wifiEnabled = false
    manager.wifiEnabled = true
    check("Wi-Fi turned off and on elsewhere says nothing", shown, [])
    service.wifiKey.press()
    manager.wifiEnabled = false
    check("the kernel turned it off", shown, ["nova.osd Wi-Fi off"])
    service.wifiKey.press()
    manager.wifiEnabled = true
    check("and on", shown.slice(1), ["nova.osd Wi-Fi on"])
    shown = []
    service.wifiKey.settling.interval = 100
    waiter.stays(() => shown.length === 0 && manager.wifiEnabled, "nothing more comes of either", ignored)
  })

  function ignored() {
    manager.wifiEnabled = false
    service.wifiKey.press()
    waiter.when(() => shown.length > 0, "a press the kernel's switch did nothing for", () => {
      check("NetworkManager turns it on", [manager.wifiEnabled, shown], [true, ["nova.osd Wi-Fi on"]])
      shown = []
      service.wifiKey.press()
      service.wifiKey.press()
      waiter.when(() => shown.length > 0, "two presses at once", () => {
        check("are for no change", [manager.wifiEnabled, shown], [true, ["nova.osd Wi-Fi on"]])
        shown = []
        manager.wifiEnabled = manager.wifiHardwareEnabled = false
        service.wifiKey.press()
        waiter.when(() => shown.length > 0, "with the computer's own switch off", () => {
          check("it stays off, and says so", [manager.wifiEnabled, shown], [false, ["nova.osd Wi-Fi off"]])
          shown = []
          manager.devices = { values: [] }
          service.wifiKey.press()
          waiter.stays(() => shown.length === 0, "no Wi-Fi in the computer: nothing", () => {
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
