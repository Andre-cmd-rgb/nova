.pragma library

// Wi-Fi networks as the bar's menu and Settings show them: which are listed, in
// what order, with how many bars, and what a row says. QML's enums are not seen
// in here: the callers pass Quickshell's values in.

var SIGNAL_GLYPHS = ["󰤯", "󰤟", "󰤢", "󰤥", "󰤨"]

function signalGlyph(strength) {
  return SIGNAL_GLYPHS[Math.max(0, Math.min(4, Math.ceil(strength / 20) - 1))]
}

function signalOf(network) {
  return Math.round((network.signalStrength || 0) * 100)
}

// Plain values, never the WifiNetwork: one NetworkManager drops while a row is
// being made would leave a dead object, which crashes Quickshell.
function networkRow(network) {
  if (!network) return null
  return { connected: !!network.connected, known: !!network.known, ssid: network.name || "", signal: signalOf(network), security: network.security }
}

function sortRows(rows) {
  const rank = row => (row.connected ? 0 : 2) + (row.known ? 0 : 1)
  return rows.slice().sort((a, b) => rank(a) - rank(b) || b.signal - a.signal || a.ssid.localeCompare(b.ssid))
}

// A hidden network has no name to join it by.
function rows(networks) {
  return sortRows(Array.from(networks || []).filter(network => !!network && !!network.name).map(networkRow))
}

// A security this does not know asks.
function asksForSecret(security, open, enhancedOpen) {
  return security !== open && security !== enhancedOpen
}

// 802.1X; <types> is Quickshell's WifiSecurityType.
function isEnterprise(security, types) {
  return security === types.Wpa2Eap || security === types.WpaEap || security === types.Wpa3SuiteB192
}

// Whether "connect", "disconnect" or "forget" is over and done.
function arrived(verb, network) {
  if (!network) return true
  if (verb === "connect") return !!network.connected
  if (verb === "disconnect") return !network.connected && !network.stateChanging
  return verb === "forget" && !network.known && !network.stateChanging
}

// <asks>: whether the network takes a secret. <reasons>: Quickshell's values.
function failureText(reason, asks, reasons) {
  const words = new Map([
    [reasons.WifiNetworkLost, "Network lost"],
    [reasons.WifiClientDisconnected, "Disconnected"],
    [reasons.WifiClientFailed, "Connection failed"]
  ])
  if (asks) {
    words.set(reasons.NoSecrets, "Password needed")
    words.set(reasons.WifiAuthTimeout, "Wrong password")
  }
  return words.get(reason) || "Failed to connect"
}

// Whether to ask for the passphrase again: one timed out is a wrong one saved.
function asksAgain(reason, asks, reasons) {
  return asks && (reason === reasons.NoSecrets || reason === reasons.WifiAuthTimeout)
}

var UNDERWAY = { connect: "Connecting…", disconnect: "Disconnecting…", forget: "Forgetting…" }
var TIMED_OUT = { connect: "Timed out connecting", disconnect: "Timed out disconnecting", forget: "Timed out forgetting" }

// In ms. NetworkManager gives up on a wrong saved passphrase after 25 s.
var PATIENCE = 30000
