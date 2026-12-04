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

// Whether <domain> is a big mail service's ("gmail.com", "outlook.it",
// "yahoo.co.uk"): an identity there says nothing of the network's server,
// whose certificate is its school's or office's own, so it is no realm to
// check that against.
var MAIL_DOMAINS = ["gmail.com", "googlemail.com", "icloud.com", "me.com", "mac.com", "aol.com", "proton.me",
  "protonmail.com", "pm.me", "tutanota.com", "tuta.io", "fastmail.com", "hey.com", "zoho.com", "mail.com",
  "mail.ru", "qq.com", "163.com", "126.com", "web.de", "t-online.de", "orange.fr", "free.fr", "sfr.fr",
  "laposte.net", "btinternet.com", "comcast.net", "alice.it", "tiscali.it", "tim.it", "email.it", "inwind.it",
  "fastwebnet.it"]
// Those with a domain in many countries.
var MAIL_BRANDS = /^(hotmail|outlook|live|msn|yahoo|ymail|gmx|yandex|libero|virgilio)\.((co|com)\.)?[a-z]{2,3}$/

function mailDomain(domain) {
  return MAIL_DOMAINS.indexOf(domain) >= 0 || MAIL_BRANDS.test(domain)
}

// The realm the server's certificate can be checked against: the
// identity's, unless a mail service's.
function serverRealm(identity) {
  const domain = realm(identity)
  return mailDomain(domain) ? "" : domain
}

// Whether the identity's realm is a mail service's (Model.DOMAIN_MAIL).
function mailRealm(identity) {
  const domain = realm(identity)
  return domain !== "" && mailDomain(domain)
}

// Where an identity gives no realm to check the server against, the prompt
// asks for the server's domain under it.
function asksDomain(identity) {
  return String(identity || "").trim() !== "" && serverRealm(identity) === ""
}

// The domain the server's certificate is checked against: the server's
// domain typed, where its field shows and has some (what is no domain
// name gives ""), else the identity's realm (serverRealm); "" for neither.
// A check needs one: the system's trust alone is passed by a server with a
// certificate for any domain, which anyone can have (bin/join-enterprise
// takes no check without one). With none, the one way on is joining
// without the check, as the user chooses.
function serverDomain(identity, domain) {
  const typed = String(domain || "").trim()
  return typed !== "" ? domainName(typed) : serverRealm(String(identity || "").trim())
}

// What the server's domain says: its field's placeholder, and its line
// while it is empty, or what is typed is no domain, or too broad, or, once
// the server could not be confirmed, that it may be another.
var DOMAIN_PLACEHOLDER = "Server domain, such as uni.it"
var DOMAIN_NEEDED = "Needed to check the network is the real one. Your school or office gives it."
var DOMAIN_MAIL = "A mail address's domain is not the network's. Your school or office gives it."
var DOMAIN_WRONG = "Not a domain name: type one such as uni.it."
var DOMAIN_SHARED = "Too broad: many organizations share it. Type your school's or office's own."
var DOMAIN_OTHER = "The server may use another domain. Your school or office gives it."

// The script's arguments: a join, of the network, on the Wi-Fi card, and
// how: "check", the server checked against its domain (serverDomain of the
// identity, domain-suffix-match); "unchecked", not checked, as the user
// chose; "saved", checked as a profile of anything else's for the network
// and the identity's realm checks it, which the script takes into Nova's
// own: a check with no domain, which the script takes no join of without
// such a profile (NEEDS_DOMAIN). The identity is none of them (joinInput).
function joinArgs(ssid, identity, device, how, domain) {
  if (how === "unchecked") return ["join", ssid, device, "unchecked"]
  return ["join", ssid, device, "check", how === "saved" ? "" : serverDomain(identity, domain)]
}

// What the script reads on stdin: the identity (spaces at either end are no
// part of one) and the password, a line each, as passwordHex writes them.
// Neither goes on a command line, which every user can read in /proc.
function joinInput(identity, password) {
  return passwordHex(String(identity || "").trim()) + "\n" + passwordHex(password) + "\n"
}

// What the script's look found (bin/join-enterprise look), a word a line:
// the realms whose joins take the checks of a profile of anything else's
// ("saved:<realm>"; an identity of no realm takes none), and whether one of
// anything else's checks too little ("unchecked").
function looked(text) {
  const realms = []
  let unchecked = false
  for (const line of String(text || "").split("\n")) {
    if (line.startsWith("saved:") && line.length > 6) realms.push(line.slice(6))
    else if (line === "unchecked") unchecked = true
  }
  return { realms: realms, unchecked: unchecked }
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
// confirmed (by Nova's check, or by the checks taken from a profile of
// anything else's for the network), its password refused, another join
// under way (a panel on another screen's bar), a domain too broad to check
// against, and none to check against, with no such profile after all.
var TIMED_OUT = 3
var UNCONFIRMED = 10
var REFUSED = 11
var BUSY = 12
var UNCONFIRMED_SAVED = 13
var SHARED = 14
var NEEDS_DOMAIN = 15
var BUSY_TEXT = "Another network is being joined"

// How long the panel waits for an enterprise join before its row says it
// timed out, in ms, in place of Wifi.PATIENCE: past nmcli's own wait for
// the attempt (90 s, its default, as the script asks), so that a slow
// network (its addresses, NetworkManager gives 45 s) is NetworkManager's to
// finish, and for its second one, without the outer identity (begun within
// 40 s, for 45), with time for what the script does before and after.
// tests/unit/shell/join-enterprise.bats checks them.
var ENTERPRISE_PATIENCE = 105000

// What the row says once the server could not be confirmed, and what it
// says of the one way on: without the check, someone posing as the network
// could get the password, and the network is saved so, unchecked from then
// on.
var UNCONFIRMED_TEXT = "Could not confirm this is the real network"
var UNCHECKED_NOTE = "Without the check, someone posing as this network could get your password. It stays unchecked until you forget the network."

// Under the fields once more after it was taken: the next try, with what
// was typed then, is not checked either.
var UNCHECKED_AGAIN = "Not checking the server, as you chose: joined, it joins unchecked until you forget it. Change what you typed to check it again."

// Under the fields, as the script found the network's profiles
// (bin/join-enterprise look): one of anything else's (an eduroam
// installer's) that checks its server for the identity's realm, whose
// checks the join takes; those checks failed, the way on; one that checks
// too little, which NetworkManager may fall back to. Gone by the time of
// the join, the domain is asked for, with why.
var SAVED_NOTE = "Checks the server the way this network's saved settings do."
var SAVED_FAILED = "This network's saved settings could not confirm its server: someone may be posing as the network to get your password. If your school or office changed its server, forget the network and join again."
var OTHER_UNCHECKED = "Another saved profile for this network does not check its server. Forget the network to remove it."
var SAVED_GONE = "This network's saved settings are gone. Check the server's domain."

// What a failed join's row says, by the script's code and the reason
// NetworkManager gave, if it gave one (Wifi.failureText): a password
// refused reads as a wrong one does there.
function enterpriseFailure(code, reason, reasons) {
  if (code === UNCONFIRMED || code === UNCONFIRMED_SAVED) return UNCONFIRMED_TEXT
  if (code === SHARED) return DOMAIN_SHARED
  if (code === NEEDS_DOMAIN) return SAVED_GONE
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
