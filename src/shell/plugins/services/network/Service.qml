import QtQuick
import Quickshell
import Quickshell.Networking
import "../../panels/network/Model.js" as Model
import "../../panels/network/Rows.js" as Rows

// A Wi-Fi network that wants a sign-in first says so once, in a notification
// whose click opens its page. One service for the session: each screen's bar
// has a network menu of its own.
Item {
  id: root

  // A test's stand-in, or NetworkManager.
  property var networking: Networking
  readonly property int connectivity: networking.connectivity
  // The Wi-Fi network in use, by card and name; "" with a cable in, which the
  // route takes first.
  readonly property string connection: {
    const devices = networking.devices ? networking.devices.values : []
    const wifi = Model.deviceOf(devices, DeviceType.Wifi)
    const wired = Model.deviceOf(devices, DeviceType.Wired)
    if (!wifi || !wifi.connected || !wifi.networks || (wired && wired.connected)) return ""
    const network = wifi.networks.values.find(one => one && one.connected)
    return network ? JSON.stringify([wifi.name, network.name]) : ""
  }
  property string told: ""

  function notificationCommand(name) {
    return ["nova-notification-send", "-u", "normal", "-g", "󰖩", "--",
      "Sign in to " + name, "Click to open the network's sign-in page.",
      "--exec", "nova-launch-browser", Model.PORTAL_PAGE]
  }

  function notifyPortal(name) {
    Quickshell.execDetached(notificationCommand(name))
  }

  // Once for a connection: what NetworkManager makes of a portal comes and
  // goes, until it is through it.
  function checkPortal() {
    if (connectivity === NetworkConnectivity.Full || connection !== told) told = ""
    if (connection === "" || connectivity !== NetworkConnectivity.Portal || told === connection) return
    told = connection
    notifyPortal(Rows.line(JSON.parse(connection)[1]) || "Wi-Fi")
  }

  onConnectionChanged: Qt.callLater(checkPortal)
  onConnectivityChanged: Qt.callLater(checkPortal)
  Component.onCompleted: Qt.callLater(checkPortal)

  property WifiKey wifiKey: WifiKey {
    networking: root.networking
    onTold: (glyph, words) => { if (root.shell) root.shell.summon("nova.osd", JSON.stringify({ icon: glyph, message: words })) }
  }

  // NetworkManager looks again only after minutes: behind a portal it is
  // asked each minute, so that a sign-in just made shows. Nobody signs in
  // while the computer is locked or its screens are dark.
  property var shell: null
  property var lock: typeof shell?.serviceFor === "function" ? shell.serviceFor("nova.lock") : null
  readonly property bool away: !!lock && (lock.locked === true || lock.darkened === true)
  property Timer recheck: Timer {
    interval: 60000
    repeat: true
    running: !root.away && root.connectivity === NetworkConnectivity.Portal && root.networking.canCheckConnectivity === true
    // At once as well: behind the lock it may have gone.
    triggeredOnStart: true
    onTriggered: root.networking.checkConnectivity()
  }
}
