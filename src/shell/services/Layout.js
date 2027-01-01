.pragma library

// What the shell's verbs do to a shell.json: where a widget is in the bar's
// layout, where a new one goes, moving one, setting one up, and the lists
// that name a plugin as on or off. Each works on the config it is handed, in
// place, and knows nothing of files or of which plugins exist.
//
// An entry of the layout is { id, ...settings } or the bare id. One with
// `off: true` is switched off: the bar leaves it out, and it keeps its place
// for when it is switched on again.

var SECTIONS = ["left", "center", "right"]

// The widget a section's newcomer goes after when nothing else says where.
var ANCHORS = { left: "nova.workspaces", center: "nova.weather", right: "nova.tray" }

function isObject(value) {
  return !!value && typeof value === "object" && !Array.isArray(value)
}

function entryId(entry) {
  return String((isObject(entry) ? entry.id : entry) || "")
}

function isHidden(entry) {
  return isObject(entry) && entry.off === true
}

// The place of widget <id> in the bar, { section, index }, or null; looked
// for in section <only> where one is named. One switched off is found too.
function find(config, id, only) {
  const layout = config?.bar?.layout
  for (const section of SECTIONS) {
    if ((only && only !== section) || !Array.isArray(layout?.[section])) continue
    const index = layout[section].findIndex(entry => entryId(entry) === String(id))
    if (index >= 0) return { section: section, index: index }
  }
  return null
}

// Where the config names plugin <id>, in the bar or else in plugins, as
// { list, index }, or null.
function locate(config, id) {
  const spot = find(config, id, "")
  if (spot) return { list: config.bar.layout[spot.section], index: spot.index }
  if (!Array.isArray(config?.plugins)) return null
  const index = config.plugins.findIndex(entry => entryId(entry) === String(id))
  return index >= 0 ? { list: config.plugins, index: index } : null
}

// Whether the config names plugin <id> and has not switched it off.
function named(config, id) {
  const spot = locate(config, id)
  return spot !== null && !isHidden(spot.list[spot.index])
}

// Whether widget <id> is in the bar and not switched off.
function shown(config, id) {
  const spot = find(config, id, "")
  return spot !== null && !isHidden(config.bar.layout[spot.section][spot.index])
}

// The entry at a place, made an object if it was a bare id.
function entryAt(config, spot) {
  const list = config.bar.layout[spot.section]
  if (!isObject(list[spot.index])) list[spot.index] = { id: entryId(list[spot.index]) }
  return list[spot.index]
}

// Switches widget <id> off, or on again, where it stands. False when the bar
// has no entry for it.
function setHidden(config, id, hidden) {
  const spot = find(config, id, "")
  if (!spot) return false
  const entry = entryAt(config, spot)
  if (hidden) entry.off = true
  else delete entry.off
  return true
}

// Fills in what the verbs count on: the layout's three lists, a list of
// plugins, and one of those switched off or none.
function shape(config) {
  if (!isObject(config.bar)) config.bar = {}
  if (!isObject(config.bar.layout)) config.bar.layout = {}
  for (const section of SECTIONS)
    if (!Array.isArray(config.bar.layout[section])) config.bar.layout[section] = []
  if (!Array.isArray(config.plugins)) config.plugins = []
  if (!Array.isArray(config.disabledPlugins)) delete config.disabledPlugins
}

// A section's place by number, { section, index } or { error }.
function numbered(config, section, number) {
  const index = Math.floor(Number(number))
  const list = config.bar.layout[section]
  if (!Array.isArray(list) || !(index >= 0 && index < list.length)) return { error: "no widget at " + section + "[" + index + "]" }
  return { section: section, index: index }
}

function given(value) { return value !== undefined && value !== null && value !== "" }

// Where <placement> puts a widget: { section, index }, or { error }. Next to
// the widget it names before or after; else at its index; else after the
// section's anchor; else at the end. The section is the one it names, or
// <fallback>.
function place(config, placement, fallback) {
  const wish = placement || {}
  const section = SECTIONS.includes(wish.section) ? wish.section : fallback
  const neighbour = String(wish.before || wish.after || "")
  if (neighbour) {
    const next = find(config, neighbour, wish.section ? section : "")
    if (!next) return { error: "could not find target widget " + neighbour }
    return { section: next.section, index: wish.after ? next.index + 1 : next.index }
  }
  const end = config.bar.layout[section].length
  if (given(wish.index)) return { section: section, index: Math.min(end, Math.max(0, Math.floor(Number(wish.index)))) }
  const anchor = find(config, ANCHORS[section], section)
  return { section: section, index: anchor ? anchor.index + 1 : end }
}

