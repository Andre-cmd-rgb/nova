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

// The network's server is checked before the password goes to it, as
// Android has done since version 11: the certificate it shows has to lead
// to one the system trusts (802-1x.system-ca-certs, /etc/ssl/certs) and,
// where the identity has a realm, be for that domain
// (802-1x.domain-suffix-match: "uni.it" takes radius.uni.it, not
// fakeuni.it). Without the check, any radio nearby with the network's name
// gets the identity and an MSCHAPv2 exchange that is cracked offline, and
// the saved profile goes back to it by itself. With no realm, the system's
// trust alone is checked, which a server with a certificate for any domain
// passes.

// The realm of an enterprise identity: what follows its last @, in lower
// case, where that is a domain name ("ana@Uni.it" gives "uni.it"); "" for
// an identity with none ("ana", "UNI\ana").
function realm(identity) {
  const text = String(identity || "").trim().toLowerCase()
  const at = text.lastIndexOf("@")
  const domain = at < 0 ? "" : text.slice(at + 1)
  return /^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]*[a-z0-9])?$/.test(domain) ? domain : ""
}

// The settings that check the server, as nmcli takes them: none once the
// user chose to join without the check (see UNCONFIRMED).
function serverChecks(identity, checked) {
  if (!checked) return []
  const domain = realm(identity)
  return ["802-1x.system-ca-certs", "yes"].concat(domain ? ["802-1x.domain-suffix-match", domain] : [])
}

// Two ways a join fails that NetworkManager does not tell apart: it takes
// both for secrets that did not work and asks for new ones, and with none
// given the join ends in NoSecrets (or WifiAuthTimeout). wpa_supplicant
// tells them apart, in its lines in the journal; the script's code says
// which it found:
//   UNCONFIRMED  it refused the server's certificate
//                ("CTRL-EVENT-EAP-TLS-CERT-ERROR ... err='...'"): signed by
//                no authority the system trusts, as a school's own often
//                is, or for another domain than the realm's. The password
//                was never sent: PEAP checks the server before the
//                password goes through.
//   REFUSED      the server, past that check, refused the identity and
//                password ("EAP-MSCHAPV2: failure message: ...").
var UNCONFIRMED = 10
var REFUSED = 11

// Joins a WPA Enterprise network: makes its profile, with the name in $1,
// the identity in $2 and the server's checks (serverChecks) after them, sets
// the password and brings it up, and takes the profile away again if any of
// that fails. The password comes on stdin and reaches nmcli through its
// `connection edit` prompt, as anything on a command line can be read by
// every user in /proc; printf is bash's own, so it starts no process with
// the password either.
//
// A failed join ends in a code that says why, where wpa_supplicant's lines
// in the journal since the join began tell it (UNCONFIRMED, REFUSED); Nova's
// user is in wheel, which reads the system journal. A user who cannot read
// it gets 1, and the row says what NetworkManager's reason says.
var ENTERPRISE_SCRIPT =
  "u=$(uuidgen); IFS= read -r pw; t=$EPOCHSECONDS;" +
  " nmcli connection add type wifi con-name \"$1\" ssid \"$1\" connection.uuid \"$u\"" +
  " wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2" +
  " 802-1x.identity \"$2\" 802-1x.auth-timeout 8 \"${@:3}\" >/dev/null" +
  " && printf 'set 802-1x.password %s\\nsave\\nquit\\n' \"$pw\" | nmcli connection edit uuid \"$u\" >/dev/null" +
  " && nmcli connection up uuid \"$u\" && exit 0;" +
  " said=$(journalctl -q -b -o cat --since \"@$t\" _COMM=wpa_supplicant 2>/dev/null);" +
  " nmcli connection delete uuid \"$u\" >/dev/null 2>&1;" +
  " case $said in" +
  " *CTRL-EVENT-EAP-TLS-CERT-ERROR*) exit " + UNCONFIRMED + " ;;" +
  " *'EAP-MSCHAPV2: failure message'*) exit " + REFUSED + " ;;" +
  " esac; exit 1"

// What the row says once the server could not be confirmed. The prompt then
// offers one more try that leaves the server unchecked.
var UNCONFIRMED_TEXT = "Could not confirm this is the real network"

// What a failed join's row says, by the script's code and the reason
// NetworkManager gave, if it gave one (Wifi.failureText): a password
// refused reads as a wrong one does there.
function enterpriseFailure(code, reason, reasons) {
  if (code === UNCONFIRMED) return UNCONFIRMED_TEXT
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
