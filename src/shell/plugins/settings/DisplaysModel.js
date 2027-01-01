// Displays' rules, apart from its QML: what `nova monitor list --json` gives
// as choices, and the arrangement: drawn small, and where a display dragged
// lands.

var rotations = [
  { value: "0", label: "Normal" },
  { value: "90", label: "90°" },
  { value: "180", label: "180°" },
  { value: "270", label: "270°" }
]

var vrrs = [
  { value: "off", label: "Off" },
  { value: "fullscreen", label: "Full screen" },
  { value: "on", label: "Always" }
]

// "Lenovo Group Limited L27h-4A" as its box says it: "Lenovo L27h-4A".
function shortName(label) {
  var words = String(label || "")
    .replace(/\b(Group|Limited|Ltd|Inc|Corp|Corporation|Co|Company|Electronics?|Electric|Consumer|Technolog(y|ies)|Computer|Communications|International|GmbH)\b[.,]*/gi, " ")
    .trim().split(/\s+/)
  if (words.length > 1 && words[0].toLowerCase() === words[1].toLowerCase()) words.splice(1, 1)
  return words.join(" ") || String(label || "")
}

// Each display's name in the page, with its connector where two are the same
// model.
function labels(displays) {
  var count = {}
  var out = {}
  ;(displays || []).forEach(function (d) { count[d.label] = (count[d.label] || 0) + 1 })
  ;(displays || []).forEach(function (d) { out[d.name] = shortName(d.label) + (count[d.label] > 1 ? " (" + d.name + ")" : "") })
  return out
}

// "3840x2400" for each resolution, widest first.
function resolutions(modes) {
  var seen = {}
  var out = []
  ;(modes || []).forEach(function (m) {
    var value = m.width + "x" + m.height
    if (seen[value]) return
    seen[value] = true
    out.push({ value: value, label: m.width + " × " + m.height })
  })
  return out
}

// 60 Hz, but 59.95 Hz: a display offering both means them as two.
function hz(refresh) {
  var whole = Math.round(refresh)
  return (Math.abs(refresh - whole) < 0.02 ? whole : Math.round(refresh * 100) / 100) + " Hz"
}

// The rates at <resolution>, fastest first, each the mode to ask for.
function rates(modes, resolution) {
  return (modes || []).filter(function (m) { return m.width + "x" + m.height === resolution })
    .sort(function (a, b) { return b.refresh - a.refresh })
    .map(function (m) { return { value: m.mode, label: hz(m.refresh), refresh: m.refresh } })
}

// The mode at <resolution> that runs at <refresh>, or "".
function rateValue(modes, resolution, refresh) {
  var at = rates(modes, resolution)
  for (var i = 0; i < at.length; i++) {
    if (Math.abs(at[i].refresh - refresh) < 0.02) return at[i].value
  }
  return ""
}

// The mode a new resolution is asked for in: at the rate the display runs at
// now where it has it there, else at the fastest.
function modeAt(modes, resolution, refresh) {
  var same = rateValue(modes, resolution, refresh)
  if (same !== "") return same
  var at = rates(modes, resolution)
  return at.length > 0 ? at[0].value : ""
}

function percent(scale) {
  return Math.round(scale * 100) + "%"
}

// The scale offered that the display is at, or its own where none is: one
// set in monitors.lua need not be one of the page's.
function scaleValue(scales, current) {
  var near = (scales || []).filter(function (s) { return Math.abs(s - current) < 0.005 })
  return String(near.length > 0 ? near[0] : current)
}

function scaleOptions(scales, current) {
  var list = (scales || []).slice()
  if (!list.some(function (s) { return Math.abs(s - current) < 0.005 })) {
    list.push(current)
    list.sort(function (a, b) { return a - b })
  }
  return list.map(function (s) { return { value: String(s), label: percent(s) } })
}

