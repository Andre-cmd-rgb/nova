.pragma library
.import "../../../Commons/Wifi.js" as Wifi

// The network panel's rules, kept apart from its windows and from
// NetworkManager: the bar's glyph, the words of its header, the headings
// over the rows, and the stops of the keys' cursor. The networks' rows, their
// bars and what they say are Commons/Wifi.js's, which Settings' Wi-Fi page
// shares.

// ---- Glyphs

// The bar's glyph for the link the computer is on: "wifi", "ethernet", or
// none.
function linkGlyph(kind, strength) {
  if (kind === "wifi") return Wifi.signalGlyph(strength)
  return kind === "ethernet" ? "󰈀" : "󰤮"
}

// ---- The header

// The panel's title: Ethernet while a cable carries the link, else Wi-Fi,
// or Network on a computer with neither.
function linkName(medium, hasRadio) {
  return medium === "ethernet" ? "Ethernet" : hasRadio ? "Wi-Fi" : "Network"
}

// The line under it, in a few plain words: the radio off, the link up (a
// network with a sign-in page is up, but not yet through), or neither.
function linkNote(medium, wifiOn, hasRadio, portal) {
  if (medium === "ethernet") return "Connected"
  if (hasRadio && !wifiOn) return "Turned Off"
  if (medium === "wifi") return portal ? "Sign in required" : "Connected"
  return "Not connected"
}

// ---- The rows of networks

// The heading above a row: one over the known networks, one over the rest.
function rowHeading(rows, index) {
  const row = rows[index]
  const before = index > 0 ? rows[index - 1] : null
  if (!row) return ""
  if (row.known) return before ? "" : "KNOWN NETWORKS"
  return !before || before.known ? "OTHER NETWORKS" : ""
}

function canForget(network) {
  return !!network?.known && !network.connected
}

// ---- Joining a WPA Enterprise network

// bin/join-enterprise joins one, its server checked first (it says how and
// why); these are the panel's sides of it.

// <text> as the domain a server's certificate is checked against, in
// lower case and without a dot at its end, where it is a domain name
// ("Uni.it" gives "uni.it"); "" for anything else, an address too
// ("10.0.0.1"), which no certificate's name is matched against: a domain
// ends in a name, not a number.
function domainName(text) {
  const domain = String(text || "").toLowerCase().replace(/\.$/, "")
  return /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/.test(domain) ? domain : ""
}

// The realm of an enterprise identity: the domain name after its last @
// ("ana@Uni.it" gives "uni.it"); "" for an identity with none ("ana",
// "UNI\ana", "ana@10.0.0.1").
function realm(identity) {
  const text = String(identity || "").trim()
  const at = text.lastIndexOf("@")
  return at < 0 ? "" : domainName(text.slice(at + 1))
}

// Where an identity gives no realm, the prompt asks for the server's
// domain under it, which may be left empty: then the system's trust alone
// is checked, which a server with a certificate for any domain passes.
function asksDomain(identity) {
  return String(identity || "").trim() !== "" && realm(identity) === ""
}

// Whether the server's domain as typed can be checked against: a domain
// name, or nothing; never asked for, as the identity's realm is checked.
function domainTyped(identity, domain) {
  const typed = String(domain || "").trim()
  return !asksDomain(identity) || typed === "" || domainName(typed) !== ""
}

// What the server's domain says: its field's placeholder, and its line
// left empty, or with what is no domain.
var DOMAIN_PLACEHOLDER = "Server domain (optional)"
var DOMAIN_EMPTY = "Left empty, only the certificate's authority is checked."
var DOMAIN_WRONG = "Not a domain name: type one such as uni.it, or leave it empty."

// The script's arguments: the network, the identity (spaces at either end
// are no part of one), the Wi-Fi card, and the server checked against the
// identity's realm, else the server's domain typed where it has none
// (domain-suffix-match both), or, once the user chose so, not checked.
function joinArgs(ssid, identity, device, checked, domain) {
  const who = String(identity || "").trim()
  const server = realm(who) || domainName(String(domain || "").trim())
  return [ssid, who, device].concat(checked ? ["check", server] : ["unchecked"])
}

// The password as the script takes it on stdin: its UTF-8 bytes in hex,
// "0x...", which nmcli's prompt hands on exactly, spaces at either end and
// all, and which has no line break to end the line early.
function passwordHex(password) {
  let hex = "0x"
  for (const letter of String(password)) {
    const c = letter.codePointAt(0)
    const bytes = c < 0x80 ? [c]
      : c < 0x800 ? [0xc0 | c >> 6, 0x80 | c & 63]
      : c < 0x10000 ? [0xe0 | c >> 12, 0x80 | c >> 6 & 63, 0x80 | c & 63]
      : [0xf0 | c >> 18, 0x80 | c >> 12 & 63, 0x80 | c >> 6 & 63, 0x80 | c & 63]
    for (const b of bytes) hex += (b + 0x100).toString(16).slice(1)
  }
  return hex
}

// The script's codes for what NetworkManager's reasons do not tell
// (bin/join-enterprise): nmcli gave up waiting, the server could not be
// confirmed, its password refused, and another join under way (a panel on
// another screen's bar).
var TIMED_OUT = 3
var UNCONFIRMED = 10
var REFUSED = 11
var BUSY = 12
var BUSY_TEXT = "Another network is being joined"

// How long the panel waits for an enterprise join before its row says it
// timed out, in ms, in place of Wifi.PATIENCE: past nmcli's own wait for
// the attempt (90 s, its default, as the script asks), so that a slow
// network (its addresses, NetworkManager gives 45 s) is NetworkManager's to
// finish, with time for what the script does before and after.
// tests/unit/shell/join-enterprise.bats checks the two.
var ENTERPRISE_PATIENCE = 105000

// What the row says once the server could not be confirmed, and what it
// says of the one way on: joined without the check, the network is saved
// so, and joins unchecked from then on.
var UNCONFIRMED_TEXT = "Could not confirm this is the real network"
var UNCHECKED_NOTE = "Joining without checking saves it that way: it joins unchecked from then on, until you forget it."

// Under the fields once more after it was taken: the next try, with what
// was typed then, is not checked either.
var UNCHECKED_AGAIN = "Not checking the server, as you chose: joined, it joins unchecked until you forget it. Change what you typed to check it again."

// What a failed join's row says, by the script's code and the reason
// NetworkManager gave, if it gave one (Wifi.failureText): a password
// refused reads as a wrong one does there.
function enterpriseFailure(code, reason, reasons) {
  if (code === UNCONFIRMED) return UNCONFIRMED_TEXT
  if (code === TIMED_OUT) return Wifi.TIMED_OUT.connect
  if (code === BUSY) return BUSY_TEXT
  return Wifi.failureText(code === REFUSED ? reasons.WifiAuthTimeout : reason, true, reasons)
}

// ---- The cursor

// Its stops, top to bottom: the Wi-Fi switch and the networks. `there` says
// which the panel shows, and a step up or down passes over the rest. The stop
// a step away, or the same one at either end.
var STOPS = ["radio", "rows"]

function beyond(stop, step, there) {
  for (var i = STOPS.indexOf(stop) + step; i >= 0 && i < STOPS.length; i += step)
    if (there[STOPS[i]]) return STOPS[i]
  return stop
}
