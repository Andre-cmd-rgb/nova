import QtQml
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "Model.js" as Model
import "Rows.js" as Rows
import "../../../Commons/Wifi.js" as Wifi

// The Wi-Fi networks in reach, and one thing done to them at a time, through
// Quickshell's NetworkManager; a hidden network and a WPA Enterprise one are
// joined by the scripts in bin/, which that has no way to.
//
// Networks are known by their names, never held: one that NetworkManager
// drops while a row is being made from it would crash Quickshell.
Scope {
  id: wifi

  required property var networking
  // The menu is open: the radio looks around, and the rows are kept.
  property bool looking: false
  // The user may be about to click a row: they stay in place.
  property bool held: false

  readonly property var radio: Model.deviceOf(networking.devices ? networking.devices.values : [], DeviceType.Wifi)
  readonly property bool on: networking.wifiEnabled === true
  readonly property var inReach: radio && radio.networks ? radio.networks.values : []
  readonly property var joined: inReach.find(network => network && network.connected) || null
  // The one being joined, by NetworkManager itself too: as the computer wakes.
  readonly property string joining: {
    const one = inReach.find(network => network && network.state === ConnectionState.Connecting)
    return one ? one.name : ""
  }

  function named(ssid) {
    return inReach.find(network => network && network.name === ssid) || null
  }

  // ---- what is in reach ------------------------------------------------------

  // The signal of the network in use, steadied; -1 for none.
  property real signalStrength: -1
  readonly property real signalNow: joined ? Wifi.signalOf(joined) : -1
  onSignalNowChanged: signalStrength = Model.steady(signalStrength, signalNow)

  // The rows by name, and the order they stand in (Rows.js).
  property var rows: new Map()
  property var places: []
  readonly property var live: looking && on ? Wifi.rows(inReach) : []
  onLiveChanged: Qt.callLater(_sync)

  function _sync() {
    if (!looking) return
    const next = new Map()
    for (const row of live) {
      const before = rows.get(row.ssid)
      next.set(row.ssid, Object.assign(row, {
        key: row.ssid,
        group: row.connected || row.known ? Model.KNOWN : "",
        signal: row.connected && signalStrength >= 0 ? signalStrength : Model.steady(before ? before.signal : undefined, row.signal)
      }))
    }
    const order = Rows.arrange(places, Wifi.sortRows(Array.from(next.values())).concat([Model.HIDDEN]), held && on, Model.SECTIONS)
    for (const place of order) {
      if (place.key !== Model.HIDDEN.key && !next.has(place.key)) next.set(place.key, Object.assign({}, rows.get(place.key), { connected: false, gone: true }))
    }
    rows = next
    places = order
  }

  // The radio looks around only while the menu is open, or a join is under
  // way, whose network Quickshell would drop if it is new. Each screen's bar
  // has a copy of this: one turns off only the scanner it turned on.
  property var _scanner: null
  readonly property var wanted: (looking || (doing && doing.verb === "connect" && !doing.script)) && on ? radio : null
  onWantedChanged: {
    if (_scanner && _scanner !== wanted) _scanner.scannerEnabled = false
    _scanner = wanted
    if (_scanner) _scanner.scannerEnabled = true
  }
  Component.onDestruction: if (_scanner) _scanner.scannerEnabled = false

  // ---- the prompt ------------------------------------------------------------

  // The network a secret is asked for, "" for a hidden one's; null for no
  // prompt. Under its fields a note, and whether joining without the check of
  // the server is offered there.
  property var asking: null
  // The menu asks for something else: no prompt opens by itself, which would
  // take the keys from it halfway through a password.
  property bool elsewhere: false
  // Whether that network wants to know who signs in, as it was when it was
  // asked: one out of reach for a moment does not take away what was typed.
  property bool asksIdentity: false
  property bool asksDomain: false
  property string note: ""
  property bool offersUnchecked: false
  // A secret was not taken: the prompt shakes its head.
  signal refused()

  function ask(ssid) {
    if (asking === ssid) return
    asksIdentity = enterprise(ssid)
    asksDomain = false
    note = ""
    offersUnchecked = false
    asking = ssid
  }

  // The prompt put away, and what it was doing stopped.
  function putAway() {
    if (doing && doing.ssid === asking && doing.verb === "connect" && doing.typed) cancel()
    asking = null
    if (!doing) _discard()
  }

  // ---- what is done ----------------------------------------------------------

  // { ssid, verb, typed: a secret was given, script: a script joins, kind }
  property var doing: null
  // { ssid, why }, on its row until the next thing is done.
  property var failure: null
  // The network whose profile a join of this menu's made, while it has not
  // joined with it once: given up, the profile goes too.
  property string _unproven: ""

  readonly property var _reasons: ({
    NoSecrets: ConnectionFailReason.NoSecrets,
    WifiAuthTimeout: ConnectionFailReason.WifiAuthTimeout,
    WifiNetworkLost: ConnectionFailReason.WifiNetworkLost,
    WifiClientDisconnected: ConnectionFailReason.WifiClientDisconnected,
    WifiClientFailed: ConnectionFailReason.WifiClientFailed
  })

  function asks(security) {
    return Wifi.asksForSecret(security, WifiSecurityType.Open, WifiSecurityType.Owe)
  }

  // Why no password joins a network of this security, "" where one does:
  // Quickshell hands none on for it.
  function _fault(security) {
    if ([WifiSecurityType.StaticWep, WifiSecurityType.DynamicWep].includes(security)) return "Its WEP security is too old to join"
    return [WifiSecurityType.Leap, WifiSecurityType.Unknown].includes(security) ? "Not supported" : ""
  }

  function enterprise(ssid) {
    const network = named(ssid)
    return !!network && Wifi.isEnterprise(network.security, WifiSecurityType)
  }

  // A network's own profile for signing in with an identity, if it has one.
  function _profile(network) {
    const all = network && network.nmSettings ? Array.from(network.nmSettings) : []
    return all.find(one => one && one.read()["802-1x"] !== undefined) || null
  }

  // The identity last used on <ssid>, to begin with.
  function identityOf(ssid) {
    const profile = _profile(named(ssid))
    return profile ? String(profile.read()["802-1x"].identity || "") : ""
  }

  function _begin(ssid, verb, more) {
    if (doing) cancel()
    if (_unproven !== ssid) _discard()
    failure = null
    note = ""
    offersUnchecked = false
    doing = Object.assign({ ssid: ssid, verb: verb, typed: false, script: false }, more)
    patience.restart()
  }

  function _end() {
    patience.stop()
    quiet.stop()
    _reason = undefined
    doing = null
  }

  // A click on a network's row.
  function choose(ssid) {
    const network = named(ssid)
    if (!network || (doing && doing.ssid === ssid)) return
    if (asking === ssid) {
      putAway()
    } else if (network.connected) {
      _begin(ssid, "disconnect")
      network.disconnect()
    } else if (!network.known && _fault(network.security) !== "") {
      failure = { ssid: ssid, why: _fault(network.security) }
    } else if (!network.known && asks(network.security)) {
      failure = null
      ask(ssid)
    } else {
      asking = null
      const fresh = !network.known
      _begin(ssid, "connect")
      if (fresh) _unproven = ssid
      network.connect()
    }
  }

  function forget(ssid) {
    const network = named(ssid)
    if (!network || !network.known) return
    asking = null
    _begin(ssid, "forget")
    network.forget()
  }

  // The password typed for <ssid>; false, and why on its row, for one that
  // cannot be its.
  function join(ssid, password) {
    const network = named(ssid)
    if (!network) return false
    const fault = Model.passwordFault(password, network.security === WifiSecurityType.Sae)
    if (fault !== "") {
      failure = { ssid: ssid, why: fault }
      return false
    }
    const fresh = !network.known
    _begin(ssid, "connect", { typed: true })
    if (fresh) _unproven = ssid
    // A password another desktop keeps in its own wallet would be asked of
    // that wallet again: this one goes in the profile.
    const settings = network.nmSettings ? Array.from(network.nmSettings)[0] : null
    const security = settings ? settings.read()["802-11-wireless-security"] : null
    if (security && security["psk-flags"] > 0) {
      settings.write({ "802-11-wireless-security": { "psk": password, "psk-flags": null } })
      written.restart()
    } else {
      network.connectWithPsk(password)
    }
    return true
  }

  // The profile written, a moment before it is used.
  Timer {
    id: written
    interval: 400
    onTriggered: if (wifi.doing && wifi.subject) wifi.subject.connect()
  }

  // A WPA Enterprise network, its server checked against <domain>, or not
  // <checked> as the user chose; as its own profile does where it has one.
  function joinEnterprise(ssid, identity, password, domain, checked) {
    if (!radio) return
    const profile = _profile(named(ssid))
    const against = Model.domainName(domain) || (domain.trim() === "" ? Model.domainOf(identity) : "")
    if (!profile && checked && against === "") {
      note = (domain.trim() === "" ? Model.DOMAIN_NOTE : Model.NO_DOMAIN_NOTE) + " " + Model.UNCHECKED_NOTE
      offersUnchecked = true
      if (asksDomain) refused()
      asksDomain = true
      return
    }
    _begin(ssid, "connect", { typed: true, script: true, saved: !!profile })
    _run("join-enterprise", profile ? ["saved", profile.uuid, radio.name] : ["new", ssid, radio.name, checked ? against : "unchecked"],
      identity.trim() + "\n" + password + "\n")
  }

  function joinHidden(ssid, password) {
    const fault = password === "" ? "" : Model.passwordFault(password, false)
    if (!radio || fault !== "") {
      failure = { ssid: "", why: fault }
      refused()
      return
    }
    _begin("", "connect", { typed: true, script: true, name: ssid })
    _run("join-hidden", [ssid, radio.name], password + "\n")
  }

  function _run(script, args, input) {
    // One stopped a moment ago is ending still: this one is its own.
    const job = jobs.createObject(wifi, {
      command: [decodeURIComponent(String(Qt.resolvedUrl("bin/" + script)).replace(/^file:\/\//, ""))].concat(args),
      input: input
    })
    doing.job = job
    job.running = true
  }

  Component {
    id: jobs
    Process {
      id: job
      property string input: ""
      property bool heard: false
      stdinEnabled: true
      onStarted: {
        write(input)
        input = ""
        stdinEnabled = false
      }
      onExited: code => {
        heard = true
        wifi._ended(job, code)
      }
      // One that could not start only stops running.
      onRunningChanged: if (!running) {
        if (!heard) wifi._ended(job, 1)
        destroy()
      }
    }
  }

  function _ended(job, code) {
    if (!doing || doing.job !== job) return
    if (code === 0) return _joined()
    const was = doing
    const more = Model.scriptNote(code, was.saved === true)
    _end()
    failure = { ssid: was.ssid, why: Model.scriptFailure(code, _reasons) }
    _tell(was.name || was.ssid, more)
    if (asking !== was.ssid) return
    note = more
    if (code === Model.UNCONFIRMED && !was.saved) {
      asksDomain = true
      offersUnchecked = true
      note += " " + Model.UNCHECKED_NOTE
    }
    refused()
  }

  // What is under way is given up: a script takes its profile away itself.
  function cancel() {
    if (!doing) return
    if (doing.job) doing.job.signal(15)
    _end()
  }

  function _discard() {
    const network = _unproven !== "" ? named(_unproven) : null
    _unproven = ""
    if (network && network.known && !network.connected) network.forget()
  }

  function _joined() {
    _unproven = ""
    if (asking === doing.ssid) asking = null
    failure = null
    _end()
  }

  // ---- how it went -----------------------------------------------------------

  readonly property var subject: doing && doing.ssid !== "" ? named(doing.ssid) : null
  onSubjectChanged: _settle()

  // Why it failed, as far as is known, while <quiet> waits for more.
  property var _reason: undefined

  function _settle() {
    if (!doing) return
    const network = subject
    if (doing.verb !== "connect") {
      if (Wifi.arrived(doing.verb, network)) _end()
    } else if (doing.script) {
      // Its end tells.
    } else if (!network) {
      _failed(ConnectionFailReason.WifiNetworkLost)
    } else if (network.connected) {
      _joined()
    } else {
      // Back at rest with no word why (no address was given, say): one may
      // still come.
      if (network.state === ConnectionState.Connecting) doing.begun = true
      else if (doing.begun && network.state === ConnectionState.Disconnected) quiet.restart()
    }
  }

  function _failed(reason) {
    if (!doing || doing.script || doing.verb !== "connect") return
    const was = doing
    const network = subject
    const secret = !!network && asks(network.security)
    _end()
    failure = { ssid: was.ssid, why: Model.failure(reason, secret, was.typed, _reasons) }
    _tell(was.ssid, "")
    if (secret && _fault(network.security) === "" && looking && asking === null && !elsewhere && Wifi.asksAgain(reason, true, _reasons)) ask(was.ssid)
    if (asking === was.ssid) refused()
    else _discard()
  }

  Connections {
    target: wifi.subject
    function onConnectionFailed(reason) {
      if (!wifi.doing || wifi.doing.script || wifi.doing.verb !== "connect") return
      wifi._reason = reason
      quiet.restart()
    }
    function onConnectedChanged() { wifi._settle() }
    function onKnownChanged() { wifi._settle() }
    function onStateChanged() {
      // It goes on: what failed was the try before this one.
      if (wifi.subject && wifi.subject.state === ConnectionState.Connecting) {
        wifi._reason = undefined
        quiet.stop()
      }
      wifi._settle()
    }
    function onStateChangingChanged() { wifi._settle() }
  }

  Timer {
    id: quiet
    interval: 300
    onTriggered: wifi._failed(wifi._reason)
  }

  // NetworkManager that never answers; while it is at it, it is waited for.
  Timer {
    id: patience
    interval: Wifi.PATIENCE
    onTriggered: {
      if (!wifi.doing) return
      if (wifi.doing.script || (wifi.subject && wifi.subject.stateChanging)) return restart()
      const was = wifi.doing
      wifi._end()
      wifi.failure = { ssid: was.ssid, why: Wifi.TIMED_OUT[was.verb] }
      if (was.verb === "connect") wifi._tell(was.ssid, "")
      if (wifi.asking === was.ssid) wifi.refused()
      else wifi._discard()
    }
  }

  // ---- changes from outside --------------------------------------------------

  // Joined some other way, or Wi-Fi turned off: nothing is left to ask.
  onJoinedChanged: {
    if (!joined) return
    if (asking === joined.name && !doing) asking = null
    if (failure && failure.ssid === joined.name) failure = null
  }

  onOnChanged: {
    held = false
    if (!on) {
      cancel()
      _discard()
      asking = null
      failure = null
    }
  }

  // Closed, a join goes on, and says so itself if it fails.
  onLookingChanged: {
    held = false
    if (looking) {
      if (!doing) failure = null
    } else {
      asking = null
      if (!doing) _discard()
    }
  }

  function _tell(name, more) {
    if (looking) return
    Quickshell.execDetached(["nova-notification-send", "-u", "normal", "-g", "󰖪", "--", "Could not join " + Rows.line(name), more || failure.why + "."])
  }
}
