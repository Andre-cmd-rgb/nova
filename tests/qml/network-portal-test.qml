// warns: Failed to create wl_display
// warns: The active compositor does not support hyprland_global_shortcuts_v1.
// warns: GlobalShortcut will not work.
import QtQuick
import Quickshell
import Quickshell.Networking
import "lib"
import "plugins/services/network" as Portal

// The notification of a network that wants a sign-in, on made-up networks: one
// for each connection, however NetworkManager's word of it comes and goes;
// and NetworkManager asked again behind a portal alone, not under the lock.
ShellRoot {
  id: test
  property var notices: []

  function check(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  QtObject {
    id: wifi
    property string name: "Café: $HOME; 'Wi-Fi'"
    property bool connected: true
  }

  QtObject {
    id: radio
    property string name: "wlan0"
    property int type: DeviceType.Wifi
    property bool connected: wifi.connected
    property var networks: ({ values: [wifi] })
  }

  QtObject {
    id: cable
    property int type: DeviceType.Wired
    property bool connected: false
  }

  QtObject {
    id: manager
    property int connectivity: NetworkConnectivity.Portal
    property var devices: ({ values: [radio, cable] })
    property bool canCheckConnectivity: true
    property int checks: 0
    function checkConnectivity() { checks++ }
  }

  QtObject {
    id: guard
    property bool locked: false
    property bool darkened: false
  }

  Portal.Service {
    id: portal
    networking: manager
    lock: guard
    function notifyPortal(name) { test.notices = test.notices.concat([notificationCommand(name)]) }
  }

  Waiter { id: waiter }

  // Each change, and how many notifications there have been in all after it.
  readonly property var changes: [
    ["NetworkManager's word comes and goes", 1, () => { manager.connectivity = NetworkConnectivity.Limited }],
    ["the same portal again", 1, () => { manager.connectivity = NetworkConnectivity.Portal }],
    ["online", 1, () => { manager.connectivity = NetworkConnectivity.Full }],
    ["a portal again after that", 2, () => { manager.connectivity = NetworkConnectivity.Portal }],
    ["another network", 3, () => { wifi.name = "Train" }],
    ["off it", 3, () => { wifi.connected = false }],
    ["on it again", 4, () => { wifi.connected = true }],
    ["with a cable in", 4, () => { cable.connected = true }],
    ["the cable out", 5, () => { cable.connected = false }],
    ["no device", 5, () => { manager.devices = { values: [] } }]
  ]

  Component.onCompleted: waiter.when(() => notices.length === 1, "behind a portal as the shell starts: a notification", () => {
    const command = notices[0]
    check("Nova's own, the network's name one word of it", [command[0], command.indexOf("--") < command.indexOf("Sign in to " + wifi.name)], ["nova-notification-send", true])
    check("a click opens the sign-in page", command.slice(-3), ["--exec", "nova-launch-browser", "http://networkcheck.kde.org/"])
    change(0)
  })

  function change(index) {
    if (index === changes.length) return asks()
    const [what, count, make] = changes[index]
    make()
    Qt.callLater(() => Qt.callLater(() => {
      check(what, notices.length, count)
      change(index + 1)
    }))
  }

  function asks() {
    const before = manager.checks
    portal.recheck.interval = 50
    waiter.when(() => manager.checks > before + 1, "behind a portal it is asked again and again", () => {
      guard.locked = true
      const locked = manager.checks
      waiter.stays(() => manager.checks === locked, "not while the computer is locked", () => {
        guard.locked = false
        waiter.when(() => manager.checks > locked, "asked again once it is unlocked", () => {
          manager.connectivity = NetworkConnectivity.Full
          const online = manager.checks
          waiter.stays(() => manager.checks === online, "nor online", () => {
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
