.pragma library

// The volume, brightness and keyboard light keys' arithmetic, and which sound
// output is which.

// ---------------------------------------------------------------- volume

// The volume <volume> (PipeWire's, 1.0 at 100%) moves to by <delta> percent.
// Up stops at 100, even from above it; down at 0.
function volumeStep(volume, delta) {
  var next = Math.round(Number(volume || 0) * 100) + delta
  return Math.max(0, delta > 0 ? Math.min(next, 100) : next)
}

// Whether a held volume key has further to go from <percent>.
function volumeMore(percent, delta) {
  return delta > 0 ? percent < 100 : percent > 0
}

// The OSD's icon: struck through when muted, else its own speaker, which has
// as many waves as the level it is given.
function volumeIcon(muted) {
  return muted ? "volume-muted" : ""
}

// An output of its own, as against a program's in front of one.
function isHardware(node) {
  return /^(alsa|bluez)_output\./.test(String(node && node.name || ""))
}

// Where the loudness of <sink> is: itself, or the hardware a program in front
// of it (EasyEffects, a filter chain) plays into, found along PipeWire's
// <links>, each from a <source> node to a <target>. A program's own volume is
// what goes into its effects, and turning that changes the sound more than
// its loudness. Null where no link leads to hardware, as while it is idle.
function loudSink(sink, links) {
  if (!sink || isHardware(sink)) return sink
  var seen = [sink]
  for (var i = 0; i < seen.length; i++) {
    for (var link of links) {
      if (!link || !link.source || !link.target || seen.indexOf(link.target) >= 0) continue
      if (link.source !== seen[i] && !continues(seen[i], link.source)) continue
      if (isHardware(link.target)) return link.target
      seen.push(link.target)
    }
  }
  return null
}

// A filter chain is two nodes with no link between them: what is played into
// effect_input.x comes out of effect_output.x.
function continues(into, out) {
  var name = String(into.name || "")
  return /input/.test(name) && name.replace("input", "output") === String(out.name || "")
}

// --------------------------------------------------------------- outputs

// The outputs as `pactl -f json list sinks` prints them, each { name, label,
// plugged, speakers, arrival }: whether something is in its jack (or it has
// none), whether it is the computer's own speakers, and whether it is one the
// sound goes to as it comes: a "display", a "headset", or "". Null for no
// answer, as while the sound server starts again.
function outputs(text) {
  var list
  try {
    list = JSON.parse(text)
  } catch (e) {
    return null
  }
  return !Array.isArray(list) ? null : list.map(function (sink) {
    var facts = sink.properties || {}
    var ports = sink.ports || []
    var port = ports.find(p => p.name === sink.active_port) || ports[0] || {}
    var usb = facts["device.bus"] === "usb"
    var display = port.type === "HDMI" || /hdmi|displayport/i.test(sink.name)
    var worn = /^head|^handset/.test(facts["device.form_factor"] || facts["device.form-factor"] || "")
    return {
      name: sink.name,
      label: sink.description || sink.name,
      plugged: ports.length === 0 || ports.some(p => p.availability !== "not available"),
      speakers: /^alsa_output\./.test(sink.name) && !usb && !display && port.type !== "Headphones" && port.type !== "Line",
      arrival: display ? "display" : /^bluez_output\./.test(sink.name) || usb && worn ? "headset" : ""
    }
  })
}

// The displays and headsets among the outputs <now> that have come since
// <before> and are not <known>, by name: each is met once.
function arrivals(now, before, known) {
  var there = o => before.some(b => b.name === o.name && b.plugged)
  return now.filter(o => o.plugged && o.arrival !== "" && !there(o) && known.indexOf(o.name) < 0)
}

// The one of them the sound moves to, a headset first, or null. Only from the
// computer's own speakers: what is worn or was chosen keeps it.
function moveTo(arrived, now, current) {
  var playing = now.find(o => o.name === current)
  if (!playing || !playing.speakers) return null
  return arrived.find(o => o.arrival === "headset") || arrived[0] || null
}

