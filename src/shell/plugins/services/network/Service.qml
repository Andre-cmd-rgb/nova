import QtQuick
import Quickshell
import Quickshell.Networking

Item {
  id: root

  // The panel already uses this native NetworkManager subscription. One
  // service for the session keeps a bar on every screen from notifying twice.
  property var networking: Networking
  readonly property var devices: networking.devices ? networking.devices.values : []
  readonly property int connectivity: networking.connectivity
  readonly property var connection: wifiConnection()
  property string notifiedConnection: ""

  function wifiConnection() {
    var wifi = null
    for (var i = 0; i < devices.length; i++) {
      var device = devices[i]
      if (!device || !device.connected) continue
      // Match the panel's preference for wired when both links are up.
      if (device.type === DeviceType.Wired) return null
      if (device.type !== DeviceType.Wifi || !device.networks) continue
      var networks = device.networks.values
      for (var j = 0; j < networks.length; j++) {
        var network = networks[j]
        if (network && network.connected) {
          wifi = { key: JSON.stringify([device.name, network.name]), name: network.name || "Wi-Fi" }
          break
        }
      }
    }
    return wifi
  }

  function notificationCommand(name) {
    return ["nova-notification-send", "-u", "normal", "-g", "󰖩", "--",
      "Sign in to " + name, "Click to open the Wi-Fi sign-in page.",
      "--exec", "nova-launch-browser", "http://ping.archlinux.org/nm-check.txt"]
  }

  function notifyPortal(name) {
    Quickshell.execDetached(notificationCommand(name))
  }

  function checkPortal() {
    var key = connection ? connection.key : ""
    // Limited/none/unknown may flicker while the same portal still owns the
    // link. Only a full connection or a different link permits another toast.
    if (connectivity === NetworkConnectivity.Full || key !== notifiedConnection)
      notifiedConnection = ""
    if (!connection || connectivity !== NetworkConnectivity.Portal || notifiedConnection === key) return
    notifiedConnection = key
    notifyPortal(connection.name)
  }

  // Coalesce the device and connectivity updates from the same D-Bus change.
  onConnectionChanged: Qt.callLater(checkPortal)
  onConnectivityChanged: Qt.callLater(checkPortal)
  Component.onCompleted: Qt.callLater(checkPortal)

  // Behind a portal NetworkManager is asked to check the connection every
  // minute: on its own it asks again after a second, then twice as long
  // each time, up to the hour of 30-nova-connectivity.conf, and a sign-in
  // made in the browser half an hour on would read "Sign in required" for
  // as long again. Online in part (Limited: a link, but no answer from the
  // internet, as while the provider is down) it is asked every five
  // minutes, for the same backoff: the internet back would read Limited for
  // up to an hour, and what waits to be online (the update badge's check)
  // would wait as long. Online, or offline, it is not asked: a connection
  // that changes is checked by NetworkManager itself, and the network panel
  // asks as it opens.
  //
  // Nor while the lock is up or the screens are dark (the lock service's
  // locked and darkened): nobody can sign in then, and each check wakes the
  // Wi-Fi, all night for a laptop left locked behind a hotel's portal. As
  // the lock goes, or the screens light up, it is asked once at once, if it
  // would be asking.
  property var shell: null
  // The lock's service, or a test's stand-in; none, never away.
  property var lock: typeof shell?.serviceFor === "function" ? shell.serviceFor("nova.lock") : null
  readonly property bool away: !!lock && (lock.locked === true || lock.darkened === true)
  property int recheckEvery: 60000
  property int limitedRecheckEvery: 300000
  readonly property bool rechecking: !away && networking.canCheckConnectivity === true
    && (connectivity === NetworkConnectivity.Portal || connectivity === NetworkConnectivity.Limited)

  function recheckNow() {
    if (typeof networking.checkConnectivity === "function") networking.checkConnectivity()
  }

  // After the bindings have followed: rechecking is what it is once back.
  onAwayChanged: if (!away) Qt.callLater(function() { if (root.rechecking) root.recheckNow() })

  property Timer recheck: Timer {
    interval: root.connectivity === NetworkConnectivity.Limited ? root.limitedRecheckEvery : root.recheckEvery
    repeat: true
    running: root.rechecking
    onTriggered: root.recheckNow()
  }
}