// Hyprland's transforms 0 to 3 are the turns; 4 to 7, flipped, are none of
// the page's.
function rotation(transform) {
  return transform >= 0 && transform <= 3 ? rotations[transform].value : ""
}

// What a display is used as: the main one, one beside it, or to show the
// picture of another. The main one is that until another is made it.
function uses(displays, display, labels) {
  var own = []
  if (display.main || !display.mirror) own.push({ value: "main", label: "Main display" })
  if (!display.main) own.push({ value: "off", label: "Extended display" })
  return own.concat((displays || [])
    .filter(function (d) { return d.name !== display.name && d.enabled && !d.mirror })
    .map(function (d) { return { value: d.name, label: "Mirror of " + labels[d.name] } }))
}

// The display named, among <list>; else the one in use, or the first.
function pick(list, name) {
  var all = list || []
  return all.find(function (d) { return d.name === name }) || all.find(function (d) { return d.focused }) || all[0] || null
}

// ---- the arrangement ------------------------------------------------------

// The displays in it: on, and showing a picture of their own.
function arranged(displays) {
  return (displays || [])
    .filter(function (d) { return d.enabled && !d.mirrorOf && d.logicalWidth > 0 && d.logicalHeight > 0 })
    .map(function (d) { return { name: d.name, x: d.x, y: d.y, w: d.logicalWidth, h: d.logicalHeight } })
}

// How <boxes> are drawn in <width> by <height>, centred: a box's place is its
// own times <scale>, from <x>, <y>. Each side has room for half of any box, and
// for all of <held>, the one under the hand, which may land there.
function fit(boxes, width, height, held) {
  if (boxes.length === 0 || width <= 0 || height <= 0) return { scale: 0, x: 0, y: 0 }
  var left = Math.min.apply(null, boxes.map(function (b) { return b.x }))
  var top = Math.min.apply(null, boxes.map(function (b) { return b.y }))
  var right = Math.max.apply(null, boxes.map(function (b) { return b.x + b.w }))
  var bottom = Math.max.apply(null, boxes.map(function (b) { return b.y + b.h }))
  var scale = Math.min.apply(null, boxes.map(function (b) {
    var sides = b.name === held ? 2 : 1
    return Math.min(width / (right - left + sides * b.w), height / (bottom - top + sides * b.h))
  }))
  return {
    scale: scale,
    x: (width - (right - left) * scale) / 2 - left * scale,
    y: (height - (bottom - top) * scale) / 2 - top * scale
  }
}

function over(a, b) {
  return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

function anyOver(boxes) {
  return boxes.some(function (a, i) { return boxes.some(function (b, j) { return j > i && over(a, b) }) })
}

// Edge to edge, so that the pointer crosses from one to the other.
function touching(a, b) {
  var across = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x)
  var down = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y)
  return (across === 0 && down > 0) || (down === 0 && across > 0)
}

// Along an edge: <at> as it is, but never so far that the two hardly touch,
// and in line with the other's start, middle or end where it nearly is.
function along(at, size, other, otherSize, free) {
  if (!free) return other
  var share = Math.min(size, otherSize) / 4
  var kept = Math.max(other - size + share, Math.min(other + otherSize - share, at))
  var lines = [other, other + otherSize - size, other + (otherSize - size) / 2]
  var near = lines.filter(function (line) { return Math.abs(line - kept) < otherSize / 12 })
  return Math.round(near.length > 0 ? near[0] : kept)
}

// The place nearest <box> edge to edge with one of <others> and over none;
// { x, y, where, other }, or null. Without <free>, only in line with the
// other's top or left edge.
function beside(others, box, free) {
  var best = null
  others.forEach(function (o) {
    var y = along(box.y, box.h, o.y, o.h, free)
    var x = along(box.x, box.w, o.x, o.w, free)
    ;[
      { where: "left-of", x: o.x - box.w, y: y }, { where: "right-of", x: o.x + o.w, y: y },
      { where: "above", x: x, y: o.y - box.h }, { where: "below", x: x, y: o.y + o.h }
    ].forEach(function (at) {
      var there = { x: at.x, y: at.y, w: box.w, h: box.h }
      if (others.some(function (b) { return over(there, b) })) return
      var far = Math.pow(at.x - box.x, 2) + Math.pow(at.y - box.y, 2)
      if (!best || far < best.far) best = { x: at.x, y: at.y, where: at.where, other: o.name, far: far }
    })
  })
  return best
}

