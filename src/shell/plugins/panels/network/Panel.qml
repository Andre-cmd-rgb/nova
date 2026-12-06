import QtQuick
import QtQuick.Controls
import Quickshell.Io
import Quickshell.Networking
import qs.Ui
import qs.Ui as Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "../../../Commons/Wifi.js" as Wifi

// The network on the bar: its icon is the link the computer is on, Wi-Fi
// with its bars, a cable, or none. A click opens the panel: Wi-Fi's switch,
// the networks in range, which a click joins or leaves (a known one can be
// forgotten), and the way to Settings' Wi-Fi page, which has the rest: the
// addresses, the band and the DNS. w in the panel turns Wi-Fi on or off, as
// does `nova-shell nova.network toggleNetwork`.
//
// NetworkManager is read, and Wi-Fi acted on, through Quickshell.Networking
// (<networking>, which a test gives a stand-in of its own). A WPA
// Enterprise network is joined through nmcli by bin/join-enterprise, its
// server checked first; when that check fails, the prompt says so and
// offers to join without it, or to edit what was typed. The keys and the
// pointer move one cursor, from the Wi-Fi switch at the top down to the
// networks and Settings. The networks' rows, and what they say, are
// Commons/Wifi.js's, which Settings' Wi-Fi page reads too.
//
// Ui.Panel rather than Panel: qmllint cannot see qs.Ui, takes a bare Panel
// for this file, and then finds the file inside itself, through its
// components, without end.
Ui.Panel {
  id: network
  widgetId: "nova.network"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property color dim: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.71)
  readonly property color faint: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.67)
  readonly property color urgent: bar.urgent
  readonly property string typeface: bar.fontFamily
  // The cursor's fill on a row, and the fill of the network in use.
  readonly property color rowFill: bar ? Style.hoverFillFor(ink, Commons.Color.accent) : "transparent"
  readonly property color inUseFill: bar ? Style.selectedFillFor(ink, Commons.Color.accent) : "transparent"

  // ---- the link ------------------------------------------------------------

  property var networking: Networking
  readonly property bool nmRunning: networking.backend === NetworkBackendType.NetworkManager
  readonly property var hardware: networking.devices ? networking.devices.values : []
  readonly property var wireless: deviceOf(DeviceType.Wifi)
  readonly property var wired: deviceOf(DeviceType.Wired)
  readonly property var inRange: wireless && wireless.networks ? wireless.networks.values : []
  readonly property var joined: inRange.find(function(n) { return n && n.connected }) || null
  // A cable that is up wins over Wi-Fi: the default route takes it.
  readonly property string medium: wired && wired.connected ? "ethernet" : joined ? "wifi" : "disconnected"
  readonly property string glyph: Model.linkGlyph(medium, joined ? Wifi.signalOf(joined) : -1)
  readonly property bool portal: networking.connectivity === NetworkConnectivity.Portal
  // A switch only for a radio there is: on a wired machine it would read
  // "off" beside a live link.
  readonly property bool switchable: nmRunning && !!wireless

  // The device of a type, the connected one first: an idle port may be
  // listed before the one in use.
  function deviceOf(type) {
    var all = hardware.filter(function(d) { return d && d.type === type })
    return all.find(function(d) { return d.connected }) || all[0] || null
  }

  function named(ssid) {
    return inRange.find(function(n) { return n && n.name === ssid }) || null
  }

  function toggleNetwork() {
    if (!nmRunning) return
    networking.wifiEnabled = !networking.wifiEnabled
    Qt.callLater(function() { network.refresh(true) })
  }

  // Wi-Fi turned off, here or anywhere: no network is left to join, and an
  // open prompt goes.
  readonly property bool wifiOn: networking.wifiEnabled
  onWifiOnChanged: if (!wifiOn) ask.drop()

  // ---- the networks in range -----------------------------------------------

  // As plain rows, never the networks themselves (Wifi.networkRow says why),
  // taken anew only when what they show changed: the list makes every row
  // again for new rows, an open prompt among them, and each scan moves a
  // network's signal by a little, mostly within the same bars. Made only
  // while the panel is open, and anew as it opens (refresh): closed, it
  // reads no network's signal but that of the one it is on (the bar's
  // bars), and NetworkManager's scans cost it no more than an action's end.
  property var rows: []
  property string rowsShown: "[]"
  property bool scanning: false

  onRowsChanged: cursor.keepRow()

  function syncRows() {
    if (busy) settle(doing.ssid)
    joinedMeanwhile()
    if (!opened) return
    var list = Wifi.rows(inRange)
    var shown = JSON.stringify(list.map(function(row) {
      return [row.ssid, row.connected, row.known, row.security, Wifi.signalGlyph(row.signal)]
    }))
    if (shown === rowsShown) return
    rowsShown = shown
    rows = list
  }

  function rowAt(ssid) {
    return rows.findIndex(function(r) { return r.ssid === ssid })
  }

  function locked(security) {
    return Wifi.asksForSecret(security, WifiSecurityType.Open, WifiSecurityType.Owe)
  }

  // ConnectionFailReason's values by name, for the model.
  readonly property var reasons: ({
    NoSecrets: ConnectionFailReason.NoSecrets,
    WifiAuthTimeout: ConnectionFailReason.WifiAuthTimeout,
    WifiNetworkLost: ConnectionFailReason.WifiNetworkLost,
    WifiClientDisconnected: ConnectionFailReason.WifiClientDisconnected,
    WifiClientFailed: ConnectionFailReason.WifiClientFailed
  })

  // One thing done to a network at a time, { ssid, verb, scripted, run }:
  // a connect, disconnect or forget, which its row shows while it runs;
  // `scripted` for an enterprise join, which its script's end tells
  // (enterpriseEnded); `run` counts the actions, so that a script's end is
  // told to its own. A failure, { ssid, why, unconfirmed, verb }, shows on
  // its row until the next action, or a connect's until the network joins
  // after all; `unconfirmed` when the network's server could not be
  // confirmed, and the prompt offers to join without the check.
  property var doing: null
  property var failure: null
  property int runs: 0
  readonly property bool busy: doing !== null

  function act(verb, ssid, run, scripted) {
    var target = named(ssid)
    if (busy || !target) return
    doing = { ssid: target.name || "", verb: verb, scripted: !!scripted, run: ++runs }
    failure = null
    run(target)
    patience.interval = scripted ? Model.ENTERPRISE_PATIENCE : Wifi.PATIENCE
    patience.restart()
  }

  // The action on <ssid> ends once its network is where it was sent, or
  // gone from range (Wifi.arrived), as Settings' Wi-Fi page has it; an
  // enterprise join, while its script runs, only once joined: a network
  // missing from a scan may be joining all the same, and the script tells
  // how it went (enterpriseEnded).
  function settle(ssid) {
    if (!busy || doing.ssid !== ssid) return
    var verb = doing.verb
    var n = named(ssid)
    if (!Wifi.arrived(verb, n)) return
    if (doing.scripted && !n) return
    patience.stop()
    if (verb === "connect") ask.drop()
    failure = null
    doing = null
    refresh()
  }

  // A network joined while nothing of the panel's is under way for it
  // (NetworkManager finishing a join its script left to it, past the
  // sign-in, or joining it by itself): its prompt has nothing left to ask,
  // nor its row a failure to tell.
  function joinedMeanwhile() {
    var under = busy ? doing.ssid : ""
    var joined = function(ssid) { return ssid !== "" && ssid !== under && !!(named(ssid) || {}).connected }
    if (failure && failure.verb === "connect" && joined(failure.ssid)) failure = null
    if (joined(ask.ssid)) ask.drop()
  }

  function fail(n, reason) {
    if (!n || !busy || doing.ssid !== (n.name || "")) return
    // An enterprise join's script knows more once it ends (Model.UNCONFIRMED):
    // NetworkManager's reason waits for it.
    if (doing.scripted) {
      doing.reason = reason
      return
    }
    patience.stop()
    failure = { ssid: doing.ssid, why: Wifi.failureText(reason, locked(n.security), reasons), verb: doing.verb }
    doing = null
    refresh()
  }

  // A click on a row: leave the network it is on, open its prompt, or join
  // it. The prompt is a network's it has no secret for, or one already open
  // under the row (a known network's, opened when its saved secret failed):
  // never a join of the saved profile then. Its fields show at once, with
  // what was typed, in place of a failure left from before (as Edit does).
  // A row may outlive its network; then nothing happens, rather than
  // something to another network.
  function joinOrLeave(row) {
    if (row.connected) {
      act("disconnect", row.ssid, function(n) { n.disconnect() })
    } else if (ask.ssid === row.ssid || (locked(row.security) && !row.known)) {
      edit(row.ssid)
      ask.open(row.ssid)
    } else {
      act("connect", row.ssid, function(n) { n.connect() })
    }
  }

  // The fields of <ssid>'s prompt again, with what was typed, in place of
  // the failure it shows.
  function edit(ssid) {
    if (failure && failure.ssid === ssid) failure = null
  }

  function forget(ssid) {
    act("forget", ssid, function(n) { n.forget() })
  }

  // Enter or the tick in a row's prompt: the passphrase, and for WPA
  // Enterprise the identity with it, the server checked unless the user
  // chose otherwise in this prompt (joinUnchecked), against its domain
  // (ask.checked), or as a profile of anything else's for the network and
  // the identity's realm checks it (ask.saved), whose checks the script
  // takes. With no domain to check it against, nothing is joined: the
  // prompt asks for it, the keys go there, and the one way on without it,
  // joining without the check, is offered.
  // One enterprise join runs at a time, on the Wi-Fi card the panel shows.
  function send(ssid, eap) {
    if (busy || ask.passphrase.length === 0) return
    if (eap && ask.identity.trim() !== "" && !ask.unchecked && !ask.saved && ask.checked === "") {
      ask.domainAsked = true
      ask.domainMissed = true
      ask.at = "domain"
      ask.caret = -1
      return
    }
    var secret = ask.passphrase
    // Asked again after a failure, the keys go where focusFields puts them.
    ask.at = ""
    ask.caret = -1
    if (!eap) {
      act("connect", ssid, function(n) { n.connectWithPsk(secret) })
      return
    }
    if (ask.identity.trim() === "" || network.enterprise.running || !wireless || !wireless.name) return
    var how = ask.saved ? "saved" : ask.unchecked ? "unchecked" : "check"
    var args = Model.joinArgs(ssid, ask.identity, wireless.name, how, ask.shownDomain)
    act("connect", ssid, function() {
      network.doing.domain = how === "check" ? args[4] : ""
      network.enterprise.run = network.doing.run
      network.enterprise.secret = Model.joinInput(ask.identity, secret)
      network.enterprise.command = [network.joiner].concat(args)
      network.enterprise.running = true
    }, true)
  }

  // bin/join-enterprise, by its path.
  readonly property string joiner: decodeURIComponent(String(Qt.resolvedUrl("bin/join-enterprise")).replace(/^file:\/\//, ""))

  // The prompt's one choice once the server could not be confirmed: the
  // same identity and password once more, the server left unchecked, as
  // every try after it from this prompt is until what was typed changes
  // (ask.unchecked).
  function joinUnchecked(ssid) {
    ask.unchecked = true
    send(ssid, true)
  }

  // The end of the enterprise join <run>, with its script's code: told to
  // that join alone, never to one begun after it gave up. Joined, the
  // action is over at once, the network's news come or not (the link may
  // have gone on to another by then: NetworkManager has the profile, and
  // joins it again by itself); put away by the user while it ran, it is
  // over with nothing to say; failed, the row says why
  // (Model.enterpriseFailure), and the prompt stays open with what was
  // typed, till the network joins after all (timed out, past the sign-in:
  // joinedMeanwhile). Not confirmed by Nova's check, the prompt shows the
  // server's domain checked, to change (the realm may not be the
  // server's); by the checks taken from a profile of anything else's, it
  // offers no join without them, and says how to go on. A domain too
  // broad to check against is asked for again, with why; so is one where
  // that profile was gone by the time of the join (looked at before), and
  // the network's profiles are looked at anew.
  function enterpriseEnded(run, code) {
    if (!busy || !doing.scripted || doing.run !== run) return
    patience.stop()
    var mine = ask.ssid === doing.ssid
    if (code === 0) {
      ask.drop()
      failure = null
    } else if (doing.cancelled) {
      failure = null
    } else if (code === Model.SHARED && mine) {
      failure = null
      ask.openDomain()
      ask.shared = doing.domain
      ask.at = "domain"
      ask.caret = -1
    } else if (code === Model.NEEDS_DOMAIN && mine) {
      failure = null
      ask.savedGone()
      ask.openDomain()
      ask.domainMissed = true
      ask.at = "domain"
      ask.caret = -1
      look(ask.ssid)
    } else {
      if (mine && code === Model.UNCONFIRMED) {
        ask.gone = false
        ask.openDomain()
      }
      if (mine && code === Model.UNCONFIRMED_SAVED) ask.savedFailed()
      failure = { ssid: doing.ssid, why: Model.enterpriseFailure(code, doing.reason, reasons), unconfirmed: code === Model.UNCONFIRMED, verb: doing.verb }
    }
    doing = null
    refresh()
  }

  // Escape on the open prompt: put away, and an enterprise join of its
  // running then stopped (its script takes its profile away), not left to
  // save what the user turned from.
  function putAway() {
    if (busy && doing.scripted && doing.ssid === ask.ssid && network.enterprise.running) {
      doing.cancelled = true
      network.enterprise.signal(15)
    }
    ask.drop()
  }

  // NetworkManager's word that joining network <n> failed. One that is not
  // this panel's connect (NetworkManager retrying by itself, say) opens no
  // passphrase, nor does one in a closed panel, nor an enterprise join's,
  // which its script tells once it ends.
  function heardFailed(n, reason) {
    var ssid = n.name || ""
    var ours = !!doing && doing.verb === "connect" && doing.ssid === ssid
    var scripted = ours && doing.scripted
    fail(n, reason)
    if (ours && !scripted && opened && Wifi.asksAgain(reason, locked(n.security), reasons)) ask.open(ssid)
  }

  // Each network in range is heard here, never by its row: a row scrolled
  // out of the list has none. A join's failure, and the network joined or
  // left, known or forgotten, settled or not: the action under way on it
  // settles or fails, and the rows are taken again (which puts away a
  // prompt its network no longer needs, joinedMeanwhile).
  Instantiator {
    // The device's list of networks itself, a model (its role modelData,
    // Quickshell's core/model.cpp): a network coming or going makes or
    // takes its own, and leaves the rest be.
    model: network.wireless ? network.wireless.networks : null
    delegate: Connections {
      required property var modelData
      target: modelData
      function onConnectionFailed(reason) { network.heardFailed(modelData, reason) }
      function onConnectedChanged() { network.syncRows() }
      function onKnownChanged() { network.settle(modelData.name || "") }
      function onStateChangingChanged() { network.settle(modelData.name || "") }
    }
  }

  // The row asking for a passphrase, open through scans, and what has been
  // typed into it; `unchecked` once the user chose there to join without
  // checking the server, for what was typed then: typed anew (a realm put
  // right), it is checked again.
  QtObject {
    id: ask
    property string ssid: ""
    property string passphrase: ""
    property string identity: ""
    // The server's domain, asked for once the identity was typed without
    // one (domainAsked, from when the keys left it: not while it is being
    // typed, its @ still to come); domainMissed once a join was tried
    // without it.
    property string domain: ""
    property bool domainAsked: false
    property bool domainMissed: false
    // Shown after all once the server could not be confirmed against the
    // identity's realm, which it holds then (filled) till typed over;
    // shared, a domain the script found too broad to check against.
    property bool domainOpened: false
    property string filled: ""
    property string shared: ""
    property bool unchecked: false
    // What bin/join-enterprise's look found of the network's profiles, for
    // <looked>: the realms whose joins take the checks of a profile of
    // anything else's (savedRealms), saved for the identity typed; one that
    // checks too little (otherUnchecked). Once those checks failed for the
    // identity's realm (failedRealm), the prompt says how to go on; once
    // such a profile was gone at the join (gone), that it was.
    property string looked: ""
    property var savedRealms: []
    property bool otherUnchecked: false
    property string failedRealm: ""
    property bool gone: false
    readonly property string realm: Model.realm(identity)
    readonly property bool saved: realm !== "" && savedRealms.indexOf(realm) >= 0
    readonly property bool savedFailing: saved && failedRealm === realm
    // The domain field shown, the domain in it, and the one the server is
    // checked against (Model.serverDomain).
    readonly property bool domainShown: !saved && (domainAsked && Model.asksDomain(identity) || domainOpened)
    readonly property string shownDomain: domainShown ? domain : ""
    readonly property string checked: Model.serverDomain(identity, shownDomain)
    // Where the keys are in it, a field ("identity", "domain" or "secret")
    // and the place in it, so that its row made anew (a scan) puts them
    // back there; "" before any (focusFields picks).
    property string at: ""
    property int caret: -1

    onPassphraseChanged: unchecked = false
    onIdentityChanged: {
      unchecked = false
      gone = false
      // The realm put in, untouched: the new identity's.
      if (domainOpened && domain === filled) {
        filled = Model.serverRealm(identity)
        domain = filled
      }
    }
    onDomainChanged: unchecked = false
    onAtChanged: if (at !== "" && at !== "identity") askDomain()

    function askDomain() {
      if (Model.asksDomain(identity)) domainAsked = true
    }

    // The checks taken failed: the identity's realm is one whose joins take
    // them, whatever the look said.
    function savedFailed() {
      if (savedRealms.indexOf(realm) < 0) savedRealms = savedRealms.concat([realm])
      failedRealm = realm
    }

    // No profile to take the checks of after all, for the identity's realm.
    function savedGone() {
      savedRealms = savedRealms.filter(one => one !== realm)
      gone = true
    }

    // The domain field shown, the realm in it unless something was typed.
    function openDomain() {
      if (domain.trim() === "") {
        filled = Model.serverRealm(identity)
        domain = filled
      }
      domainOpened = true
    }

    // A fresh prompt starts empty. Opened as a connect fails, it shows the
    // failure first (the row's click clears it, joinOrLeave).
    function open(name) {
      if (ssid !== name) clear()
      ssid = name
    }

    function drop() {
      ssid = ""
      clear()
    }

    function clear() {
      passphrase = ""
      identity = ""
      domain = ""
      domainAsked = false
      domainMissed = false
      domainOpened = false
      filled = ""
      shared = ""
      unchecked = false
      looked = ""
      savedRealms = []
      otherUnchecked = false
      failedRealm = ""
      gone = false
      at = ""
      caret = -1
    }

    // Opened, the network's profiles are looked at (network.look); put
    // away, it hands the keys back to the panel.
    onSsidChanged: {
      if (ssid !== "") network.look(ssid)
      if (ssid !== "" || !network.opened) return
      passphrase = ""
      Qt.callLater(function() { network.surfaceItem?.keys?.forceActiveFocus() })
    }
  }

  // ---- scanning ------------------------------------------------------------

  // The radio's scanner is the device's, shared by the bar on every screen
  // and counted by none: a panel turns it on only while open, and turns off
  // only the one it turned on, whichever device that was.
  //
  // Quickshell lists a network that is neither known nor joined only while
  // its device's scanner is on (nm/wireless.cpp's registerNetwork, 0.3.2):
  // as it turns on, every such network NetworkManager last found comes into
  // the list, one at a time, and as it turns off they go. The rows are not
  // taken while it turns (<hushed>); whoever turns it takes them once after.
  // So the panel opens with the scanner on and its rows complete: turned on
  // a beat after the panel opened, it drew the joined and known networks
  // first and the rest about 0.2 s later (Andre, 12-06).
  property var scanner: null
  property bool hushed: false

  function scanWith(on) {
    var mine = opened ? wireless : null
    hushed = true
    try {
      if (scanner && scanner !== mine) scanner.scannerEnabled = false
      scanner = mine
      if (scanner) scanner.scannerEnabled = on
    } finally {
      hushed = false
    }
  }

  Component.onDestruction: if (scanner) scanner.scannerEnabled = false

  onWirelessChanged: {
    scanWith(true)
    syncRows()
  }

  onInRangeChanged: if (!hushed) syncRows()

  // Reads the networks again. With `rescan` the scanner goes off and on
  // again at once, which asks NetworkManager for a scan (Quickshell asks no
  // more often than its interval): the rows change as the scan finds
  // networks come or go, and are taken again once it is done.
  function refresh(rescan) {
    if (opened && wireless) {
      if (rescan) {
        scanning = true
        scanWith(false)
        scanWindow.restart()
      }
      scanWith(true)
    }
    syncRows()
  }

  Component.onCompleted: refresh()

  // ---- opening and closing -------------------------------------------------

  function close() {
    opened = false
    ask.drop()
  }

  // NetworkManager is asked to check the connection again as the panel
  // opens, whatever it last said: between changes it asks only once an hour
  // (data/network/NetworkManager/30-nova-connectivity.conf), so a sign-in
  // made meanwhile would still read "Sign in required", and a hotel's portal
  // come back as its hour of access ends would still read online. Behind a
  // portal it is asked every minute besides (services/network/Service.qml).
  function recheck() {
    if (networking.canCheckConnectivity && typeof networking.checkConnectivity === "function") networking.checkConnectivity()
  }

  onOpenedChanged: {
    if (opened) {
      refresh(true)
      recheck()
      cursor.home()
      return
    }
    // The rows are taken again as the scanner goes (an action on a network
    // that goes from the list is over), though the closed panel keeps them.
    scanWindow.stop()
    scanning = false
    scanWith(false)
    syncRows()
  }

  // ---- the cursor ----------------------------------------------------------

  // One place lit at a time, for the keys and the pointer alike: a stop
  // (Model.STOPS) and, in the networks, which row. The pointer moves it and
  // the items paint it. The networks remember their row while the cursor is
  // elsewhere.
  QtObject {
    id: cursor
    property bool shown: false
    property string stop: "rows"
    property int row: -1
    // On the row's forget cross rather than on the row.
    property bool atCross: false

    function on(where) {
      return shown && stop === where
    }

    function clamp(value, last) {
      return Math.max(0, Math.min(last, value))
    }

    function point(where, slot, forget) {
      shown = true
      stop = where
      if (where === "rows") {
        row = slot
        atCross = forget
      }
    }

    // The panel opens on the first network, or on the switch with none; the
    // cursor shows once a key or the pointer moves it.
    function home() {
      var any = network.rows.length > 0
      row = any ? 0 : -1
      atCross = false
      stop = any ? "rows" : "radio"
      shown = false
    }

    // The first key only shows the cursor, unless it is up. Down and up go
    // through the networks a row at a time, and between the other stops;
    // left and right go onto a row's cross and off it.
    function nudge(dx, dy) {
      if (!shown) {
        shown = true
        if (dy >= 0) return
      }
      var inRows = stop === "rows"
      if (inRows && ((dy > 0 && row < network.rows.length - 1) || (dy < 0 && row > 0))) {
        stepRow(dy)
      } else if (dy !== 0) {
        stop = Model.beyond(stop, dy > 0 ? 1 : -1, {
          radio: network.switchable,
          rows: network.rows.length > 0
        })
        if (inRows && stop !== "rows") atCross = false
        // Coming into the networks from above or below; at their end with
        // no stop beyond, the cursor stays where it is.
        if (stop === "rows" && !inRows) row = dy > 0 ? 0 : network.rows.length - 1
      }
      if (dx !== 0) aside(dx)
    }

    function stepRow(delta) {
      row = clamp(row + delta, network.rows.length - 1)
      atCross = false
    }

    function aside(dx) {
      var here = network.rows[row]
      if (stop === "rows" && here) atCross = Model.canForget(here) && dx > 0
    }

    // Return and Space act on what the cursor is on.
    function press() {
      if (!shown) return
      var here = network.rows[row]
      if (stop === "radio") {
        if (network.switchable) network.toggleNetwork()
      } else if (here && !network.busy) {
        if (atCross && Model.canForget(here)) network.forget(here.ssid)
        else network.joinOrLeave(here)
      }
    }

    // The rows come and go with scans: with none the cursor goes up to the
    // switch, and an open passphrase keeps it on its row.
    function keepRow() {
      var count = network.rows.length
      var asking = network.rowAt(ask.ssid)
      if (count === 0) {
        row = -1
        if (stop === "rows") stop = "radio"
      } else if (ask.ssid !== "") {
        if (asking >= 0) {
          row = asking
          stop = "rows"
        }
      } else {
        row = row >= count ? count - 1 : row < 0 && network.opened ? 0 : row
      }
      if (!Model.canForget(network.rows[row])) atCross = false
    }
  }

  // The asking row's failure offers to join without the check: the server
  // could not be confirmed, and the prompt still has what was typed.
  // So it is once a join was tried with no domain to check the server
  // against: under the fields then, which ask for it.
  // Never over the network's own profile that checks the server: only its
  // checks are offered.
  readonly property bool domainMissing: ask.domainMissed && !ask.unchecked && !ask.saved && ask.checked === ""
  readonly property bool offering: ask.ssid !== "" && !ask.saved && ask.passphrase.length > 0 && ask.identity.trim().length > 0
    && (!!failure && failure.ssid === ask.ssid && !!failure.unconfirmed || !failure && domainMissing)

  // A failure shows in the prompt for two seconds, then it asks again; the
  // offer stays until it is taken or put away. The panel's, not a row's: a
  // row made anew would start the two seconds again. Kept as a property, as
  // is the join below: tests/qml/network-enterprise-test.qml reads that it
  // does not run for an offer, and that the join's script has ended.
  property Timer failureShown: Timer {
    interval: 2000
    running: !!network.failure && ask.ssid !== "" && network.failure.ssid === ask.ssid && !network.offering
    onTriggered: network.failure = null
  }

  // ---- what runs -----------------------------------------------------------

  // The WPA Enterprise join (bin/join-enterprise), the identity and the
  // password on stdin (Model.joinInput); its code says how it went, to the
  // action <run>.
  property Process enterprise: Process {
    property int run: 0
    property string secret: ""
    stdinEnabled: true
    onStarted: {
      write(secret)
      secret = ""
    }
    onExited: function(exitCode) { network.enterpriseEnded(run, exitCode) }
  }

  // What the network's profiles are to a join (bin/join-enterprise look),
  // once an enterprise network's prompt opens: one look at a
  // time, and one asked for meanwhile after it, so that what it says is
  // told to the prompt it was for (its output is read before it ends).
  Process {
    id: looker
    property string ssid: ""
    property string next: ""
    stdout: StdioCollector {
      onStreamFinished: network.looked(looker.ssid, text)
    }
    onExited: {
      var after = next
      next = ""
      if (after !== "") network.look(after)
    }
  }

  function look(ssid) {
    var n = named(ssid)
    if (!n || !Wifi.isEnterprise(n.security, WifiSecurityType)) return
    if (looker.running) {
      looker.next = ssid
      return
    }
    looker.ssid = ssid
    looker.command = [joiner, "look", ssid]
    looker.running = true
  }

  function looked(ssid, text) {
    if (ask.ssid !== ssid) return
    var said = Model.looked(text)
    ask.looked = ssid
    ask.savedRealms = said.realms
    ask.otherUnchecked = said.unchecked
  }

  // The rows are taken again once the scan this open asked for is done:
  // the networks' signals moved meanwhile.
  Timer {
    id: scanWindow
    interval: 1500
    onTriggered: {
      network.scanning = false
      network.syncRows()
    }
  }

  // A network that never answers: its row says the action timed out, after
  // Wifi.PATIENCE, or Model.ENTERPRISE_PATIENCE for an enterprise join (act
  // sets which). An enterprise join still running is stopped, and its
  // script takes its profile away (nmcli waits less than this, so it seldom
  // comes to that).
  Timer {
    id: patience
    interval: Wifi.PATIENCE
    onTriggered: {
      if (!network.busy) return
      if (network.doing.scripted && network.enterprise.running) network.enterprise.signal(15)
      network.failure = { ssid: network.doing.ssid, why: Wifi.TIMED_OUT[network.doing.verb], verb: network.doing.verb }
      network.doing = null
      network.refresh()
    }
  }

  // ---- the bar -------------------------------------------------------------

  // A click opens the panel, or closes it; opened, it asks for a scan.
  BarIcon {
    id: button
    anchors.fill: parent
    bar: network.bar
    glyph: network.glyph
    onClicked: function() {
      if (network.opened) network.close()
      else network.open()
    }
  }

  // ---- the panel -----------------------------------------------------------

  // Made at login and kept (Ui/CardLoader.qml), as before: made as it
  // opened, with 12 networks, a sealed run had it complete 19 ms later than
  // a kept one (docs/performance.md). The open's scan changes its rows in
  // place.
  kept: true
  surface: PanelSurface {
    id: card
    widget: button
    host: network
    keys: keys
    wantHeight: stack.implicitHeight

    // hjkl and the arrows move the cursor, Return and Space act on it, r
    // scans again and w turns Wi-Fi on or off. An open prompt takes every
    // key, its fields or the news in their place (NetworkItem's).
    PanelKeys {
      id: keys
      anchors.fill: parent
      panel: network
      typing: ask.ssid !== ""
      // A prompt that no field of has the keys (its row gone from range, or
      // scrolled away, for now): Escape still puts it away.
      Keys.onEscapePressed: event => {
        if (ask.ssid !== "") network.putAway()
        else event.accepted = false
      }
      onStepped: (dx, dy) => cursor.nudge(dx, dy)
      onActivated: cursor.press()
      onStruck: function(t) {
        var key = t.toLowerCase()
        if (key === "r") network.refresh(true)
        else if (key === "w") network.toggleNetwork()
      }

      Column {
        id: stack
        anchors { left: parent.left; right: parent.right; top: parent.top }
        spacing: Style.space(12)

        // Wi-Fi, or Ethernet, and its state in a few words; the switch turns
        // the radio on or off, and is the cursor's stop above the networks.
        PanelHeader {
          glyph: network.glyph
          dimmed: !network.nmRunning || (network.switchable && !network.networking.wifiEnabled)
          title: Model.linkName(network.medium, !!network.wireless)
          note: Model.linkNote(network.medium, network.networking.wifiEnabled, !!network.wireless, network.portal)
          ink: network.ink
          family: network.typeface

          end: ToggleSwitch {
            id: wifiSwitch
            visible: network.switchable
            checked: network.networking.wifiEnabled
            hasCursor: cursor.on("radio") && network.switchable
            foreground: network.ink
            onHovered: function(on) { if (on) cursor.point("radio") }
            onToggled: network.toggleNetwork()

            PanelToolTip {
              visible: wifiSwitch.containsMouse
              text: network.networking.wifiEnabled ? "Turn Wi-Fi off" : "Turn Wi-Fi on"
              fontFamily: network.typeface
            }
          }
        }

        Rule { visible: !!network.wireless && network.networking.wifiEnabled }

        // Held to 240 px, so that a crowded street does not run the panel off
        // the screen; the cursor's row scrolls into view. An open prompt is
        // shown whole, the list as tall as it needs: its notes can make it
        // taller than 240 px, and shown from its top alone, its buttons were
        // past the list's edge, out of reach.
        ListView {
          id: nearby
          visible: !!network.wireless
          width: parent.width
          height: Math.min(contentHeight, Math.max(Style.space(240), askingHeight))
          // The asking row's height while a prompt is open, else 0
          // (revealAsking).
          property real askingHeight: 0
          spacing: Style.space(4)
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height
          ScrollBar.vertical: ScrollBar {}

          model: network.wireless ? network.rows : []
          // The panel's cursor moves through the rows; the list's own keys
          // would take the focus from a prompt's field to another row.
          keyNavigationEnabled: false
          currentIndex: cursor.row
          onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)

          function revealAsking() {
            var at = network.rowAt(ask.ssid)
            var asking = at >= 0 ? itemAtIndex(at) : null
            askingHeight = asking ? asking.height : 0
            if (at >= 0) positionViewAtIndex(at, ListView.Contain)
          }

          // A prompt put away, or opened on another row: the list's height
          // follows.
          Connections {
            target: ask
            function onSsidChanged() { Qt.callLater(nearby.revealAsking) }
          }

          // A Column leaves a hidden heading out; a height bound to its
          // visibility as well would loop when the view hides a delegate.
          delegate: Column {
            id: cell
            required property var modelData
            required property int index
            readonly property string title: Model.rowHeading(network.rows, index)
            width: ListView.view.width
            spacing: Style.space(4)

            Heading {
              visible: cell.title !== ""
              text: cell.title
            }

            NetworkItem {
              id: entry
              width: parent.width
              row: cell.modelData
              index: cell.index
            }

            // A passphrase opening low in a long list falls past its end, and
            // the list scrolls to it: once the cell has grown, so that the
            // scroll takes its height.
            onHeightChanged: if (entry.asking) Qt.callLater(nearby.revealAsking)

            // The view gives its current row the focus whenever the rows
            // come anew (a scan, a join's end): an open prompt there takes
            // it on, its fields or the news in their place.
            onActiveFocusChanged: if (activeFocus) Qt.callLater(entry.focusPrompt)
          }

          // The touchpad scrolls the list as GTK does.
          TouchpadScroll { flickable: nearby }
        }

        // With no network in range, a line, as the Bluetooth panel has it.
        Words {
          visible: !!network.wireless && network.networking.wifiEnabled && network.rows.length === 0
          width: parent.width
          text: "Scanning for networks…"
          color: network.dim
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }
      }
    }
  }

  // ---- pieces --------------------------------------------------------------

  // Text in the panel's ink and typeface.
  component Words: Text {
    textFormat: Text.PlainText
    color: network.ink
    font.family: network.typeface
  }

  component Heading: PanelSectionHeader {
    foreground: network.ink
    fontFamily: network.typeface
  }

  component Rule: PanelSeparator {
    foreground: network.ink
  }

  // A field of a row's prompt: Escape puts the prompt away, and Up and
  // Down go to the field above or below (stepped). Its <place> is where the
  // prompt notes the keys are, and where in it (ask.at, ask.caret).
  component Field: TextField {
    property string place: ""
    signal stepped(int dy)
    tint: network.ink
    font { family: Style.font.family; pixelSize: Style.font.body }
    padX: Style.spacing.controlGap
    padY: Style.spacing.controlPaddingY
    Keys.onEscapePressed: network.putAway()
    Keys.onUpPressed: stepped(-1)
    Keys.onDownPressed: stepped(1)
    // Tab too: through the fields shown, the domain as soon as it is asked.
    Keys.onTabPressed: stepped(1)
    Keys.onBacktabPressed: stepped(-1)
    onActiveFocusChanged: if (activeFocus && ask.ssid !== "") {
      ask.at = place
      ask.caret = cursorPosition
    }
    onCursorPositionChanged: if (activeFocus && ask.ssid !== "") ask.caret = cursorPosition
  }

  // A network in range: its bars, its name over what it is doing, and at the
  // right a lock for one that takes a secret, or a cross to forget a known
  // one (on one with a lock, for the pointer or the cursor only). A click
  // leaves it, joins it, or opens a passphrase under it. <row> is a row of
  // Wifi.networkRow.
  component NetworkItem: CursorSurface {
    id: item
    required property var row
    required property int index

    readonly property string ssid: row ? row.ssid : ""
    readonly property bool locked: row ? network.locked(row.security) : false
    readonly property bool eap: !!row && Wifi.isEnterprise(row.security, WifiSecurityType)
    readonly property bool canForget: Model.canForget(row)
    readonly property bool cursorHere: cursor.stop === "rows" && cursor.row === index
    readonly property bool crossLit: cursorHere && cursor.atCross && canForget
    readonly property bool crossShown: canForget && (!locked || crossLit || crossPointer.containsMouse)
    readonly property var job: network.doing && network.doing.ssid === ssid ? network.doing : null
    readonly property var fault: network.failure && network.failure.ssid === ssid ? network.failure : null
    readonly property bool acting: job !== null
    readonly property bool failed: fault !== null
    readonly property bool asking: ask.ssid !== "" && ask.ssid === ssid
    // The server could not be confirmed, and the prompt still has what was
    // typed: it offers to join without the check.
    readonly property bool offering: asking && network.offering

    readonly property string activity: {
      if (!row || asking) return ""
      if (job) return Wifi.UNDERWAY[job.verb]
      if (fault) return fault.why
      if (!row.connected) return ""
      return network.portal ? "Sign in required" : "Connected"
    }
    readonly property color tone: failed ? network.urgent : acting || (row && row.connected) ? network.ink : network.faint

    hasCursor: cursor.shown && cursorHere && !cursor.atCross
    current: !!row && row.connected
    foreground: network.ink
    fill: network.rowFill
    currentFill: network.inUseFill
    implicitHeight: body.implicitHeight + (asking ? form.implicitHeight + Style.spacing.md : 0)

    // Refused for want of the server's domain, the keys go to it.
    function submit() {
      if (!row) return
      network.send(ssid, eap)
      if (ask.at === "domain" && !network.busy) Qt.callLater(focusFields)
    }

    // The field to type in once the fields show: where the keys were, at
    // the same place in it (a row made anew), else the identity while it is
    // empty, else the password (after a wrong one, say). Called a turn
    // later, by when the row may be gone (the rows are made anew as the
    // networks change) or its prompt put away: then nothing.
    function focusFields() {
      if (!ask || !asking) return
      var at = ask.at !== "" ? ask.at : eap && ask.identity.trim() === "" ? "identity" : "secret"
      // Read first: the focus taken notes the field's own place.
      var caret = at === ask.at ? ask.caret : -1
      var field = fieldAt(at)
      field.forceActiveFocus()
      if (caret >= 0) field.cursorPosition = Math.min(caret, field.text.length)
    }

    // The fields shown, top to bottom.
    function fieldAt(place) {
      if (place === "identity" && identityField.visible) return identityField
      if (place === "domain" && domainField.visible) return domainField
      return secretField
    }

    // Up or Down in a field, Tab or Backtab, or Enter: the one above or
    // below, none past either end. The identity left without a realm, the
    // domain is asked for, next.
    function stepField(place, dy) {
      if (place === "identity" && dy > 0) ask.askDomain()
      var order = !eap ? ["secret"] : domainField.visible ? ["identity", "domain", "secret"] : ["identity", "secret"]
      var to = order.indexOf(place) + dy
      if (to >= 0 && to < order.length) fieldAt(order[to]).forceActiveFocus()
    }

    // The news in place of the fields, a join running or how it failed,
    // has the keys, as the fields had (called a turn later, as above).
    function focusNews() {
      if (ask && asking && news.visible) news.forceActiveFocus()
    }

    // The keys to the open prompt, whichever it shows.
    function focusPrompt() {
      if (!ask || !asking) return
      if (news.visible) news.forceActiveFocus()
      else focusFields()
    }

    // A key then: Escape puts the prompt away (and stops a join running,
    // putAway), and once the join failed,
    // Return or Enter brings back the fields, with what was typed (as Edit
    // does). No other key does anything, so that none typed on into the
    // news reaches the panel's own (w turning Wi-Fi off, Tab, Return on the
    // switch), and none takes the offer to join without the check.
    function newsKey(key) {
      if (key === Qt.Key_Escape) network.putAway()
      else if ((key === Qt.Key_Return || key === Qt.Key_Enter) && failed) network.edit(ssid)
    }

    // The pointer moves the cursor here, and leaving does not take it away:
    // the keys carry on from the row last pointed at.
    MouseArea {
      id: rowPointer
      anchors { left: parent.left; right: parent.right; top: parent.top }
      height: body.implicitHeight
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton
      cursorShape: Qt.PointingHandCursor
      enabled: !network.busy
      onContainsMouseChanged: if (containsMouse) cursor.point("rows", item.index, false)
      onClicked: {
        if (!item.row) return
        cursor.point("rows", item.index, false)
        network.joinOrLeave(item.row)
      }
    }

    Item {
      id: body
      anchors {
        left: parent.left
        right: parent.right
        top: parent.top
        leftMargin: Style.space(10)
        rightMargin: Style.space(10)
      }
      implicitHeight: Math.max(bars.implicitHeight, lines.implicitHeight, mark.implicitHeight) + Style.spacing.rowPaddingX

      Words {
        id: bars
        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
        text: item.row ? Wifi.signalGlyph(item.row.signal) : ""
        color: item.tone
        font.pixelSize: Style.font.title
      }

      Item {
        id: mark
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        visible: item.locked || item.canForget
        width: Style.space(22)
        implicitHeight: markGlyph.implicitHeight

        Words {
          id: markGlyph
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width
          visible: item.locked || item.crossShown
          horizontalAlignment: Text.AlignHCenter
          text: item.crossShown ? "󰅙" : "󰌾"
          color: item.crossShown ? network.urgent : network.dim
          font.pixelSize: Style.font.subtitle
        }

        BorderSurface {
          anchors.fill: parent
          z: -1
          visible: item.crossLit
          color: Style.hoverFillFor(network.urgent, network.urgent)
          frame: Border.controlSpec("hover-cursor", network.urgent, network.urgent)
          radius: Style.cornerRadius
        }

        MouseArea {
          id: crossPointer
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton
          enabled: item.canForget && !network.busy
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onContainsMouseChanged: if (containsMouse) cursor.point("rows", item.index, true)
          onClicked: if (item.row) network.forget(item.ssid)
        }

        PanelToolTip {
          visible: crossPointer.containsMouse || item.crossLit
          text: "Forget network"
          fontFamily: network.typeface
        }
      }

      // The bars and the mark carry the signal and the lock, so the second
      // line is only for what the row is doing; without it the row is one
      // line.
      Column {
        id: lines
        anchors {
          left: bars.right
          leftMargin: Style.space(10)
          right: mark.visible ? mark.left : parent.right
          rightMargin: mark.visible ? Style.space(8) : 0
          verticalCenter: parent.verticalCenter
        }
        spacing: Style.space(1)

        Words {
          width: parent.width
          text: item.row ? (item.ssid || "Hidden") : ""
          elide: Text.ElideRight
          font.pixelSize: Style.font.body
        }

        Words {
          width: parent.width
          visible: item.activity !== ""
          text: item.activity
          color: item.tone
          elide: Text.ElideRight
          font.pixelSize: Style.font.caption
        }
      }
    }

    // The passphrase, and for WPA Enterprise the identity above it: Enter or
    // the tick joins, Escape puts it away. A server that could not be
    // confirmed: why, and the one way on, under it.
    Item {
      id: form
      anchors {
        left: parent.left
        right: parent.right
        top: rowPointer.bottom
        leftMargin: Style.space(10)
        rightMargin: Style.space(10)
        topMargin: Style.space(4)
      }
      visible: item.asking
      // The fields (or the news in their place), and under them the offer,
      // or the line that says the next try is not checked.
      readonly property real identityHeight: identityField.visible ? identityField.implicitHeight + Style.space(4) : 0
      readonly property real domainHeight: domainField.visible
        ? domainField.implicitHeight + Style.space(4) + (domainLine.visible ? domainLine.implicitHeight + Style.space(2) : 0) : 0
      readonly property real fieldsHeight: identityHeight + domainHeight + secretField.implicitHeight + Style.spacing.rowGap
      // The lines under the fields: the next try unchecked, and what the
      // network's other profiles mean.
      readonly property real uncheckedHeight: uncheckedLine.visible ? uncheckedLine.implicitHeight + Style.space(4) : 0
      readonly property real notesHeight: uncheckedHeight + (aboutLine.visible ? aboutLine.implicitHeight + Style.space(4) : 0)
      implicitHeight: fieldsHeight + notesHeight + (item.offering ? note.implicitHeight + choices.implicitHeight + Style.space(12) : 0)
      height: implicitHeight

      Field {
        id: identityField
        anchors { left: parent.left; right: join.left; top: parent.top; rightMargin: Style.space(6) }
        visible: item.eap && !item.acting && !item.failed
        enabled: !item.acting
        placeholderText: "Identity (user@domain)"
        place: "identity"
        onStepped: dy => item.stepField(place, dy)
        text: item.asking ? ask.identity : ""
        onTextChanged: if (item.asking && text !== ask.identity) ask.identity = text
        onAccepted: item.stepField(place, 1)
        onVisibleChanged: if (visible) Qt.callLater(item.focusFields)
        Component.onCompleted: if (visible) Qt.callLater(item.focusFields)
      }

      // Under an identity with no realm ("ana", "UNI\ana"), the server's
      // domain, which the check needs, and a line on why while it is
      // empty, or on what is no domain.
      Field {
        id: domainField
        anchors { left: parent.left; right: join.left; top: parent.top; topMargin: form.identityHeight; rightMargin: Style.space(6) }
        visible: identityField.visible && ask.domainShown
        enabled: !item.acting
        placeholderText: Model.DOMAIN_PLACEHOLDER
        place: "domain"
        onStepped: dy => item.stepField(place, dy)
        text: item.asking ? ask.domain : ""
        onTextChanged: if (item.asking && text !== ask.domain) ask.domain = text
        onAccepted: item.stepField(place, 1)
      }

      Words {
        id: domainLine
        readonly property bool tooBroad: ask.shared !== "" && ask.checked === ask.shared
        readonly property bool wrong: tooBroad || ask.domain.trim() !== "" && ask.checked === ""
        readonly property string say: tooBroad ? Model.DOMAIN_SHARED
          : wrong ? Model.DOMAIN_WRONG
          : ask.checked === "" ? (Model.mailRealm(ask.identity) ? Model.DOMAIN_MAIL : Model.DOMAIN_NEEDED)
          : ask.gone ? Model.SAVED_GONE
          : ask.domainOpened ? Model.DOMAIN_OTHER : ""
        anchors { left: domainField.left; right: domainField.right; top: domainField.bottom; topMargin: Style.space(2) }
        visible: domainField.visible && say !== ""
        text: say
        color: wrong ? network.urgent : network.dim
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      Field {
        id: secretField
        anchors {
          left: parent.left
          right: join.left
          top: parent.top
          topMargin: form.identityHeight + form.domainHeight + Style.spacing.rowGap / 2
          rightMargin: Style.space(6)
        }
        visible: !item.acting && !item.failed
        enabled: !item.acting
        echoMode: TextInput.Password
        placeholderText: "Passphrase"
        place: "secret"
        onStepped: dy => item.stepField(place, dy)
        text: item.asking ? ask.passphrase : ""
        onTextChanged: if (item.asking && text !== ask.passphrase) ask.passphrase = text
        onAccepted: item.submit()
        onVisibleChanged: if (visible && !item.eap) Qt.callLater(item.focusFields)
        Component.onCompleted: if (visible && !item.eap) Qt.callLater(item.focusFields)
      }

      // While the join runs, and for two seconds after it fails, with why: a
      // wrong passphrase, a server not confirmed, or a network lost, refused
      // or gone quiet. In the middle of where the passphrase was.
      BorderSurface {
        id: news
        anchors {
          left: parent.left
          right: parent.right
          top: parent.top
          topMargin: (secretField.implicitHeight + Style.spacing.rowGap - height) / 2
        }
        height: Style.spacing.controlHeight
        visible: item.acting || item.failed
        color: Style.normalFillFor(network.ink)
        frame: Border.controlSpec("normal", network.ink, Commons.Color.accent)
        radius: Style.cornerRadius
        Keys.onPressed: event => {
          event.accepted = true
          item.newsKey(event.key)
        }
        onVisibleChanged: if (visible) Qt.callLater(item.focusNews)
        Component.onCompleted: if (visible) Qt.callLater(item.focusNews)

        // Smaller rather than cut, down to a caption's size, at a large
        // text size.
        Words {
          anchors { fill: parent; leftMargin: Style.space(6); rightMargin: Style.space(6) }
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: item.fault ? item.fault.why : "Connecting..."
          color: item.failed ? network.urgent : network.ink
          font.pixelSize: Style.font.bodySmall
          fontSizeMode: Text.HorizontalFit
          minimumPixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      // The server could not be confirmed, or no domain was given to
      // check it against: what joining without the check means, and the
      // ways on, Edit (back to what was typed, once it failed) and one more
      // try without the check. Neither takes the focus, so no key takes the
      // offer, not even a Return meant for the row: only the pointer does.
      // Under the news once it failed, else under the fields.
      Words {
        id: note
        anchors {
          left: parent.left
          right: parent.right
          top: parent.top
          topMargin: (news.visible ? news.anchors.topMargin + news.height : form.fieldsHeight + form.notesHeight) + Style.space(6)
        }
        visible: item.offering
        text: Model.UNCHECKED_NOTE
        color: network.dim
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      Row {
        id: choices
        anchors { right: parent.right; top: note.bottom; topMargin: Style.space(6) }
        visible: item.offering
        spacing: Style.space(6)

        Button {
          visible: item.failed
          text: "Edit"
          bordered: true
          foreground: network.ink
          fontFamily: network.typeface
          fontSize: Style.font.bodySmall
          onClicked: network.edit(item.ssid)
        }

        Button {
          text: "Join Without Checking"
          bordered: true
          foreground: network.ink
          fontFamily: network.typeface
          fontSize: Style.font.bodySmall
          onClicked: if (item.row) network.joinUnchecked(item.ssid)
        }
      }

      // Joining without the check, as chosen once the server could not be
      // confirmed: a try with what was typed then is not checked either,
      // and says so, as the tick does.
      Words {
        id: uncheckedLine
        anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: form.fieldsHeight }
        visible: ask.unchecked && secretField.visible
        text: Model.UNCHECKED_AGAIN
        color: network.dim
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      // What the network's profiles made by anything else mean: the join
      // takes the checks of one that checks its server, for the identity's
      // realm, and says how to go on once they failed; one that checks too
      // little stays, and NetworkManager may fall back to it.
      Words {
        id: aboutLine
        anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: form.fieldsHeight + form.uncheckedHeight }
        visible: secretField.visible && text !== ""
        text: [ask.savedFailing ? Model.SAVED_FAILED : ask.saved ? Model.SAVED_NOTE : "", ask.otherUnchecked ? Model.OTHER_UNCHECKED : ""].filter(line => line !== "").join(" ")
        color: network.dim
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
      }

      // 22 px, under the lock above it.
      PanelActionButton {
        id: join
        anchors { right: parent.right; verticalCenter: parent.top; verticalCenterOffset: form.fieldsHeight / 2 }
        visible: !item.acting && !item.failed
        enabled: !!item.row && secretField.text.length > 0 && (!item.eap || identityField.text.trim().length > 0)
        iconText: "󰄬"
        tooltipText: ask.unchecked ? "Join Without Checking" : "Connect"
        foreground: network.ink
        fontFamily: network.typeface
        onClicked: item.submit()
      }
    }
  }
}
