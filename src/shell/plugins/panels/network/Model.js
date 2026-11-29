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

// Joins a WPA Enterprise network: makes its profile, with the identity in
// $2 and the name in $1, sets the password and brings it up, and takes the
// profile away again if any of that fails. The password comes on stdin and
// reaches nmcli through its `connection edit` prompt, as anything on a
// command line can be read by every user in /proc; printf is bash's own, so
// it starts no process with the password either.
var ENTERPRISE_SCRIPT =
  "u=$(uuidgen); IFS= read -r pw;" +
  " nmcli connection add type wifi con-name \"$1\" ssid \"$1\" connection.uuid \"$u\"" +
  " wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2" +
  " 802-1x.identity \"$2\" 802-1x.auth-timeout 8 >/dev/null" +
  " && printf 'set 802-1x.password %s\\nsave\\nquit\\n' \"$pw\" | nmcli connection edit uuid \"$u\" >/dev/null" +
  " && nmcli connection up uuid \"$u\"" +
  " || { nmcli connection delete uuid \"$u\" >/dev/null 2>&1; false; }"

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
