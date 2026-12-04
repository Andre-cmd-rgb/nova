.pragma library

// What a sound device is called, and which of PipeWire's nodes are inputs:
// the bar's audio panel, Settings → Sound and Settings → Dictation's
// Microphone read them here, so that a microphone has one name and the
// lists the same ones everywhere.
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

// The inputs among PipeWire's nodes, from its QML list; none of those gone,
// which the list holds as null for a moment.
function inputs(nodes) {
  return Array.from(nodes || []).filter(isInput)
}
