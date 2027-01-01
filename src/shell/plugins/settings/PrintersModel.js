.pragma library

// Printers' rules, apart from its QML: what `nova-printers` says, in plain
// words. Its states are IPP's own: 3 idle, 4 printing, 5 stopped; and its
// reasons, such as media-empty-error.

// A reason without its severity: "media-empty-error" is "media-empty".
function keyword(reason) {
  return String(reason).replace(/-(error|warning|report)$/, "")
}

function has(printer, words) {
  return (printer.reasons || []).some(r => words.indexOf(keyword(r)) >= 0)
}

// What needs someone at the printer, the most pressing first.
const PROBLEMS = [
  ["Cannot be reached", ["offline"]],
  ["Paper jam", ["media-jam"]],
  ["Cover open", ["cover-open", "door-open", "interlock-open"]],
  ["Out of paper", ["media-empty", "media-needed"]],
  ["Out of ink or toner", ["toner-empty", "marker-supply-empty"]]
]

// What a printer is doing, in a few plain words, and how much it matters:
// tone is "problem" (needs the user), "warning" (will soon), "busy",
// "quiet" (paused, not taking jobs) or "ready".
function status(printer) {
  const problem = PROBLEMS.find(one => has(printer, one[1]))
  if (problem) return { text: problem[0], tone: "problem" }
  if (has(printer, ["paused", "moving-to-paused"])) return { text: "Paused", tone: "quiet" }
  if (printer.state === 5) return { text: "Stopped", tone: "problem" }
  if (printer.accepting === false) return { text: "Does not take documents", tone: "quiet" }
  const low = has(printer, ["toner-low", "marker-supply-low"]) ? "Low on ink or toner" : has(printer, ["media-low"]) ? "Low on paper" : ""
  if (printer.state === 4) {
    const job = (printer.jobs || []).find(one => one.state === 5)
    const text = job && job.name ? "Printing “" + job.name + "”" : "Printing"
    // What is low first: a document's name can take the whole line.
    return { text: low ? low + "  ·  " + text : text, tone: "busy" }
  }
  return low ? { text: low, tone: "warning" } : { text: "Ready", tone: "ready" }
}

// A job's state in words: IPP's job-state 3 pending, 4 held, 5 processing,
// 6 stopped.
function jobText(job) {
  if (asksForPassword(job)) return "Asks for a user name and password"
  switch (job.state) {
  case 5: return "Printing"
  case 4: return "On hold"
  case 6: return "Stopped"
  default: return "Waiting"
  }
}

function asksForPassword(job) {
  return (job.reasons || []).some(function (r) { return /authentication|auth-info-required/.test(r) })
}

// ---- ink and toner -----------------------------------------------------------

// What a marker's bar shows: 0 to 100, or -1 when the printer does not say
// (it reports -1 unknown, -2 unavailable, -3 something left).
function levelOf(marker) {
  var level = Number(marker.level)
  return level >= 0 && level <= 100 ? level : -1
}

// The bar's colour: the marker's own, and the page's foreground where the
// printer gives none or one that is not a colour (several in one cartridge).
function markerColor(marker, fallback) {
  return /^#[0-9a-fA-F]{6}$/.test(marker.color || "") ? marker.color : fallback
}

// ---- paper, sides and colour ---------------------------------------------------

// IPP's media keywords for sizes, as "iso_a4_210x297mm" or
// "na_letter_8.5x11in", in a person's words; null for anything else (a
// tray, a type of paper: "auto", "photo", "main").
function paperName(keyword) {
  var m = /^([a-z0-9-]+)_([a-z0-9._-]+)_([0-9.]+)x([0-9.]+)(mm|in)$/.exec(String(keyword))
  if (!m || /borderless/.test(keyword)) return null
  var cls = m[1], name = m[2], w = m[3], h = m[4], unit = m[5]
  if (cls === "iso" || cls === "jis") return /^[a-z]+[0-9]+$/.test(name) ? name.toUpperCase() : null
  if (cls === "na" && /^(letter|legal|ledger|executive|invoice|tabloid)$/.test(name))
    return name.charAt(0).toUpperCase() + name.slice(1)
  if (cls === "na" && /^index-/.test(name)) return name.slice(6).replace("x", "×") + " in"
  // Anything else by its size.
  return w.replace(/\.0+$/, "") + " × " + h.replace(/\.0+$/, "") + " " + (unit === "in" ? "in" : "mm")
}

// The paper sizes a printer takes, in the order it lists them, as
// { value, label }. Two keywords can share a name (the same size in inches
// and millimetres): the first stays.
function papers(supported) {
  const list = []
  for (const keyword of supported || []) {
    const label = paperName(keyword)
    if (label && !list.some(one => one.label === label)) list.push({ value: keyword, label: label })
  }
  return list.slice(0, 40)
}