// The output after <current> among those plugged in, round to the first.
function nextOutput(now, current) {
  var list = now.filter(o => o.plugged)
  return list[(list.findIndex(o => o.name === current) + 1) % list.length] || null
}

// ------------------------------------------------------------ brightness

// The brightness a key moves to from <current>: by 5, by 1 at 5% and under
// and with Alt, all the way with Shift. Never below 1%, where a panel is as
// dim as it goes and still lit.
function brightnessStep(current, key) {
  switch (key) {
    case "up": return Math.min(100, current + (current < 5 ? 1 : 5))
    case "down": return Math.max(1, current - (current <= 5 ? 1 : 5))
    case "up-fine": return Math.min(100, current + 1)
    case "down-fine": return Math.max(1, current - 1)
    case "max": return 100
    case "min": return 1
  }
  return current
}

// Whether a held brightness key has further to go from <percent>; all the
// way is one press.
function brightnessMore(percent, key) {
  return key === "up" || key === "up-fine" ? percent < 100 : key === "down" || key === "down-fine" ? percent > 1 : false
}

// The percent <raw> out of <max> is, or -1 unread; and back, never 0, which
// turns some panels off.
function percentOf(raw, max) {
  return raw >= 0 && max > 0 ? Math.round(raw * 100 / max) : -1
}

function rawOf(percent, max) {
  return Math.max(1, Math.round(percent * max / 100))
}

// `brightnessctl -lm`: a device, its class, its level, its percent and its
// most, a line each. The graphics card's own backlight comes before the
// firmware's (acpi_video). { device, max }, or null for none.
function backlight(text) {
  var found = String(text || "").split("\n").map(line => line.trim().split(",")).filter(cells => cells[1] === "backlight" && cells[4] > 0)
  var best = found.find(cells => !/^acpi_video/.test(cells[0])) || found[0]
  return best ? { device: best[0], max: Number(best[4]) } : null
}

// A laptop's own panel, whose brightness is its backlight's; any other
// display's is set over DDC/CI.
function isInternal(name) {
  return /^(eDP|LVDS|DSI)-/.test(String(name || ""))
}

// The display the brightness keys act on, of the <screens> in use: the
// focused one; where Quickshell's record of that is out of date (the lid shut
// with one monitor), the laptop's own among them, or the first.
function brightnessTarget(focused, screens) {
  if (screens.length === 0 || screens.indexOf(focused) >= 0) return focused
  return screens.find(isInternal) || screens[0]
}

// What a monitor's helper answered, "<bus> <value> <max> <reversed>", as
// { bus, percent, max, reversed }; null for no answer.
function ddcAnswer(text) {
  var cells = String(text || "").trim().split(/\s+/).map(Number)
  if (cells.length !== 4 || cells.some(isNaN) || cells[2] <= 0) return null
  var reversed = cells[3] === 1
  var percent = percentOf(reversed ? cells[2] - cells[1] : cells[1], cells[2])
  return { bus: cells[0], percent: percent, max: cells[2], reversed: reversed }
}

// -------------------------------------------------------- keyboard light

// The level a key moves to from <current> out of <max>: a tenth of the range
// at a time, one level at least; cycle goes from the top round to off.
function keyboardStep(current, max, key) {
  var step = Math.max(1, Math.floor(max / 10))
  if (key === "up") return Math.min(max, current + step)
  if (key === "down") return Math.max(0, current - step)
  return current + step <= max ? current + step : 0
}

function keyboardMore(level, max, key) {
  return key === "up" ? level < max : key === "down" ? level > 0 : false
}

// The microphone key's light for the default microphone's <audio>: "on" while
// it is muted, "off" while it is not, and "" with none, which leaves it be.
function micLight(audio) {
  return audio ? audio.muted ? "on" : "off" : ""
}
