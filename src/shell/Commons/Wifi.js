.pragma library

// Wi-Fi networks as the shell shows them, in the bar's Wi-Fi menu
// (panels/network) and on Settings' Wi-Fi page alike: which networks are
// listed, in what order, with how many bars, which take a secret, and what a
// row says while it is joined, left or forgotten, and when that fails. Both
// took these from code of their own, and the same network read two bars in
// one and three in the other; tests/unit/shell/single-source.bats finds a
// place that works one out again by itself.
//
// QML's enums are not seen in here: the callers pass Quickshell's values in.

// ---- Bars

// Wi-Fi bars for a signal out of 100, one more for each fifth of the way.
var SIGNAL_GLYPHS = ["󰤯", "󰤟", "󰤢", "󰤥", "󰤨"]

function signalGlyph(strength) {
  return SIGNAL_GLYPHS[Math.max(0, Math.min(4, Math.ceil(strength / 20) - 1))]
}

// A network's signal, out of 100.
function signalOf(network) {
  return Math.round((network.signalStrength || 0) * 100)
}

// ---- Rows

// A row is plain values, never the WifiNetwork itself: rows are a list
// view's model, and a network NetworkManager drops while a row is being made
// would leave the row holding a dead object, which crashes Quickshell. A
// network is found again by its name when a row is acted on.
function networkRow(network) {
  if (!network) return null
  return { connected: !!network.connected, known: !!network.known, ssid: network.name || "", signal: signalOf(network), security: network.security }
}

// The one connected first, then those known, each strongest first.
function sortRows(rows) {
  const rank = row => (row.connected ? 0 : 2) + (row.known ? 0 : 1)
  return rows.slice().sort((a, b) => rank(a) - rank(b) || b.signal - a.signal)
}

// The rows of the networks in reach, in order. One with no name (a hidden
// network) has none: there is nothing to join it by, nor to call it.
function rows(networks) {
  return sortRows(Array.from(networks || []).filter(network => !!network && !!network.name).map(networkRow))
}

// Only an open network, or an Enhanced Open one (encrypted, with nothing to
// sign in with), connects without asking; a security this does not know
// asks, to be safe.
function asksForSecret(security, open, enhancedOpen) {
  return security !== open && security !== enhancedOpen
}

// Whether a network signs in with an identity as well (802.1X): WPA and
// WPA2 Enterprise, and WPA3 Enterprise's 192-bit mode, which a passphrase
// alone would never join. <types> is Quickshell's WifiSecurityType.
function isEnterprise(security, types) {
  return security === types.Wpa2Eap || security === types.WpaEap || security === types.Wpa3SuiteB192
}

// ---- Actions

// Whether <network> is where <verb> ("connect", "disconnect" or "forget")
// sent it, and the action is over: connected, off it and settled, or no
// longer known and settled. One gone is past any action.
function arrived(verb, network) {
  if (!network) return true
  if (verb === "connect") return !!network.connected
  if (verb === "disconnect") return !network.connected && !network.stateChanging
  return verb === "forget" && !network.known && !network.stateChanging
}

// What a row says when a connect fails, by NetworkManager's reason; `asks`
// is whether the network takes a secret. `reasons` maps the reasons' names
// to Quickshell's values.
function failureText(reason, asks, reasons) {
  const words = new Map([
    [reasons.WifiNetworkLost, "Network lost"],
    [reasons.WifiClientDisconnected, "Disconnected"],
    [reasons.WifiClientFailed, "Connection failed"]
  ])
  if (asks) {
    words.set(reasons.NoSecrets, "Passphrase required")
    words.set(reasons.WifiAuthTimeout, "Wrong password")
  }
  return words.get(reason) || "Failed to connect"
}

// Whether a failed connect opens the passphrase again: the secret was
// missing, or it timed out, which on a network that takes one is a wrong
// passphrase saved (as a first failed try leaves one). A passphrase given
// then replaces the saved one.
function asksAgain(reason, asks, reasons) {
  return asks && (reason === reasons.NoSecrets || reason === reasons.WifiAuthTimeout)
}

// What a row says while its network is joined, left or forgotten, and once
// that has gone on too long.
var UNDERWAY = { connect: "Connecting…", disconnect: "Disconnecting…", forget: "Forgetting…" }
var TIMED_OUT = { connect: "Timed out connecting", disconnect: "Timed out disconnecting", forget: "Timed out forgetting" }

// How long an action may wait for NetworkManager before its row says it
// timed out, in ms. NetworkManager gives up on a wrong saved passphrase
// after 25 s, and that failure has to find the action still running.
var PATIENCE = 30000
