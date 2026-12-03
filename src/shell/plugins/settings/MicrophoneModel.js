.pragma library

// Settings → Dictation's Microphone, apart from its QML: the choices, from
// PipeWire's nodes and `nova dictation microphone --shell`, and what the
// line under it says. nova-dictationd makes the choice itself at each
// dictation (src/dictation/src/mic.rs); this only shows it and keeps the
// user's.

// A node's name as Settings → Sound shows it (SoundView.qml's label).
function label(node) {
  var p = node && node.ready && node.properties ? node.properties : {}
  var text = String(node.nickname || p["node.nick"] || node.description || p["node.description"] || node.name || "")
  return text.replace(/^sof-soundwire\s+/i, "").replace(/\s+(Output|Input)$/i, "").replace(/\bMicrophones\b/g, "Microphone")
}

// The microphones PipeWire has, as Sound lists its inputs: { value: the
// node's name, label }. None of the shell's own, nor a stream; none that
// is gone (a list of nodes holds null for a moment).
function inputs(nodes) {
  var list = []
  var all = Array.from(nodes || [])
  for (var i = 0; i < all.length; i++) {
    var n = all[i]
    if (!n || n.isStream || n.isSink || !n.audio || !n.name || String(n.name) === "quickshell") continue
    list.push({ value: String(n.name), label: label(n) })
  }
  return list
}

// `nova dictation microphone --shell`: "<chosen node>\t<its name>\t<
// Automatic's node>\t<its name>\t<the headphones it stands in for>", the
// chosen ones empty for Automatic.
function read(line) {
  var f = String(line || "").replace(/\n+$/, "").split("\t")
  return {
    chosen: f[0] || "",
    chosenLabel: f[1] || f[0] || "",
    automatic: f[2] || "",
    automaticLabel: f[3] || "",
    standsInFor: f[4] || ""
  }
}

function labelIn(list, value) {
  for (var i = 0; i < list.length; i++) if (list[i].value === value) return list[i].label
  return ""
}

// The Dropdown's options: Automatic, with the microphone it takes now, as
// macOS's dictation shows it; each microphone; and the one chosen, when it
// is not connected.
function choices(list, state) {
  var now = labelIn(list, state.automatic) || state.automaticLabel
  var options = [{ value: "", label: now ? "Automatic (" + now + ")" : "Automatic" }].concat(list)
  if (state.chosen && labelIn(list, state.chosen) === "")
    options.push({ value: state.chosen, label: state.chosenLabel + " (not connected)" })
  return options
}

// The line under it: why Automatic takes the one it does, when that is not
// the input chosen in Sound, or what happens while the one chosen is gone.
function detail(list, state) {
  if (state.chosen) return labelIn(list, state.chosen) ? "" : "Automatic until it is connected"
  if (state.standsInFor) return state.standsInFor + " keeps playing in full quality while you dictate"
  return ""
}
