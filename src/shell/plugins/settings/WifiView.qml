import QtQuick
import Quickshell
import Quickshell.Networking
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/Wifi.js" as Wifi
import "../panels/network/Model.js" as Menu

// Wi-Fi: the radio, the network it is on, the others in reach, and the
// connection's details (NetworkView). The bar's menu lists the same
// networks with the same words (Commons/Wifi.js), and joins the ones that
// ask for an identity too (a school's or an office's): their server is
// checked there, in one place.
Column {
  id: root
  spacing: Style.spacing.huge

  property Item overlayParent: null
  // The welcome leaves the connection's details out.
  property bool details: true
  // NetworkManager, or a test's stand-in.
  property var networking: Networking

  readonly property var devices: networking.devices ? networking.devices.values.filter(one => one && one.type === DeviceType.Wifi) : []
  readonly property var device: devices.find(one => one.connected) || devices[0] || null
  readonly property var networkObjects: device && device.networks ? device.networks.values : []
  readonly property bool missing: networking.backend === NetworkBackendType.None
  readonly property bool blocked: networking.wifiHardwareEnabled === false
  readonly property bool radioOn: networking.wifiEnabled && !missing && !blocked

  // Plain values by name, never the networks themselves (Wifi.networkRow
  // says why); and the names as the lists have them. A list changes only as
  // a network comes, goes or is joined, and keeps its order under the
  // pointer: no row moves as one reaches for it.
  property var rows: ({})
  property var current: []
  property var known: []
  property var others: []

  // The action under way, one at a time as NetworkManager takes them, and
  // the one that failed.
  property string busySsid: ""
  property string busyKind: ""
  property string failedSsid: ""
  property string failure: ""
  // The network whose password is asked for.
  property string askingSsid: ""
  // One joined for the first time: NetworkManager keeps its password from
  // the first try, right or wrong.
  property string freshSsid: ""

  readonly property var reasons: ({
    NoSecrets: ConnectionFailReason.NoSecrets,
    WifiAuthTimeout: ConnectionFailReason.WifiAuthTimeout,
    WifiNetworkLost: ConnectionFailReason.WifiNetworkLost,
    WifiClientDisconnected: ConnectionFailReason.WifiClientDisconnected,
    WifiClientFailed: ConnectionFailReason.WifiClientFailed
  })
  readonly property string toTheMenu: "Join this one from the bar's Wi-Fi menu"

  Component.onCompleted: { scan(); sync() }
  Component.onDestruction: {
    endScan()
    if (busyKind === "") putAway()
  }
  onDeviceChanged: { scan(); sync() }
  onNetworkObjectsChanged: sync()

  // The bar's menu stops the scan as it closes, whoever began it: the page
  // begins it again, and ends the one it began itself.
  property var scanner: null
  property bool seen: true
  onSeenChanged: { scan(); sync() }
  function endScan() {
    if (scanner) scanner.scannerEnabled = false
    scanner = null
  }
  function scan() {
    if (!root.seen || scanner !== device) endScan()
    if (root.seen && device && !device.scannerEnabled) {
      device.scannerEnabled = true
      scanner = device
    }
  }

  // A network's signal changes, and a known one comes back, without a word.
  Timer {
    interval: 2000
    repeat: true
    running: root.seen
    onTriggered: { root.scan(); root.sync() }
  }

  function networkFor(ssid) {
    return networkObjects.find(one => one && one.name === ssid) || null
  }

  function sync() {
    const list = Wifi.rows(networkObjects)
    const now = {}
    for (const row of list) {
      now[row.ssid] = Object.assign(row, {
        secured: Wifi.asksForSecret(row.security, WifiSecurityType.Open, WifiSecurityType.Owe),
        enterprise: Wifi.isEnterprise(row.security, WifiSecurityType)
      })
    }
    rows = now
    current = inOrder(current, list.filter(row => row.connected))
    known = inOrder(known, list.filter(row => row.known && !row.connected))
    others = inOrder(others, list.filter(row => !row.known && !row.connected))
    if (busyKind !== "" && Wifi.arrived(busyKind, networkFor(busySsid))) finish("")
  }

  // The names of <list>; those in <before> as they stand there while the
  // pointer is on the page, and <before> itself where nothing changed.
  function inOrder(before, list) {
    let names = list.map(row => row.ssid)
    if (pointer.hovered) names = before.filter(name => names.indexOf(name) >= 0).concat(names.filter(name => before.indexOf(name) < 0))
    return names.join("\n") === before.join("\n") ? before : names
  }
  HoverHandler { id: pointer }

  function start(kind, ssid, action) {
    const network = networkFor(ssid)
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
    if (reason !== "") {
      failedSsid = busySsid
      failure = reason
    } else if (busyKind === "connect") {
      askingSsid = ""
      freshSsid = ""
    }
    busySsid = ""
    busyKind = ""
  }

  // The password is not given after all: the join ends, and a network that
  // was new is so again.
  function putAway() {
    const network = freshSsid !== "" ? networkFor(freshSsid) : null
    if (busyKind === "connect" && busySsid === askingSsid) finish("")
    askingSsid = freshSsid = failedSsid = failure = ""
    if (network && network.known && !network.connected) network.forget()
  }

  function join(ssid) {
    const row = rows[ssid]
    if (row.enterprise && !row.known) {
      failedSsid = ssid
      failure = toTheMenu
    } else if (!row.known && (row.security === WifiSecurityType.StaticWep || row.security === WifiSecurityType.DynamicWep)) {
      failedSsid = ssid
      failure = "Its WEP security is too old to join"
    } else if (row.secured && !row.known) {
      failedSsid = ""
      failure = ""
      askingSsid = ssid
    } else {
      start("connect", ssid, network => network.connect())
    }
  }

  Timer {
    id: giveUp
    interval: Wifi.PATIENCE
    onTriggered: root.finish(Wifi.TIMED_OUT[root.busyKind] || "")
  }

  Connections {
    target: root.busyKind === "connect" ? root.networkFor(root.busySsid) : null
    function onConnectionFailed(reason) {
      // A network joined again hears of its last failure once more.
      if (root.busyKind !== "connect") return
      const row = root.rows[root.busySsid] || {}
      const asks = Wifi.asksAgain(reason, row.secured, root.reasons)
      if (asks && row.enterprise) return root.finish(root.toTheMenu)
      if (asks) root.askingSsid = root.busySsid
      root.finish(Wifi.failureText(reason, row.secured, root.reasons))
    }
  }

  // ---- what shows

  component Network: ListRow {
    id: entry
    required property string modelData
    readonly property var row: root.rows[modelData] || ({})
    readonly property bool busy: root.busySsid === modelData
    label: modelData
    // A click anywhere on it joins; the buttons come with the pointer or the
    // keys, so that a long list stays one of names.
    clickable: row.connected !== true
    tabStop: false
    onClicked: root.join(modelData)
    readonly property bool reached: here.hovered || pieces.held || busy || root.failedSsid === modelData
    HoverHandler { id: here }
    detail: busy ? Wifi.UNDERWAY[root.busyKind] || ""
      : root.failedSsid === modelData && root.askingSsid !== modelData ? root.failure
      : row.connected ? "Connected" : row.enterprise ? "Asks for a user name" : row.secured === false ? "No password" : ""
    Row {
      id: pieces
      readonly property bool held: Array.from(children).some(child => child.activeFocus)
      spacing: Style.space(8)
      Button {
        visible: entry.row.known === true && !entry.row.connected
        text: "Forget"
        bordered: true
        tabStop: true
        opacity: !entry.reached ? 0 : root.busyKind === "" ? 1 : Style.disabledOpacity
        onClicked: root.start("forget", entry.modelData, network => network.forget())
      }
      Button {
        text: entry.row.connected ? "Disconnect" : "Join"
        bordered: true
        tabStop: true
        opacity: !entry.reached && !entry.row.connected ? 0 : root.busyKind === "" ? 1 : Style.disabledOpacity
        onClicked: {
          if (entry.row.connected) root.start("disconnect", entry.modelData, network => network.disconnect())
          else root.join(entry.modelData)
        }
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        leftPadding: Style.space(4)
        text: (entry.row.secured ? "󰌾 " : "") + Wifi.signalGlyph(entry.row.signal || 0)
        textFormat: Text.PlainText
        color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.7)
        font.family: Style.font.family
        font.pixelSize: Style.font.icon
        Accessible.role: Accessible.StaticText
        Accessible.name: (entry.row.secured ? "Secured, signal " : "Open, signal ") + (entry.row.signal || 0) + "%"
      }
    }
  }

  Section {
    Toggle {
      width: parent.width
      label: "Wi-Fi"
      detail: root.missing || root.blocked ? Menu.emptyText({ service: !root.missing, blocked: root.blocked }) : ""
      enabled: !root.missing && !root.blocked
      checked: root.radioOn
      onClicked: root.networking.wifiEnabled = !root.networking.wifiEnabled
    }
    Repeater {
      model: ScriptModel { values: root.radioOn ? root.current : [] }
      Network {}
    }
  }

  Loader {
    width: parent.width
    active: root.details
    visible: !!item && item.there
    sourceComponent: NetworkView {
      overlayParent: root.overlayParent
      networking: root.networking
    }
  }

  Section {
    title: "Known networks"
    visible: root.radioOn && root.known.length > 0
    Repeater {
      model: ScriptModel { values: root.known }
      Network {}
    }
  }

  Section {
    title: "Other networks"
    visible: root.radioOn
    Repeater {
      model: ScriptModel { values: root.others }
      Network {}
    }
    ListRow {
      visible: root.others.length === 0
      label: root.current.length + root.known.length === 0 ? "Looking for networks…" : "No other network in reach"
    }
  }

  Sheet {
    id: sheet
    readonly property bool joining: root.busyKind === "connect" && root.busySsid === root.askingSsid
    parent: root.overlayParent || root.Window.contentItem
    z: 100
    title: "Password for " + root.askingSsid
    first: password
    opened: root.askingSsid !== ""
    onOpenedChanged: {
      password.text = ""
      seen.checked = false
    }
    // Typed again after a refusal, over the one that was wrong.
    onJoiningChanged: if (!joining && opened) { password.forceActiveFocus(); password.selectAll() }
    onCanceled: root.putAway()
    onAccepted: join()

    function join() {
      const row = root.rows[root.askingSsid] || {}
      if (password.text === "") return
      const fault = Menu.passwordFault(password.text, row.security === WifiSecurityType.Sae)
      if (fault !== "") {
        root.failedSsid = root.askingSsid
        root.failure = fault
        return
      }
      if (!row.known) root.freshSsid = root.askingSsid
      root.start("connect", root.askingSsid, network => network.connectWithPsk(password.text))
    }

    TextField {
      id: password
      width: parent.width
      enabled: !sheet.joining
      echoMode: seen.checked ? TextInput.Normal : TextInput.Password
      Accessible.name: "Password"
    }
    Toggle {
      id: seen
      width: parent.width
      label: "Show password"
      onClicked: checked = !checked
    }
    Caption {
      width: parent.width
      visible: text !== ""
      text: sheet.joining ? Wifi.UNDERWAY.connect : root.failedSsid === root.askingSsid ? root.failure : ""
      color: sheet.joining ? Commons.Color.foreground : Commons.Color.urgent
    }
    actions: [
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: root.putAway() },
      Button { text: "Join"; primary: true; tabStop: true; enabled: password.text !== "" && !sheet.joining; onClicked: sheet.join() }
    ]
  }
}
