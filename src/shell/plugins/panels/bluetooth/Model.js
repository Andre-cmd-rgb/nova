.pragma library
.import "../network/Rows.js" as Rows

// The Bluetooth menu's rules, apart from its window and from BlueZ.

// ---- Devices

function deviceAt(devices, address) {
  return Array.from(devices || []).find(device => !!device && device.address === address) || null
}

// Its name: the one the user gave it, where they did.
function label(device) {
  return Rows.line(device.name || device.deviceName)
}

// A device that gave no name has one BlueZ made up, of its address or of a
// service's number: nothing a person would know it by.
function named(device) {
  const name = label(device)
  return name !== "" && !/^(([0-9a-f]{2}[:-]){5}[0-9a-f]{2}|(0x)?[0-9a-f]{4,32}|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$/i.test(name)
}

// One BlueZ remembers.
function paired(device) {
  return !!(device.paired || device.bonded || device.trusted)
}

// BlueZ's names for what a device is, by how they begin.
var ICONS = [["audio-head", "󰋋"], ["audio", "󰓃"], ["input-mouse", "󰍽"], ["input-keyboard", "󰌌"], ["input-gaming", "󰊗"],
  ["input-tablet", "󰓶"], ["phone", "󰄜"], ["computer", "󰌢"], ["printer", "󰐪"]]

function icon(device) {
  const kind = ICONS.find(each => String(device.icon || "").startsWith(each[0]))
  return kind ? kind[1] : "󰂯"
}

var GROUPS = ["CONNECTED", "PAIRED", "AVAILABLE"]

// The rows, in order: values alone, as BlueZ drops a device while a row is
// being made from it, which crashes Quickshell. Those around that are new go
// last, in the order they were found. One with no name of its own is there
// only if it is paired, to be forgotten.
function rows(devices) {
  const all = Array.from(devices || []).filter(device => !!device && (named(device) || paired(device))).map(device => ({
    key: device.address,
    group: GROUPS[device.connected ? 0 : paired(device) ? 1 : 2],
    title: label(device) || device.address,
    icon: icon(device),
    connected: !!device.connected,
    paired: paired(device),
    // BlueZ's own word for what it is at: its states 2 and 3.
    busy: device.state === 2 ? "disconnect" : device.state === 3 ? "connect" : device.pairing ? "pair" : "",
    battery: device.batteryAvailable ? Math.round(device.battery * 100) : -1
  }))
  const rank = row => GROUPS.indexOf(row.group)
  // Qt's sort puts those that are equal in any order: the new ones stay out.
  return all.filter(row => rank(row) < 2).sort((a, b) => rank(a) - rank(b) || a.title.localeCompare(b.title)).concat(all.filter(row => rank(row) === 2))
}

var UNDERWAY = { pair: "Pairing…", connect: "Connecting…", disconnect: "Disconnecting…", forget: "Forgetting…" }

// The right of a row: what is being done to it, or its battery and how its
// sound is sent.
function status(row, doing, sound) {
  const verb = doing || row.busy
  if (verb) return UNDERWAY[verb]
  if (!row.connected) return ""
  const parts = [row.battery >= 0 ? row.battery + "%" : "", sound].filter(part => part !== "")
  return parts.join(" · ") || "Connected"
}

// ---- The header

// <radio>: { there, blocked, missed, on, turning, connected }.
function note(radio) {
  if (!radio.there) return "Not available"
  if (radio.blocked) return "Turned off"
  if (radio.turning !== "") return radio.turning === "on" ? "Turning on…" : "Turning off…"
  if (!radio.on) return "Turned off"
  return radio.connected > 0 ? radio.connected + " connected" : "On"
}

// The bar's tooltip: what is connected, each with its battery.
function tip(radio, rows) {
  const connected = rows.filter(row => row.connected).map(row => row.title + (row.battery >= 0 ? " " + row.battery + "%" : ""))
  return connected.join(", ") || "Bluetooth: " + note(radio).toLowerCase()
}

function emptyText(radio, devices) {
  if (!radio.there) return "This computer has no Bluetooth."
  if (radio.blocked) return "Bluetooth is turned off by a switch or a key on this computer."
  if (radio.missed) return "Bluetooth started after Nova did. Log in again to use it."
  if (!radio.on) return "Turn on Bluetooth to see your devices."
  return devices > 0 ? "" : "Looking for devices… Put yours in pairing mode."
}

// ---- Sound

function digits(text) {
  return String(text || "").toLowerCase().replace(/[^0-9a-f]/g, "")
}

// The PipeWire output of the device at <address>, whose name has the address.
function sinkOf(nodes, address) {
  return Array.from(nodes || []).find(node => !!node && node.isSink && !node.isStream
    && String(node.name || "").startsWith("bluez_output.") && digits(node.name).includes(digits(address))) || null
}

var CODECS = { sbc: "SBC", sbc_xq: "SBC XQ", aac: "AAC", ldac: "LDAC", aptx: "aptX", aptx_hd: "aptX HD", aptx_ll: "aptX LL", lc3: "LC3" }

// How sound goes to an output: the codec's name, or that of a call's, which
// headphones fall back to while their microphone is in use.
function quality(node) {
  const properties = node && node.ready && node.properties ? node.properties : {}
  if (/^(headset|handsfree)/.test(properties["api.bluez5.profile"] || "")) return "Call quality"
  const codec = properties["api.bluez5.codec"] || ""
  return CODECS[codec] || codec.replace(/_/g, " ").toUpperCase()
}
