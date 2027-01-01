import QtQuick
import Quickshell
import Quickshell.Networking
import qs.Ui
import qs.Ui as Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "Rows.js" as Rows
import "../../../Commons/Wifi.js" as Wifi

// The network on the bar: its icon is the link the computer is on, a cable or
// Wi-Fi with its bars. A click opens the menu: Wi-Fi's switch, the networks in
// reach, the one in use opening its sign-in page if it wants one, a hidden one
// by its name, and the VPNs there are profiles for. w turns Wi-Fi on or off, as does
// `nova-shell nova.network toggleNetwork`. Addresses, bands and DNS are on
// Settings' Wi-Fi page.
//
// Ui.Panel rather than Panel: qmllint cannot see qs.Ui, takes a bare Panel
// for this file, and then finds the file inside itself without end.
Ui.Panel {
  id: network
  widgetId: "nova.network"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // A test's stand-in, or NetworkManager.
  property var networking: Networking

  readonly property var devices: networking.devices ? networking.devices.values : []
  readonly property var port: Model.deviceOf(devices, DeviceType.Wired)
  // The link, for Model.js. A cable that is in wins over Wi-Fi: the default
  // route takes it.
  readonly property var link: ({
    service: networking.backend === NetworkBackendType.NetworkManager,
    radio: !!wifi.radio,
    port: !!port,
    wired: !!port && port.connected,
    blocked: networking.wifiHardwareEnabled === false,
    on: wifi.on,
    joined: !!wifi.joined,
    portal: networking.connectivity === NetworkConnectivity.Portal && !(port && port.connected)
  })
  readonly property bool switchable: link.service && link.radio && !link.blocked
  readonly property string glyph: Model.linkGlyph(link.wired, wifi.signalStrength)

  function toggleNetwork() {
    if (switchable) networking.wifiEnabled = !networking.wifiEnabled
  }

  Wireless {
    id: wifi
    networking: network.networking
    looking: network.opened
  }

  Vpn {
    id: vpn
    looking: network.opened && network.link.service
  }

  // NetworkManager looks for a sign-in page only now and then: it is asked
  // as the menu opens, so that a sign-in made meanwhile shows.
  onOpenedChanged: {
    if (!opened) return
    if (networking.canCheckConnectivity === true) networking.checkConnectivity()
    spot.shown = false
    begin()
  }
  onEntriesChanged: begin()

  // The keys begin on the first row, once there is one.
  function begin() {
    if (!spot.shown) spot.home(entries.length > 0 ? entries[0].key : "switch")
  }

  // ---- the rows --------------------------------------------------------------

  readonly property var entries: Model.entries(wifi.places, link.service ? vpn.profiles : [], switchable && link.on)

  Cursor {
    id: spot
    stops: (network.switchable ? ["switch"] : []).concat(network.entries.map(entry => entry.key))
    onShownChanged: if (shown) wifi.held = true
    onStepped: list.reveal(network.entries.findIndex(entry => entry.key === at))
  }

  // What the row <key> shows.
  function describe(key) {
    if (key.startsWith("wifi:")) return describeNetwork(key.slice(5))
    if (key.startsWith("vpn:")) return describeVpn(key.slice(4))
    if (key !== "other") return ({})
    const job = !!wifi.doing && wifi.doing.ssid === ""
    const failure = wifi.failure && wifi.failure.ssid === "" ? wifi.failure : null
    return { icon: "󰐕", title: "Other Network…", open: wifi.asking === "", busy: job, failed: !!failure,
      status: job ? Wifi.UNDERWAY.connect : failure ? failure.why : "" }
  }

  function describeNetwork(ssid) {
    const row = wifi.rows.get(ssid)
    if (!row) return ({})
    const job = wifi.doing && wifi.doing.ssid === ssid ? wifi.doing : null
    const failure = wifi.failure && wifi.failure.ssid === ssid ? wifi.failure : null
    const portal = row.connected && link.portal
    return {
      icon: Wifi.signalGlyph(row.gone ? 0 : row.signal), title: ssid, current: row.connected, faint: row.gone === true,
      open: wifi.asking === ssid, busy: !!job, failed: !job && !!failure,
      status: job ? Wifi.UNDERWAY[job.verb] : failure ? failure.why : row.gone ? "Out of reach" : portal ? "Sign in required" : row.connected ? "Connected" : "",
      mark: wifi.asks(row.security) ? "󰌾" : "",
      action: row.known && (!row.connected || portal) && !row.gone ? "󰅙" : "", actionName: "Forget",
      hint: job || row.gone || wifi.asking === ssid ? "" : portal ? "Sign in" : row.connected ? "Disconnect" : "Join"
    }
  }

  function describeVpn(uuid) {
    const one = vpn.named(uuid)
    if (!one) return ({})
    const busy = vpn.busy === uuid
    const failure = vpn.failure && vpn.failure.uuid === uuid ? vpn.failure : null
    return {
      icon: "󰖂", title: one.name, current: one.active, open: vpn.asking === uuid, busy: busy, failed: !busy && !!failure,
      status: busy ? (one.active ? Wifi.UNDERWAY.disconnect : Wifi.UNDERWAY.connect) : failure ? failure.why : one.active ? "Connected" : "",
      detail: failure && !busy ? failure.detail : "",
      hint: busy || vpn.asking === uuid ? "" : one.active ? "Disconnect" : "Connect"
    }
  }

  function press(key) {
    if (key === "switch") toggleNetwork()
    else if (key === "other") wifi.asking === "" ? wifi.putAway() : wifi.ask("")
    else if (key.startsWith("vpn:")) vpn.toggle(key.slice(4))
    else if (link.portal && wifi.joined && key === "wifi:" + wifi.joined.name) {
      Quickshell.execDetached(["nova-launch-browser", Model.PORTAL_PAGE])
      close()
    } else if (key.startsWith("wifi:")) wifi.choose(key.slice(5))
  }

  function forget(key) {
    if (describe(key).action) wifi.forget(key.slice(5))
  }

  readonly property bool asking: wifi.asking !== null || vpn.asking !== ""
  // One prompt at a time; put away, it hands the keys back.
  onAskingChanged: {
    if (asking) wifi.held = true
    else if (opened) keys.forceActiveFocus()
  }

  function putAway() {
    if (vpn.asking !== "") vpn.putAway()
    if (wifi.asking !== null) wifi.putAway()
  }

  Connections {
    target: wifi
    function onAskingChanged() { if (wifi.asking !== null) vpn.putAway() }
  }

  Connections {
    target: vpn
    function onAskingChanged() { if (vpn.asking !== "") wifi.putAway() }
  }

  // ---- the bar ---------------------------------------------------------------

  BarIcon {
    id: button
    anchors.fill: parent
    bar: network.bar
    glyph: network.glyph
    tip: network.link.wired ? "Ethernet" : wifi.joined ? wifi.joined.name || "Wi-Fi" : Model.title(network.link) + ": " + Model.note(network.link).toLowerCase()
    onClicked: network.toggle()
  }

  // ---- the menu --------------------------------------------------------------

  PanelSurface {
    id: card
    widget: button
    host: network
    keys: keys
    wantHeight: list.y + list.contentHeight
    tallest: Style.space(560)

    PanelKeys {
      id: keys
      anchors.fill: parent
      panel: network
      typing: network.asking
      Keys.onEscapePressed: event => {
        if (network.asking) network.putAway()
        else event.accepted = false
      }
      onStepped: (dx, dy) => spot.nudge(dx, dy, !!network.describe(spot.at).action)
      onActivated: {
        if (!spot.shown) return
        if (spot.aside) network.forget(spot.at)
        else network.press(spot.at)
      }
      onErased: if (spot.shown) network.forget(spot.at)
      onStruck: text => { if (text.toLowerCase() === "w") network.toggleNetwork() }

      Column {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top }
        spacing: Style.space(12)

        PanelHeader {
          glyph: network.glyph
          dimmed: !network.link.wired && !(network.link.service && network.link.radio && network.link.on)
          title: Model.title(network.link)
          note: Model.note(network.link)
          ink: network.ink

          end: ToggleSwitch {
            visible: network.switchable
            checked: wifi.on
            hasCursor: spot.on("switch")
            foreground: network.ink
            onHovered: on => { if (on) spot.point("switch") }
            onToggled: network.toggleNetwork()
            Accessible.role: Accessible.CheckBox
            Accessible.name: "Wi-Fi"
            Accessible.checked: checked
          }
        }

        PanelSeparator { visible: empty.visible || network.entries.length > 0 }

        Text {
          id: empty
          visible: text !== ""
          width: parent.width
          textFormat: Text.PlainText
          wrapMode: Text.WordWrap
          text: Model.emptyText(network.link, wifi.places.length)
          color: Commons.Color.quieter(network.ink, Commons.Color.popups.background, 0.71)
          font { family: Style.font.family; pixelSize: Style.font.body }
        }
      }

      MenuList {
        id: list
        anchors { left: parent.left; right: parent.right }
        y: head.height + (network.entries.length === 0 ? 0 : Style.space(empty.visible ? 16 : 8))
        height: Math.max(0, keys.height - y)

        model: ScriptModel { values: network.entries.map(entry => entry.key) }

        HoverHandler { onHoveredChanged: if (hovered) wifi.held = true }

        delegate: Column {
          id: entry
          required property string modelData
          required property int index
          readonly property var shown: network.describe(modelData)
          readonly property string heading: Rows.heading(network.entries, index)

          width: parent ? parent.width : 0
          spacing: Style.space(4)

          PanelSectionHeader {
            visible: entry.heading !== ""
            topPadding: entry.index > 0 ? Style.space(8) : Style.space(2)
            text: entry.heading
            foreground: network.ink
          }

          MenuRow {
            id: row
            width: parent.width
            cursor: spot
            stop: entry.modelData
            ink: network.ink
            icon: entry.shown.icon || ""
            title: entry.shown.title || ""
            status: entry.shown.status || ""
            failed: entry.shown.failed === true
            detail: entry.shown.detail || ""
            current: entry.shown.current === true
            faint: entry.shown.faint === true
            mark: entry.shown.mark || ""
            action: entry.shown.action || ""
            actionName: entry.shown.actionName || ""
            hint: entry.shown.hint || ""
            onClicked: network.press(entry.modelData)
            onActed: network.forget(entry.modelData)

            open: entry.shown.open === true
            under: entry.modelData.startsWith("vpn:") ? secret : join
            onHeightChanged: if (open) Qt.callLater(list.reveal, entry.index)
          }

          Component {
            id: join
            JoinForm {
              id: form
              readonly property string ssid: entry.modelData.slice(5)
              kind: entry.modelData === "other" ? "hidden" : wifi.enterprise(ssid) ? "enterprise" : "password"
              identity: kind === "enterprise" ? wifi.identityOf(ssid) : ""
              busy: entry.shown.busy === true
              asksDomain: wifi.asksDomain
              note: wifi.note
              offersUnchecked: wifi.offersUnchecked
              ink: network.ink
              indent: row.indent
              onSubmitted: typed => {
                if (kind === "hidden") wifi.joinHidden(typed.name, typed.password)
                else if (kind === "enterprise") wifi.joinEnterprise(ssid, typed.identity, typed.password, typed.domain, typed.checked)
                else if (!wifi.join(ssid, typed.password)) form.refuse()
              }
              Connections {
                target: wifi
                function onRefused() { form.refuse() }
              }
            }
          }

          Component {
            id: secret
            JoinForm {
              id: answer
              verb: "Connect"
              busy: entry.shown.busy === true
              ink: network.ink
              indent: row.indent
              onSubmitted: typed => vpn.answer(typed.password)
              Connections {
                target: vpn
                function onRefused() { answer.refuse() }
              }
            }
          }
        }
      }
    }
  }
}
