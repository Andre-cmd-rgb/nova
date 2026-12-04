.pragma library

// What a sound device is called, which of PipeWire's nodes are inputs, and
// which are a Bluetooth headset's microphone: the bar's audio panel,
// Settings → Sound, Settings → Dictation's Microphone and the dictation
// pill read them here, so that a microphone has one name and the lists the
// same ones everywhere.
//
// A node's properties are read only once PipeWire has bound it (ready):
// reading them while capture streams come and go (as dictation starts
// recording) can upset Quickshell's PipeWire service.

function propsOf(node) {
  return node && node.ready && node.properties ? node.properties : {}
}

// A device's name without what every device on the machine says.
function tidy(text) {
  return String(text || "").trim()
    .replace(/^sof-soundwire\s+/i, "")
    .replace(/^built-?in audio\s+/i, "")
    .replace(/\s+Output$/i, "")
    .replace(/\s+Input$/i, "")
    .replace(/\bMicrophones\b/g, "Microphone")
}

// A device's nickname if it has one ("Digital Microphone"), else its
// description ("HD 450SE") or name.
function name(node) {
  if (!node) return "Unknown"
  var p = propsOf(node)
  var nick = tidy(node.nickname || node.nick || p["node.nick"] || p["device.profile.description"] || "")
  return nick || tidy(node.description || p["node.description"] || node.name || "Unknown")
}

// An input: a source that is not a stream, and not the shell's own. Told
// without its properties: Quickshell gives a node's type as its media
// class, an enum's name or a number, depending on the version.
function isInput(node) {
  return !!node && !node.isSink && !node.isStream
    && (!!node.audio || String(node.type || "").includes("Source"))
    && String(node.name || "") !== "quickshell"
}

// A Bluetooth headset's microphone: WirePlumber's stand-in for it
// (bluez_input.<address>), or the headset's own. Recording from it switches
// the headset from its music to a call: the music pauses, and the
// microphone hears nothing until the call is up, a second or two on.
function headset(name) {
  return /^bluez_(input|source)\./.test(String(name || ""))
}

// A Bluetooth headset's own microphone in a call (bluez_input.<address, its
// colons as "_">.<n>, as WirePlumber names it) beside the stand-in it lists
// in its place (bluez_input.<address>): the same microphone, by the same
// name.
function behindStandIn(node, names) {
  var own = /^(bluez_input\..+)\.\d+$/.exec(String(node.name || ""))
  return !!own && names.some(n => n.replace(/[^\w.-]/g, "_") === own[1])
}

// The inputs among PipeWire's nodes, from its QML list; none of those gone,
// which the list holds as null for a moment, and each microphone once.
function inputs(nodes) {
  var list = Array.from(nodes || []).filter(isInput)
  var names = list.map(n => String(n.name || ""))
  return list.filter(n => !behindStandIn(n, names))
}
