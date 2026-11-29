import QtQuick
import Quickshell
import Quickshell.Networking
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/Wifi.js" as Wifi

// Wi-Fi's page in Settings: the radio, the network it is on, the others in
// reach, and below them the connection's addresses, its band and the DNS
// (WifiLinkView). The bar's Wi-Fi menu stays the quick way in, and joins the
// enterprise (802.1X) networks this page leaves to it: those ask for an
// identity too, and their server is checked there, in one place
// (panels/network/bin/join-enterprise), known ones too once their saved
// secrets fail. The two list the same networks, in the same order, with the
// same bars and words (Commons/Wifi.js).
//
// NetworkManager is read, and Wi-Fi acted on, through Quickshell.Networking
// (<networking>, which a test gives a stand-in of its own).
Column {
  id: root
  spacing: Style.space(22)

  // Below the networks, the connection's addresses, band and DNS.
  property bool details: true

  property var networking: Networking

  readonly property var devices: networking.devices ? networking.devices.values : []
  readonly property var device: {
    var fallback = null
    for (var i = 0; i < devices.length; i++) {
      var d = devices[i]
      if (!d || d.type !== DeviceType.Wifi) continue
      if (d.connected) return d
      if (!fallback) fallback = d
    }
    return fallback
  }
  readonly property var networkObjects: device && device.networks ? device.networks.values : []
  readonly property bool radioOn: networking.wifiEnabled

  // Plain snapshots, never the WifiNetwork objects themselves
  // (Wifi.networkRow says why), with whether each takes a password and is an
  // enterprise one. Actions look the network up again by name.
  property var rows: []
  property string rowsText: ""
  readonly property var current: rows.length > 0 && rows[0].connected ? rows[0] : null
  readonly property var known: rows.filter(function (r) { return r.known && !r.connected })
  readonly property var others: rows.filter(function (r) { return !r.known && !r.connected })

  // One action at a time, the way NetworkManager takes them.
  property string busySsid: ""
  property string busyKind: ""
  property string failedSsid: ""
  property string failure: ""
  // The row asking for a password, and what is typed into it.
  property string askingSsid: ""

  // Scanning lives on the shared device, and the bar's Wi-Fi menu turns it
  // off as it closes, whoever turned it on. So while this page is open it
  // turns scanning back on whenever it finds it off, and as it goes, turns it
  // off only if it was the one to turn it on.
  property var scanner: null

  function scan() {
    if (scanner && scanner !== device) {
      scanner.scannerEnabled = false
      scanner = null
    }
    if (device && !device.scannerEnabled) {
      device.scannerEnabled = true
      scanner = device
    }
  }

  Component.onCompleted: { scan(); sync() }
  Component.onDestruction: if (scanner) scanner.scannerEnabled = false
  onDeviceChanged: { scan(); sync() }
  onNetworkObjectsChanged: sync()

  function networkFor(ssid) {
    for (var i = 0; i < networkObjects.length; i++)
      if (networkObjects[i] && networkObjects[i].name === ssid) return networkObjects[i]
    return null
  }

  function needsPassword(security) {
    return Wifi.asksForSecret(security, WifiSecurityType.Open, WifiSecurityType.Owe)
  }

  // ConnectionFailReason's values by name, for Wifi.js.
  readonly property var reasons: ({
    NoSecrets: ConnectionFailReason.NoSecrets,
    WifiAuthTimeout: ConnectionFailReason.WifiAuthTimeout,
    WifiNetworkLost: ConnectionFailReason.WifiNetworkLost,
    WifiClientDisconnected: ConnectionFailReason.WifiClientDisconnected,
    WifiClientFailed: ConnectionFailReason.WifiClientFailed
  })

  function sync() {
    var list = Wifi.rows(networkObjects).map(function (row) {
      return Object.assign(row, {
        secured: needsPassword(row.security),
        enterprise: Wifi.isEnterprise(row.security, WifiSecurityType)
      })
    })
    var text = JSON.stringify(list)
    if (text !== rowsText) {
      rowsText = text
      rows = list
    }

    if (busyKind !== "" && Wifi.arrived(busyKind, networkFor(busySsid))) finish("")
  }

  function start(kind, ssid, action) {
    var network = networkFor(ssid)
    if (busyKind !== "" || !network) return
    busySsid = ssid
    busyKind = kind
    failedSsid = ""
    failure = ""
    action(network)
    giveUp.restart()
  }

  function finish(reason) {
    giveUp.stop()
    if (reason.length > 0) {
      failedSsid = busySsid
      failure = reason
    } else if (busyKind === "connect") {
      askingSsid = ""
    }
    busySsid = ""
    busyKind = ""
  }

  // What an enterprise network's row says where it would ask for secrets:
  // a password alone, here, would never join it.
  readonly property string toTheMenu: "Join this one from the bar's Wi-Fi menu."

  function join(row) {
    if (row.enterprise && !row.known) {
      failedSsid = row.ssid
      failure = toTheMenu
    } else if (row.secured && !row.known) {
      askingSsid = row.ssid
    } else {
      start("connect", row.ssid, function (n) { n.connect() })
    }
  }

  function joinWith(ssid, password) {
    if (password.length === 0) return
    start("connect", ssid, function (n) { n.connectWithPsk(password) })
  }

  // The radio's on/off, and a scan's results, arrive without a signal for the
  // networks already listed: a light poll keeps the rows true, and the
  // scanning on.
  Timer {
    interval: 2000
    repeat: true
    running: true
    onTriggered: { root.scan(); root.sync() }
  }

  Timer {
    id: giveUp
    interval: Wifi.PATIENCE
    onTriggered: root.finish(Wifi.TIMED_OUT[root.busyKind] || "")
  }

  // finish() takes the target away while its handler runs, and the network
  // joined again later is then told its failure twice: the second time,
  // with the join over, is passed over.
  Connections {
    target: root.busyKind === "connect" ? root.networkFor(root.busySsid) : null
    function onConnectionFailed(reason) {
      if (root.busyKind !== "connect") return
      var row = root.rows.filter(function (r) { return r.ssid === root.busySsid })[0]
      var secured = !!row && row.secured
      var asks = Wifi.asksAgain(reason, secured, root.reasons)
      if (asks && row.enterprise) {
        root.finish(root.toTheMenu)
        return
      }
      if (asks) root.askingSsid = root.busySsid
      root.finish(Wifi.failureText(reason, secured, root.reasons))
    }
  }

  Section {
    Toggle {
      width: parent.width
      label: "Wi-Fi"
      checked: root.radioOn
      onClicked: root.networking.wifiEnabled = !root.networking.wifiEnabled
    }
  }

  // Outside the lists, so a refresh of the rows never takes what is typed.
  Section {
    title: "PASSWORD FOR " + root.askingSsid.toUpperCase()
    visible: root.radioOn && root.askingSsid.length > 0
    Row {
      spacing: Style.space(8)
      TextField {
        id: password
        width: Style.space(260)
        echoMode: TextInput.Password
        placeholderText: "Password"
        onAccepted: root.joinWith(root.askingSsid, text)
        onVisibleChanged: if (visible) { text = ""; forceActiveFocus() }
      }
      Button {
        text: root.busyKind === "connect" ? Wifi.UNDERWAY.connect : "Join"
        bordered: true
        onClicked: root.joinWith(root.askingSsid, password.text)
      }
      Button {
        text: "Cancel"
        bordered: true
        onClicked: root.askingSsid = ""
      }
    }
    Caption {
      width: parent.width
      visible: root.failedSsid === root.askingSsid && root.failure.length > 0
      text: root.failure
    }
  }

  Section {
    title: "CONNECTED"
    visible: root.radioOn && !!root.current
    Repeater {
      model: root.current ? [root.current] : []
      delegate: networkRow
    }
  }

  Section {
    title: "KNOWN NETWORKS"
    visible: root.radioOn && root.known.length > 0
    Repeater {
      model: root.known
      delegate: networkRow
    }
  }

  Section {
    title: "OTHER NETWORKS"
    visible: root.radioOn
    Repeater {
      model: root.others
      delegate: networkRow
    }
    Caption {
      width: parent.width
      visible: root.others.length === 0
      text: root.rows.length === 0 ? "Searching…" : "No networks found"
    }
  }

  // The addresses, the band and the DNS, which the welcome leaves out.
  Loader {
    width: parent.width
    active: root.details
    visible: active
    sourceComponent: WifiLinkView {}
  }

  Component {
    id: networkRow

    Line {
      id: entry
      required property var modelData
      readonly property bool busy: root.busySsid === modelData.ssid && root.busyKind !== ""
      label: modelData.ssid
      detail: {
        if (entry.busy) return Wifi.UNDERWAY[root.busyKind]
        if (root.failedSsid === entry.modelData.ssid && root.failure.length > 0) return root.failure
        var parts = [Wifi.signalGlyph(entry.modelData.signal) + " " + entry.modelData.signal + "%"]
        parts.push(entry.modelData.enterprise ? "Enterprise" : entry.modelData.secured ? "Secured" : "Open")
        return parts.join("  ·  ")
      }

      Row {
        spacing: Style.space(8)
        Button {
          visible: entry.modelData.connected
          text: "Disconnect"
          bordered: true
          onClicked: root.start("disconnect", entry.modelData.ssid, function (n) { n.disconnect() })
        }
        Button {
          visible: entry.modelData.known && !entry.modelData.connected
          text: "Forget"
          bordered: true
          onClicked: root.start("forget", entry.modelData.ssid, function (n) { n.forget() })
        }
        Button {
          visible: !entry.modelData.connected && root.askingSsid !== entry.modelData.ssid
          text: "Join"
          bordered: true
          onClicked: root.join(entry.modelData)
        }
      }
    }
  }
}
