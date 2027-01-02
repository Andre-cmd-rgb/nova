.pragma library
.import "../../../Commons/Wifi.js" as Wifi

// The network menu's rules, apart from its window and from NetworkManager.
// A network's bars, and what a failed join reads as, are Commons/Wifi.js's,
// which Settings' Wi-Fi page shares.

// A page for a network that wants a sign-in to answer with its own, which it
// can only without https. Not the one NetworkManager asks for: browsers open
// every address of archlinux.org's by https alone, and would show an error.
var PORTAL_PAGE = "http://networkcheck.kde.org/"

// ---- The link

// The device of a type, the connected one first: an idle port may be listed
// before the one in use.
function deviceOf(devices, type) {
  const all = Array.from(devices || []).filter(device => !!device && device.type === type)
  return all.find(device => device.connected) || all[0] || null
}

function linkGlyph(wired, signal) {
  return wired ? "󰈀" : signal < 0 ? "󰤮" : Wifi.signalGlyph(signal)
}

// The menu's title, and the line under it. <link>: { service, radio, port,
// wired, blocked, on, joined, portal }.
function title(link) {
  return link.radio ? "Wi-Fi" : link.port ? "Ethernet" : "Network"
}

function note(link) {
  if (!link.service) return "Not available"
  if (link.wired) return link.radio ? "Using Ethernet" : "Connected"
  if (link.radio && (link.blocked || !link.on)) return "Turned off"
  if (link.joined) return link.portal ? "Sign in required" : "Connected"
  return "Not connected"
}

// What the menu says where it has no networks to show; "" where it has.
function emptyText(link, networks) {
  if (!link.service) return "NetworkManager is not running. Start it, then log in again: sudo systemctl enable --now NetworkManager"
  if (link.blocked) return "Wi-Fi is turned off by a switch or a key on this computer."
  if (!link.radio) return link.port ? "" : "This computer has no network device."
  if (!link.on) return "Turn on Wi-Fi to see the networks around you."
  return networks ? "" : "Looking for networks…"
}

// ---- Signal

// A network's signal as shown: <before> until <now> is well past the edge of
// its bars, so that bars at an edge do not flicker.
function steady(before, now) {
  if (before === undefined || before < 0) return now
  const same = near => Wifi.signalGlyph(near) === Wifi.signalGlyph(before)
  return now >= 0 && (same(now - 6) || same(now) || same(now + 6)) ? before : now
}

// ---- Passwords

// Why <password> cannot be a WPA one, "" when it can: 8 to 63 characters, or
// the key itself in 64 hex digits. WPA3's has any length.
function passwordFault(password, wpa3) {
  const length = unescape(encodeURIComponent(password)).length
  if (wpa3 || (length >= 8 && length <= 63) || /^[0-9a-f]{64}$/i.test(password)) return ""
  return length < 8 ? "At least 8 characters" : "At most 63 characters"
}

// What a failed join's row says: a secret just typed that was not taken is a
// wrong one, and one the network hung up on may be.
function failure(reason, asks, typed, reasons) {
  if (asks && typed) {
    if (reason === reasons.NoSecrets) return Wifi.failureText(reasons.WifiAuthTimeout, true, reasons)
    if (reason === reasons.WifiClientDisconnected || reason === reasons.WifiClientFailed) return "Check the password"
  }
  return Wifi.failureText(reason, asks, reasons)
}

// ---- The join scripts (bin/)

// Their exit codes.
var TIMED_OUT = 3
var UNCONFIRMED = 10
var REFUSED = 11
var IWD = 12
var UNSEEN = 13
var LOST = 14

function scriptFailure(code, reasons) {
  if (code === UNCONFIRMED) return "Not confirmed"
  if (code === IWD) return "Cannot join"
  if (code === UNSEEN) return "Not let in"
  if (code === TIMED_OUT) return Wifi.TIMED_OUT.connect
  return Wifi.failureText(code === REFUSED ? reasons.WifiAuthTimeout : code === LOST ? reasons.WifiNetworkLost : undefined, true, reasons)
}

// What is said under the prompt after <code>, for a profile made before
// (<saved>) or not.
function scriptNote(code, saved) {
  if (code === UNCONFIRMED && saved) {
    return "This could be someone posing as the network. If your school or office changed its server, forget the network and join again."
  }
  if (code === UNCONFIRMED) return "This could be someone posing as the network, or its server has another domain. Your school or office knows which."
  if (code === UNSEEN) return "The network said no before it asked for the password. Check the user name; if it is right, your school or office knows how else to join."
  if (code === IWD) return "Wi-Fi here runs on iwd, which joins this network only with the settings file your school or office gives."
  return ""
}