// Whether a placement names a place at all; {} leaves it to the defaults.
function namesPlace(placement) {
  return isObject(placement) && ["section", "index", "before", "after"].some(key => given(placement[key]))
}

// Where Nova's own layout, <defaults>, has widget <id>, in this bar: before
// the first of its later neighbours there that this bar has, else after the
// nearest earlier one, else at the section's end. Null for a widget Nova's
// layout lacks.
function homePlace(config, defaults, id) {
  const home = find(defaults, id, "")
  if (!home) return null
  const row = defaults.bar.layout[home.section].map(entryId)
  for (const later of row.slice(home.index + 1)) {
    const spot = find(config, later, home.section)
    if (spot) return spot
  }
  for (const earlier of row.slice(0, home.index).reverse()) {
    const spot = find(config, earlier, home.section)
    if (spot) return { section: home.section, index: spot.index + 1 }
  }
  return { section: home.section, index: config.bar.layout[home.section].length }
}

// Moves widget <id> to where <placement> says: from fromSection[fromIndex]
// when it gives an index, else from wherever it is, in fromSection if it
// names one. "" when done, else what was wrong, the layout as it was.
function move(config, id, placement) {
  const layout = config.bar.layout
  let from
  if (given(placement.fromIndex)) {
    if (!placement.fromSection) return "from-index requires from-section"
    from = numbered(config, placement.fromSection, placement.fromIndex)
    if (from.error) return from.error
    if (entryId(layout[from.section][from.index]) !== String(id)) return "widget at " + from.section + "[" + from.index + "] is not " + id
  } else {
    from = find(config, id, placement.fromSection)
    if (!from) return "could not find widget " + id
  }
  const moving = layout[from.section].splice(from.index, 1)[0]
  const to = place(config, placement, from.section)
  layout[to.section || from.section].splice(to.error ? from.index : to.index, 0, moving)
  return to.error || ""
}

// Sets <key> to <value> in widget <id>'s entry: the one at the selector's
// (from)section[(from)index] when it gives an index, else the widget wherever
// it is, in that section if it names one. "" when done, else what was wrong.
function setOption(config, id, key, value, selector) {
  const section = String(selector?.fromSection || selector?.section || "")
  const index = selector?.fromIndex ?? selector?.index
  let spot
  if (given(index)) {
    if (!section) return "index requires section"
    spot = numbered(config, section, index)
    if (spot.error) return spot.error
    if (entryId(config.bar.layout[section][spot.index]) !== String(id)) return "widget at " + section + "[" + spot.index + "] is not " + id
  } else {
    spot = find(config, id, section)
    if (!spot) return "could not find widget " + id
  }
  entryAt(config, spot)[String(key)] = value
  return ""
}

// Writes plugin <id>'s <settings>, the whole of them, into its entries in the
// bar, or else into those in plugins. Whether any entry changed. One switched
// off stays so.
function writeSettings(config, id, settings) {
  shape(config)
  const inBar = find(config, id, "") !== null
  let changed = false
  for (const list of inBar ? SECTIONS.map(section => config.bar.layout[section]) : [config.plugins]) {
    list.forEach((entry, index) => {
      if (entryId(entry) !== id) return
      const written = Object.assign({ id: id }, settings, { id: id }, isHidden(entry) ? { off: true } : {})
      if (JSON.stringify(entry) === JSON.stringify(written)) return
      list[index] = written
      changed = true
    })
  }
  return changed
}

// disabledPlugins: the plugins on by default that have been switched off.
function isOff(config, id) {
  return Array.isArray(config?.disabledPlugins) && config.disabledPlugins.includes(String(id))
}

function markOff(config, id) {
  if (!isOff(config, id)) config.disabledPlugins = (config.disabledPlugins || []).concat([id])
}

function unmarkOff(config, id) {
  const rest = (config.disabledPlugins || []).filter(other => other !== id)
  if (rest.length > 0) config.disabledPlugins = rest
  else delete config.disabledPlugins
}
