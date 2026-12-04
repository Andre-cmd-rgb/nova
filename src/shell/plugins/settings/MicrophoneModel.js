.pragma library
.import "../../Commons/AudioNodes.js" as AudioNodes

// Settings → Dictation's Microphone, apart from its QML: the choices, from
// PipeWire's nodes and `nova dictation microphone --shell`, and what the
// line under it says. nova-dictationd makes the choice itself at each
// dictation (src/dictation/src/mic.rs); this only shows it and keeps the
// user's.

// The microphones, as Settings → Sound lists its inputs and names them
// (Commons/AudioNodes.js): { value: the node's name, label }.
function inputs(nodes) {
  return AudioNodes.inputs(nodes).filter(n => !!n.name).map(n => ({ value: String(n.name), label: AudioNodes.name(n) }))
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
