import QtQuick
import Quickshell
import Quickshell.Networking
import qs.Ui
import qs.Ui as Ui
import qs.Commons
import qs.Commons as Commons
import "../audio/menu"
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
  // Quickshell looks for NetworkManager once, as the shell starts, and of one
  // that stops later only the devices go.
  readonly property bool managed: networking.backend === NetworkBackendType.NetworkManager
  // The link, for Model.js. A cable that is in wins over Wi-Fi: the default
  // route takes it.
  readonly property var link: ({
    service: managed && !(vpn.nobody && devices.length === 0),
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
    elsewhere: vpn.asking !== ""
  }

  Vpn {
    id: vpn
    looking: network.opened && network.managed
    elsewhere: wifi.asking !== null
  }

  // NetworkManager looks for a sign-in page only now and then: it is asked
  // as the menu opens, so that a sign-in made meanwhile shows.
  onOpenedChanged: {
    if (!opened) return
    if (networking.canCheckConnectivity === true) networking.checkConnectivity()
    begin()
  }
  onEntriesChanged: if (!spot.shown) begin()

  // The keys begin on the first row, once there is one.
  function begin() {
    spot.start(entries.length > 0 ? entries[0].key : "switch")
  }

  // ---- the rows --------------------------------------------------------------

  readonly property var entries: Model.entries(wifi.places, link.service ? vpn.profiles : [], switchable && link.on)

  RowCursor {
    id: spot
    within: card.contentItem
    stops: (network.switchable ? ["switch"] : []).concat(network.entries.map(entry => entry.key))
    onShownChanged: if (shown) wifi.held = true
  }

  // What the row <key> shows.
  function describe(key) {
    if (key.startsWith("wifi:")) return describeNetwork(key.slice(5))
    if (key.startsWith("vpn:")) return describeVpn(key.slice(4))
    if (key !== "other") return ({})
    const job = !!wifi.doing && wifi.doing.ssid === ""
    const failure = wifi.failure && wifi.failure.ssid === "" ? wifi.failure : null
    return { icon: "󰐕", title: "Other network…", open: wifi.asking === "", busy: job, failed: !!failure,
      status: job ? Wifi.UNDERWAY.connect : failure ? failure.why : "" }
  }

  function describeNetwork(ssid) {
    const row = wifi.rows.get(ssid)
    if (!row) return ({})
    const job = wifi.doing && wifi.doing.ssid === ssid ? wifi.doing : wifi.joining === ssid ? { verb: "connect" } : null
    const failure = wifi.failure && wifi.failure.ssid === ssid ? wifi.failure : null
    const portal = row.connected && link.portal
    return {
      icon: Wifi.signalGlyph(row.gone ? 0 : row.signal), title: ssid, current: row.connected, faint: row.gone === true,
      open: wifi.asking === ssid, busy: !!job, failed: !job && !!failure,
      status: job ? Wifi.UNDERWAY[job.verb] : failure ? failure.why : row.gone ? "Out of reach" : portal ? "Sign in required" : row.connected ? "Connected" : "",
      mark: wifi.asks(row.security) ? "󰌾" : "",
      action: row.known && (!row.connected || portal) && !row.gone ? "󰅙" : "",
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
      status: busy ? (one.active ? Wifi.UNDERWAY.disconnect : Wifi.UNDERWAY.connect) : vpn.waiting === uuid ? "Waiting…" : failure ? failure.why : one.active ? "Connected" : "",
      detail: failure && !busy ? failure.detail : "",
      hint: busy || vpn.asking === uuid ? "" : one.active ? "Disconnect" : "Connect"
    }
  }

  function press(key) {
    // A click on another row puts a prompt away, and lets what it began go on.
    if (key.startsWith("vpn:")) wifi.asking = null
    else if (key !== "switch") vpn.putAway()
    if (key === "switch") toggleNetwork()
    else if (key === "other") wifi.asking === "" ? wifi.putAway() : wifi.ask("")
    else if (key.startsWith("vpn:")) vpn.toggle(key.slice(4))
    else if (link.portal && wifi.joined && key === "wifi:" + wifi.joined.name) {
      Quickshell.execDetached(["nova-launch-browser", Model.PORTAL_PAGE])
      close()
    } else if (key.startsWith("wifi:")) wifi.choose(key.slice(5))
  }

  readonly property bool asking: wifi.asking !== null || vpn.asking !== ""
  // One prompt at a time; put away, it hands the keys back.
  onAskingChanged: {
    if (asking) wifi.held = true
    else if (opened) card.listen()
  }

  function putAway() {
    if (vpn.asking !== "") vpn.giveUp()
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
    tip: network.link.wired ? "Ethernet" : wifi.joined ? Rows.line(wifi.joined.name) || "Wi-Fi" : Model.title(network.link) + ": " + Model.note(network.link).toLowerCase()
    onClicked: network.toggle()
  }

  // ---- the menu --------------------------------------------------------------

  QuickMenu {
    id: card
    widget: button
    host: network
    cursor: spot
    typing: network.asking
    tallest: Style.space(640)
    onMoved: dx => { spot.aside = dx > 0 }
    onPressed: {
      if (spot.aside && network.describe(spot.at).action) wifi.forget(spot.at.slice(5))
      else network.press(spot.at)
    }
    onStruck: letter => { if (letter === "w") network.toggleNetwork() }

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

    Text {
      visible: text !== ""
      width: parent.width
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      text: Model.emptyText(network.link, wifi.rows.size)
      color: Commons.Color.quieter(network.ink, Commons.Color.popups.background, 0.71)
      font { family: Style.font.family; pixelSize: Style.font.bodySmall }
    }

    Repeater {
      model: ScriptModel { values: Rows.groups(network.entries) }

      MenuSection {
        id: section
        required property string modelData
        title: modelData

        Repeater {
          model: ScriptModel { values: Rows.keys(network.entries, section.modelData) }

          MenuRow {
            id: row
            required property string modelData
            readonly property var shown: network.describe(modelData)

            menu: card
            place: modelData
            icon: shown.icon || ""
            title: shown.title || ""
            status: shown.status || ""
            failed: shown.failed === true
            detail: shown.detail || ""
            current: shown.current === true
            faint: shown.faint === true
            mark: shown.mark || ""
            action: shown.action || ""
            actionName: "Forget"
            hint: shown.hint || ""
            open: shown.open === true
            under: modelData.startsWith("vpn:") ? secret : join
            onClicked: network.press(modelData)
            onActed: wifi.forget(modelData.slice(5))

            Component {
              id: join
              JoinForm {
                id: form
                readonly property string ssid: row.modelData.slice(5)
                kind: row.modelData === "other" ? "hidden" : wifi.asksIdentity ? "enterprise" : "password"
                identity: kind === "enterprise" ? wifi.identityOf(ssid) : ""
                busy: !!wifi.doing && wifi.doing.ssid === ssid
                asksDomain: wifi.asksDomain
                note: wifi.note
                offersUnchecked: wifi.offersUnchecked
                indent: row.indent
                onDismissed: network.putAway()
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
                secret: Model.secretName(vpn.wanted)
                busy: row.shown.busy === true
                indent: row.indent
                onDismissed: network.putAway()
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
}