// <boxes> with the gaps closed that one taken out from between them left.
function joined(boxes) {
  var rest = boxes.slice().sort(function (a, b) { return a.x - b.x || a.y - b.y })
  var out = rest.splice(0, 1)
  while (rest.length > 0) {
    var index = rest.findIndex(function (b) { return out.some(function (o) { return touching(o, b) }) && !out.some(function (o) { return over(o, b) }) })
    var box = Object.assign({}, rest.splice(Math.max(0, index), 1)[0])
    if (index < 0) {
      var at = beside(out, box, true)
      if (at) { box.x = at.x; box.y = at.y }
    }
    out.push(box)
  }
  return out
}

// Display <name> of <boxes> let go at <x>, <y>: where it lands there (x, y),
// next to which (where, other), and every display's place then (places, by
// name, from 0,0), null where that is where they are. Without <free>, the
// others stay.
function land(boxes, name, x, y, free) {
  var box = boxes.find(function (b) { return b.name === name })
  var others = boxes.filter(function (b) { return b.name !== name })
  if (!box || others.length === 0) return null
  if (free) others = joined(others)
  var at = beside(others, { x: x, y: y, w: box.w, h: box.h }, free)
  if (!at) return null
  var all = others.concat([{ name: name, x: at.x, y: at.y }])
  var left = Math.min.apply(null, all.map(function (b) { return b.x }))
  var top = Math.min.apply(null, all.map(function (b) { return b.y }))
  var places = {}
  all.forEach(function (b) { places[b.name] = { x: b.x - left, y: b.y - top } })
  // Drawn by the one it is next to, which may have moved up to the others.
  var from = boxes.find(function (b) { return b.name === at.other })
  var to = others.find(function (b) { return b.name === at.other })
  var still = boxes.every(function (b) { return places[b.name].x - places[name].x === b.x - box.x && places[b.name].y - places[name].y === b.y - box.y })
  return { x: at.x + from.x - to.x, y: at.y + from.y - to.y, where: at.where, other: at.other, places: still ? null : places }
}

// The same for an arrow key: to that side of the display next to it.
function moved(boxes, name, where, free) {
  var box = boxes.find(function (b) { return b.name === name })
  var others = boxes.filter(function (b) { return b.name !== name })
  if (!box || others.length === 0) return null
  var o = others.find(function (b) { return touching(b, box) }) || others[0]
  return land(boxes, name, where === "left-of" ? o.x - box.w : where === "right-of" ? o.x + o.w : o.x,
    where === "above" ? o.y - box.h : where === "below" ? o.y + o.h : o.y, free)
}

// ---- events and the clock ---------------------------------------------------

// Whether a Hyprland event can change what the page shows: a display came or
// went, the config was loaded again, or Nova's displays.lua moved or rescaled
// them, which Hyprland itself says nothing of.
function displaysEvent(name, data) {
  if (["monitoradded", "monitoraddedv2", "monitorremoved", "monitorremovedv2", "configreloaded"].indexOf(name) >= 0) return true
  return name === "custom" && data === "nova-displays"
}

// Whole seconds until <until> (epoch seconds), from <nowMs>.
function secondsLeft(until, nowMs) {
  return Math.max(0, Math.ceil(until - nowMs / 1000))
}

function countdown(seconds) {
  if (seconds <= 0) return "Going back…"
  return "Going back in " + seconds + (seconds === 1 ? " second." : " seconds.")
}