var DOMAIN_NOTE = "To check that the network is the real one, its server's domain is needed. Your school or office knows it."
var NO_DOMAIN_NOTE = "A server's domain has a dot in it, such as school.edu. Your school or office knows it."
var UNCHECKED_NOTE = "Without the check, someone posing as the network could get your password."

// <text> as the domain a server's certificate is checked against; "" for
// what is none, an address too.
function domainName(text) {
  const domain = String(text || "").trim().toLowerCase().replace(/\.$/, "")
  return /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]([a-z0-9-]*[a-z0-9])?$/.test(domain) ? domain : ""
}

// Mail services, whose addresses say nothing of a network's server.
var MAIL = /^((gmail|googlemail|icloud|me|mac|aol|proton|protonmail|pm|tutanota|tuta|fastmail|hey|zoho|mail|qq|163|126|web|t-online|orange|free|sfr|laposte|btinternet|comcast|alice|tiscali|tim|email|inwind|hotmail|outlook|live|msn|yahoo|ymail|gmx|yandex|libero|virgilio)\.((co|com)\.)?[a-z]{2,3})$/

// The domain an identity gives for its network's server: "uni.it" for
// "ana@uni.it"; "" for one without, or a mail service's.
function domainOf(identity) {
  const text = String(identity || "").trim()
  const at = text.lastIndexOf("@")
  const domain = at < 0 ? "" : domainName(text.slice(at + 1))
  return MAIL.test(domain) ? "" : domain
}

// ---- VPNs

// `nmcli -t -e no -f UUID,TYPE,ACTIVE,NAME connection show`, the VPNs alone,
// by name.
function vpns(text) {
  return String(text || "").split("\n")
    .map(line => /^([^:]+):(vpn|wireguard):(yes|no):(.*)$/.exec(line))
    .filter(found => found !== null)
    .map(found => ({ uuid: found[1], name: found[4], active: found[3] === "yes" }))
    .sort((a, b) => a.name.localeCompare(b.name))
}

// The secret nmcli says it was not given, as its password file names it; ""
// for none.
function missingSecret(said) {
  const found = /password for '([^']+)' not given/.exec(String(said || ""))
  return found ? found[1] : ""
}

// And in words, for its field: "Certificate password" for an OpenVPN key's.
function secretName(wanted) {
  const words = String(wanted || "").split(".").pop().replace(/[-_]/g, " ").replace(/^http /, "").replace(/\bcert\b/, "certificate").replace(/\bpass\b/, "password") || "password"
  return words.charAt(0).toUpperCase() + words.slice(1)
}

// Why nmcli could not turn a VPN on, as a sentence: after its error comes a
// hint about the journal.
function trouble(said) {
  const found = /^Error: (?:Connection activation failed: )?(.+?)\.?$/m.exec(String(said || ""))
  return found ? found[1] + "." : ""
}

// <secrets>, { name: value }, as that file: each character of a value that is
// no plain letter or digit as octal escapes.
function secretFile(secrets) {
  const octal = letter => unescape(encodeURIComponent(letter)).split("")
    .map(byte => "\\" + ("00" + byte.charCodeAt(0).toString(8)).slice(-3)).join("")
  return Object.keys(secrets).map(name => name + ":" + Array.from(secrets[name])
    .map(letter => /[A-Za-z0-9]/.test(letter) ? letter : octal(letter)).join("") + "\n").join("")
}

// ---- The menu's rows

// Everything under the header, top to bottom, by key and heading. The networks
// out of the user's list come last: that part grows and shrinks as the radio
// looks around, and pushes nothing else.
function entries(networks, vpns, joinable) {
  const known = networks.filter(row => row.group === KNOWN)
  const others = networks.filter(row => row.group !== KNOWN && (joinable || row.key !== HIDDEN.key))
  const heading = known.length > 0 ? "Other networks" : "Networks"
  return [].concat(
    known.map(row => ({ key: "wifi:" + row.key, group: KNOWN })),
    vpns.map(vpn => ({ key: "vpn:" + vpn.uuid, group: "VPN" })),
    others.map(row => ({ key: row.key === HIDDEN.key ? "other" : "wifi:" + row.key, group: heading })))
}

var KNOWN = "Known networks"
// The networks' sections, and the row for one that hides its name, which has
// its place among them: a network found while it is pointed at goes under it.
var SECTIONS = [KNOWN, ""]
var HIDDEN = { key: "", group: "" }