var sidesNames = {
  "one-sided": "One-sided",
  "two-sided-long-edge": "Two-sided",
  "two-sided-short-edge": "Two-sided, short edge"
}

// Only a printer that does two sides is asked about them.
function sides(supported) {
  var list = (supported || []).filter(function (s) { return sidesNames[s] })
  var two = list.some(function (s) { return s.indexOf("two-sided") === 0 })
  return two ? list.map(function (s) { return { value: s, label: sidesNames[s] } }) : []
}

var colorNames = { color: "Color", monochrome: "Black and white" }

// Color and black and white, when the printer does both.
function colors(supported) {
  var list = (supported || []).filter(function (c) { return colorNames[c] })
  return list.length > 1 ? list.map(function (c) { return { value: c, label: colorNames[c] } }) : []
}

// A choice's options: the printer's own setting first ("Default (A4)"),
// then each of <choices>.
function withDefault(choices, own) {
  const set = choices.find(c => c.value === own)
  return [{ value: "default", label: set ? "Default (" + set.label + ")" : "Default" }].concat(choices)
}

// What a choice is set to, as the dropdown's value.
function chosen(choices, mine) {
  return mine && choices.some(function (c) { return c.value === mine }) ? mine : "default"
}

// ---- rights ---------------------------------------------------------------------

// One plain line for why the controls are off, "" when they are on.
function adminLine(admin) {
  if (!admin || admin.allowed !== false) return ""
  var groups = (admin.groups || []).filter(function (g) { return g !== "root" })
  var group = groups.indexOf("wheel") >= 0 ? "wheel" : groups[0]
  return "Adding, removing and pausing printers is for administrators" + (group ? " (the " + group + " group)" : "") + ". This account is not one."
}

// ---- adding a printer -------------------------------------------------------------

// A printer's name as CUPS has it (no spaces, slashes or number signs) from
// what the device calls itself, not one of <taken>.
function suggestName(device, taken) {
  var base = String(device.info || device.model || "Printer")
    .replace(/[^A-Za-z0-9_-]+/g, "_").replace(/^_+|_+$/g, "").replace(/_+/g, "_")
  if (!base) base = "Printer"
  base = base.slice(0, 40)
  var name = base
  var n = 2
  while ((taken || []).indexOf(name) >= 0) name = base + "_" + n++
  return name
}

// Whether <name> is one CUPS takes.
function validName(name) {
  return /^[^-/#\s][^/#\s]*$/.test(String(name)) && name.length <= 127
}

// How a device found is described under its name.
function deviceText(device) {
  var how = device.driverless ? "Works without a driver"
    : /^usb:/.test(device.uri) ? "USB"
    : /^(socket|lpd|ipp|ipps|http|https|dnssd):/.test(device.uri) ? "Network"
    : ""
  var model = device.model && device.model !== "Unknown" && device.model !== device.info ? device.model : ""
  return [model, how].filter(function (s) { return s }).join("  ·  ")
}

// What a printer is called: in the network by the name it goes by there,
// which CUPS leaves in its address alone. How it was found is no part of it.
function deviceName(device) {
  const own = /^[a-z]+:\/\/([^\/]+)\._[a-z-]+\._tcp\b/.exec(device.uri)
  let name = String(device.info || "")
  try {
    if (own) name = decodeURIComponent(own[1])
  } catch (none) {
    // No name that can be read.
  }
  return name.replace(/ \((driverless|USB)\)$/, "")
}

// The devices not yet printers, those that work without a driver first. One
// found twice (a USB printer, and the driverless address ipp-usb gives it)
// stays once, the driverless one.
function newDevices(devices, printers) {
  const fresh = (devices || []).filter(d => !(printers || []).some(p => p.uri === d.uri))
    .map(d => Object.assign({}, d, { info: deviceName(d) }))
  const sorted = fresh.filter(d => d.driverless).concat(fresh.filter(d => !d.driverless))
  const called = d => d.info || d.uri
  return sorted.filter((d, i) => sorted.findIndex(one => called(one) === called(d)) === i)
}

// The drivers whose names have every word typed, up to <limit>.
function matchingDrivers(drivers, text, limit) {
  const words = String(text).toLowerCase().split(/\s+/)
  return (drivers || []).filter(d => words.every(w => d.name.toLowerCase().indexOf(w) >= 0)).slice(0, limit)
}

// The driver to offer for a device: IPP Everywhere (-m everywhere) when it
// talks IPP, else the first of the drivers CUPS lists for its make and model
// (the best fit comes first).
function recommended(device, drivers) {
  return device.driverless ? { id: "everywhere", name: "Works without a driver" } : (drivers || [])[0] || null
}
