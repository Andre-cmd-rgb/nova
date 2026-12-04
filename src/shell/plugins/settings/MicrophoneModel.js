.pragma library
.import "../../Commons/AudioNodes.js" as AudioNodes

// Settings → Dictation's Microphone, apart from its QML: the choices, from
// PipeWire's nodes and `nova dictation microphone --shell`, and what the
// line under it says. nova-dictationd makes the choice itself
// (src/dictation/src/mic.rs); this only shows it and keeps the user's.

// The microphones, as Settings → Sound lists its inputs and names them
// (Commons/AudioNodes.js): { value: the node's name, label }.
function inputs(nodes) {
  return AudioNodes.inputs(nodes).filter(n => !!n.name).map(n => ({ value: String(n.name), label: AudioNodes.name(n) }))
}

// `nova dictation microphone --shell`: "<chosen node>\t<its name>\t<the one
// dictation records from now>\t<Automatic's node>\t<its name>\t<the
// headphones Automatic keeps playing>", the chosen ones empty for
// Automatic, and the rest where PipeWire did not answer.
function read(line) {
  var f = String(line || "").replace(/\n+$/, "").split("\t")
  return {
    chosen: f[0] || "",
    chosenLabel: f[1] || f[0] || "",
    inUse: f[2] || "",
    automatic: f[3] || "",
    automaticLabel: f[4] || "",
    standsInFor: f[5] || ""
  }
}

function labelIn(list, value) {
  for (var i = 0; i < list.length; i++) if (list[i].value === value) return list[i].label
  return ""
}

// Whether the one chosen is connected: dictation records from it, as
// nova-dictationd says (a headset jack's with nothing plugged in is not),
// or, where it did not say, PipeWire has it.
function connected(list, state) {
  return state.inUse !== "" ? state.inUse === state.chosen : labelIn(list, state.chosen) !== ""
}

// A Bluetooth headset's microphone: recording from it switches the headset
// from music to a call.
function headset(value) {
  return /^bluez_(input|source)\./.test(String(value || ""))
}

// The Dropdown's options: Automatic, with the microphone it takes now, as
// macOS's dictation shows it; each microphone; and the one chosen, when it
// is not connected.
function choices(list, state) {
  var now = labelIn(list, state.automatic) || state.automaticLabel
  var options = [{ value: "", label: now ? "Automatic (" + now + ")" : "Automatic" }]
  for (var i = 0; i < list.length; i++) {
    var gone = list[i].value === state.chosen && !connected(list, state)
    options.push(gone ? { value: list[i].value, label: list[i].label + " (not connected)" } : list[i])
  }
  if (state.chosen && labelIn(list, state.chosen) === "")
    options.push({ value: state.chosen, label: state.chosenLabel + " (not connected)" })
  return options
}

// The line under it: why Automatic takes the one it does, what a headset
// chosen does to its music, or what happens while the one chosen is gone.
function detail(list, state) {
  if (state.chosen) {
    if (!connected(list, state)) return "While it is not connected, dictation uses Automatic"
    if (headset(state.chosen)) return (labelIn(list, state.chosen) || state.chosenLabel) + " switches to call audio while you dictate"
    return ""
  }
  if (state.standsInFor) return state.standsInFor + " keeps playing in full quality while you dictate"
  return ""
}
