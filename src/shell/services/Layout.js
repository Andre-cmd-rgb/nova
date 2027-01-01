.pragma library

// What the shell's verbs do to a shell.json: where a widget is in the bar
// layout, where a new one goes, moving one, setting one up, and the lists
// that name a plugin as on or off. Each function works on the config it is
// handed, in place, and knows nothing of files or of which plugins exist.

var SECTIONS = ["left", "center", "right"]

// The widget after which a section's newcomer goes when nothing else says
// where.
var ANCHORS = { left: "nova.workspaces", center: "nova.weather", right: "nova.tray" }

function isObject(value) {
  return !!value && typeof value === "object" && !Array.isArray(value)
}

function emptyLayout() {
  return { left: [], center: [], right: [] }
}

// The id of a layout entry, which is { id, ...settings } or the bare id.
function entryId(entry) {
  if (isObject(entry)) return String(entry.id)
  return String(entry || "")
}

// Whether a layout entry is switched off: it keeps its place in the layout,
// so that switching the widget on again puts it back there, and the bar
// leaves it out.
function isHidden(entry) {
  return isObject(entry) && entry.off === true
}

// Where widget <id> is in the bar, looking only in section <only> when one
// is named: { section, index }, or null. A widget switched off is found too,
// at the place it keeps.
function find(config, id, only) {
  var layout = isObject(config) && isObject(config.bar) ? config.bar.layout : null
  if (!isObject(layout)) return null
  var wanted = String(id)
  for (var s = 0; s < SECTIONS.length; s++) {
    var section = SECTIONS[s]
    var list = layout[section]
    if ((only && only !== section) || !Array.isArray(list)) continue
    var index = list.findIndex(function(entry) { return entryId(entry) === wanted })
    if (index >= 0) return { section: section, index: index }
  }
  return null
}

// Where shell.json names plugin <id>: in the bar, else in plugins, as
// { list, index } (the list holding the entry), or null.
function locate(config, id) {
  if (!isObject(config)) return null
  var spot = find(config, id, "")
  if (spot) return { list: config.bar.layout[spot.section], index: spot.index }
  if (!Array.isArray(config.plugins)) return null
  var wanted = String(id)
  var at = config.plugins.findIndex(function(named) { return !!named && String(named.id || "") === wanted })
  return at >= 0 ? { list: config.plugins, index: at } : null
}

// Whether shell.json names plugin <id> and has not switched it off, for a
// plugin that is on only while named.
function named(config, id) {
  var spot = locate(config, id)
  return spot !== null && !isHidden(spot.list[spot.index])
}

// Whether widget <id> is in the bar and not switched off.
function shown(config, id) {
  var spot = find(config, id, "")
  return spot !== null && !isHidden(config.bar.layout[spot.section][spot.index])
}

// Switches widget <id>'s entry off, or on again, where it stands. False when
// the bar has no entry for it.
function setHidden(config, id, hidden) {
  var spot = find(config, id, "")
  if (!spot) return false
  var list = config.bar.layout[spot.section]
  var entry = isObject(list[spot.index]) ? list[spot.index] : { id: entryId(list[spot.index]) }
  if (hidden) entry.off = true
  else delete entry.off
  list[spot.index] = entry
  return true
}

// Fills in what the verbs count on: a bar whose layout has its three
// lists, and a list of plugins.
function shape(config) {
  if (!isObject(config.bar)) config.bar = {}
  if (!isObject(config.bar.layout)) config.bar.layout = {}
  SECTIONS.forEach(function(section) {
    if (!Array.isArray(config.bar.layout[section])) config.bar.layout[section] = []
  })
  if (!Array.isArray(config.plugins)) config.plugins = []
}

// Where <placement> puts a widget: { section, index }, or { error }. Next to
// the widget it names before or after; else at its index; else after the
// section's anchor; else at the end. The section is the one it names, or
// <fallback>, whose list this makes if the layout has none.
function place(config, placement, fallback) {
  var wish = placement || {}
  var section = SECTIONS.indexOf(String(wish.section || "")) >= 0 ? String(wish.section) : fallback
  var neighbour = String(wish.before || wish.after || "")
  if (neighbour) {
    var next = find(config, neighbour, wish.section && section ? section : "")
    if (!next) return { error: "could not find target widget " + neighbour }
    return { section: next.section, index: wish.after ? next.index + 1 : next.index }
  }
  var layout = config.bar.layout
  if (!Array.isArray(layout[section])) layout[section] = []
  var end = layout[section].length
  if (wish.index !== undefined && wish.index !== null)
    return { section: section, index: Math.min(end, Math.max(0, Math.floor(Number(wish.index)))) }
  var anchor = find(config, ANCHORS[section], section)
  return { section: section, index: anchor ? anchor.index + 1 : end }
}

// Whether a placement names a place at all; {} leaves it to the defaults.
function namesPlace(placement) {
  return isObject(placement) && ["section", "index", "before", "after"].some(function(key) {
    var value = placement[key]
    return value !== undefined && value !== null && value !== ""
  })
}

// Where Nova's default layout, <defaults>, keeps widget <id>, in this bar:
// in its section there, before the first of its later neighbours there that
// this bar has, else after the nearest earlier one, else at the end. Null
// for a widget the default layout lacks.
function homePlace(config, defaults, id) {
  var home = find(defaults, id, "")
  if (!home) return null
  var row = defaults.bar.layout[home.section]
  for (var later = home.index + 1; later < row.length; later++) {
    var before = find(config, entryId(row[later]), home.section)
    if (before) return { section: home.section, index: before.index }
  }
  for (var earlier = home.index - 1; earlier >= 0; earlier--) {
    var after = find(config, entryId(row[earlier]), home.section)
    if (after) return { section: home.section, index: after.index + 1 }
  }
  return { section: home.section, index: config.bar.layout[home.section].length }
}

// Moves widget <id> to where <placement> says (place): from
// fromSection[fromIndex] when it gives an index, else from wherever it is,
// in fromSection if it names one. "" when done, else what was wrong, with
// the layout as it was.
function move(config, id, placement) {
  var wanted = String(id)
  var layout = config.bar.layout
  var from
  if (placement.fromIndex !== undefined && placement.fromIndex !== null) {
    var section = String(placement.fromSection || "")
    if (!section) return "from-index requires from-section"
    var at = Math.floor(Number(placement.fromIndex))
    var list = layout[section]
    if (!Array.isArray(list) || at < 0 || at >= list.length) return "no widget at " + section + "[" + at + "]"
    if (entryId(list[at]) !== wanted) return "widget at " + section + "[" + at + "] is not " + wanted
    from = { section: section, index: at }
  } else {
    from = find(config, wanted, String(placement.fromSection || ""))
    if (!from) return "could not find widget " + wanted
  }
  var moving = layout[from.section].splice(from.index, 1)[0]
  var to = place(config, placement, from.section)
  if (to.error) {
    layout[from.section].splice(from.index, 0, moving)
    return to.error
  }
  layout[to.section].splice(to.index, 0, moving)
  return ""
}

// Sets <key> to <value> in widget <id>'s entry: the one at the selector's
// (from)section[(from)index] when it gives an index, else the widget
// wherever it is, in that section if it names one. A bare id becomes an
// object, as in writeSettings: the clock's hours, read from a bare
// "nova.clock" as Nova's, can be set there too. "" when done, else what
// was wrong.
function setOption(config, id, key, value, selector) {
  var which = selector || {}
  var section = String(which.fromSection || which.section || "")
  var index = which.fromIndex !== undefined && which.fromIndex !== null ? which.fromIndex : which.index
  var spot
  if (index === undefined || index === null) {
    spot = find(config, id, section)
    if (!spot) return "could not find widget " + id
  } else {
    if (!section) return "index requires section"
    var at = Math.floor(Number(index))
    var list = config.bar.layout[section]
    if (!Array.isArray(list) || at < 0 || at >= list.length) return "no widget at " + section + "[" + at + "]"
    spot = { section: section, index: at }
  }
  var entry = config.bar.layout[spot.section][spot.index]
  if (entryId(entry) !== String(id)) return "widget at " + spot.section + "[" + spot.index + "] is not " + id
  if (!isObject(entry)) entry = config.bar.layout[spot.section][spot.index] = { id: String(id) }
  entry[String(key)] = value
  return ""
}

// Writes plugin <id>'s <settings>, the whole of them (an id among them is
// ignored), into each of its entries in the bar, a bare id becoming an
// object, or else into its entries in plugins. Whether any entry changed.
function writeSettings(config, id, settings) {
  if (!isObject(config.bar)) config.bar = { layout: emptyLayout() }
  if (!isObject(config.bar.layout)) config.bar.layout = emptyLayout()
  if (!Array.isArray(config.plugins)) config.plugins = []
  var entry = { id: id }
  for (var key in settings) {
    if (key !== "id") entry[key] = settings[key]
  }
  var named = false
  var changed = false
  function rewrite(list, matches) {
    for (var i = 0; i < list.length; i++) {
      if (!matches(list[i])) continue
      named = true
      // A widget switched off stays so.
      var written = JSON.stringify(isHidden(list[i]) ? Object.assign({}, entry, { off: true }) : entry)
      if (JSON.stringify(list[i]) === written) continue
      list[i] = JSON.parse(written)
      changed = true
    }
  }
  SECTIONS.forEach(function(section) {
    rewrite(config.bar.layout[section] || [], function(other) {
      return typeof other === "string" ? other === id : !!other && String(other.id || "") === id
    })
  })
  if (!named) rewrite(config.plugins, function(other) { return !!other && other.id === id })
  return changed
}

// disabledPlugins: the plugins on by default that have been switched off.
function isOff(config, id) {
  return isObject(config) && Array.isArray(config.disabledPlugins) && config.disabledPlugins.indexOf(String(id)) >= 0
}

function markOff(config, id) {
  if (isOff(config, id)) return
  if (Array.isArray(config.disabledPlugins)) config.disabledPlugins.push(id)
  else config.disabledPlugins = [id]
}

// Takes <id> out of disabledPlugins, and the list out once it is empty.
function unmarkOff(config, id) {
  if (!Array.isArray(config.disabledPlugins)) return
  var rest = config.disabledPlugins.filter(function(other) { return other !== id })
  if (rest.length > 0) config.disabledPlugins = rest
  else delete config.disabledPlugins
}

// ------------------------------------------------------------ older configs

// The widgets that were once a part of another plugin, by that plugin's id.
// Until 1.0.0-rc.15 Screen Time's widget was its plugin's own, and its entry
// in the bar both showed the widget and kept the plugin recording. Kept in
// step with nova-shell-config's SHELL_CONFIG_SPLIT (tests/unit/cli/bar.bats).
var SPLIT = {}

// The plugins an earlier Nova had and this one does not. A config may still
// name one: in the bar, in plugins (an object with its id, or the bare id)
// or in disabledPlugins. AirDrop's left Nova in 1.0.0-rc.15. Kept in step
// with nova-shell-config's SHELL_CONFIG_RETIRED (tests/unit/cli/bar.bats).
var RETIRED = ["nova.airdrop", "nova.mobile-data", "nova.screentime", "nova.screentime-today"]

function retired(entry) {
  var id = isObject(entry) ? String(entry.id) : String(entry || "")
  return RETIRED.indexOf(id) >= 0
}

// Whether <config> names a retired plugin anywhere.
function namesRetired(config) {
  if (!isObject(config)) return false
  var layout = isObject(config.bar) && isObject(config.bar.layout) ? config.bar.layout : {}
  return SECTIONS.some(function(section) { return Array.isArray(layout[section]) && layout[section].some(retired) })
    || ["plugins", "disabledPlugins"].some(function(key) { return Array.isArray(config[key]) && config[key].some(retired) })
}

// <config> without the retired plugins, in place: their bar entries and
// their names in plugins and disabledPlugins go, and disabledPlugins with
// them once it is empty. Nothing else is added or shaped.
function dropRetired(config) {
  var layout = isObject(config.bar) && isObject(config.bar.layout) ? config.bar.layout : {}
  SECTIONS.forEach(function(section) {
    if (Array.isArray(layout[section])) layout[section] = layout[section].filter(function(entry) { return !retired(entry) })
  })
  if (Array.isArray(config.plugins)) config.plugins = config.plugins.filter(function(entry) { return !retired(entry) })
  if (Array.isArray(config.disabledPlugins)) {
    config.disabledPlugins = config.disabledPlugins.filter(function(entry) { return !retired(entry) })
    if (config.disabledPlugins.length === 0) delete config.disabledPlugins
  }
}

// The idle times an earlier Nova had and this one does not, under idle: the
// screensaver's wait (idle.screensaver), up to 1.0.0-rc.17. Nothing reads
// one; it is dropped as the file is read, and so from the file at its next
// save. Kept in step with nova-shell-config's SHELL_CONFIG_IDLE_RETIRED
// (tests/unit/cli/bar.bats).
var IDLE_RETIRED = ["screensaver"]

// Whether <config>'s idle has a retired time.
function namesRetiredIdle(config) {
  return isObject(config) && isObject(config.idle)
    && IDLE_RETIRED.some(function(key) { return Object.prototype.hasOwnProperty.call(config.idle, key) })
}

// The widgets Nova's own bar gained after people had bars of their own,
// which a bar of one's own would otherwise never show. The privacy
// indicator was the first. Kept in step with nova-shell-config's
// SHELL_CONFIG_ADDED (tests/unit/cli/bar.bats). A bar records in bar.added
// the ones it has had put in it, Nova's own bar all of them, so that each
// comes once: one taken out by hand stays out.
var ADDED = ["nova.privacy"]

// Whether <config>'s own bar has had widget <id> put in it: bar.added.
function hadAdded(config, id) {
  return Array.isArray(config.bar.added) && config.bar.added.indexOf(id) >= 0
}

// Whether <config>'s own bar lacks widget <id>, which Nova's bar
// (<defaults>) has: not named anywhere in it, not even switched off (an
// entry switched off stays), nor in plugins or disabledPlugins.
function lacks(config, defaults, id) {
  return isObject(config) && isObject(config.bar) && isObject(config.bar.layout)
    && find(defaults, id, "") !== null && locate(config, id) === null && !isOff(config, id)
}

// <config> as this shell reads it: a retired plugin is not named in it
// (dropRetired), nor is a retired idle time (IDLE_RETIRED); a bar entry of a
// plugin whose widget is now a plugin of its own becomes that widget's
// entry, switched off where it stands (so that switching the widget on puts
// it back there), keeping its settings; and the plugin, if the entry was on,
// is named in plugins, so it is on as before.
// A widget of ADDED that a bar of one's own has not had put in it yet
// (bar.added) and lacks is put in it where Nova's bar (<defaults>) has it,
// next to the same neighbours (homePlace), and recorded in bar.added
// whether it was put or not. A new object when that changed anything, else
// <config>.
function upgraded(config, defaults) {
  var gone = namesRetired(config)
  var oldIdle = namesRetiredIdle(config)
  var older = Object.keys(SPLIT).filter(function(plugin) { return find(config, plugin, "") !== null })
  // Only with Nova's bar to go by, and only in a bar of one's own.
  var ownBar = isObject(defaults) && isObject(config) && isObject(config.bar) && isObject(config.bar.layout)
  // Only one Nova's bar has: with Nova's shell.json unreadable (the
  // fallback's bar), nothing is recorded, to be put once it reads again.
  var unrecorded = ownBar ? ADDED.filter(function(id) { return !hadAdded(config, id) && find(defaults, id, "") !== null }) : []
  var added = unrecorded.filter(function(id) { return lacks(config, defaults, id) })
  if (!gone && !oldIdle && older.length === 0 && unrecorded.length === 0) return config
  var copy = JSON.parse(JSON.stringify(config))
  if (gone) dropRetired(copy)
  if (oldIdle) IDLE_RETIRED.forEach(function(key) { delete copy.idle[key] })
  added.forEach(function(id) {
    var section = find(defaults, id, "").section
    if (!Array.isArray(copy.bar.layout[section])) copy.bar.layout[section] = []
    var spot = homePlace(copy, defaults, id)
    copy.bar.layout[spot.section].splice(spot.index, 0, { id: id })
  })
  if (unrecorded.length > 0)
    copy.bar.added = (Array.isArray(copy.bar.added) ? copy.bar.added : []).concat(unrecorded)
  if (older.length === 0) return copy
  shape(copy)
  older.forEach(function(plugin) {
    var widget = SPLIT[plugin]
    var on = false
    for (var spot = find(copy, plugin, ""); spot; spot = find(copy, plugin, "")) {
      var list = copy.bar.layout[spot.section]
      var entry = isObject(list[spot.index]) ? list[spot.index] : { id: plugin }
      on = on || !isHidden(entry)
      if (find(copy, widget, "")) {
        list.splice(spot.index, 1)
        continue
      }
      var moved = Object.assign({}, entry, { id: widget, off: true })
      // Its old switch, which only hid the widget.
      delete moved.indicator
      list[spot.index] = moved
    }
    if (on && !copy.plugins.some(function(named) { return isObject(named) && String(named.id || "") === plugin }))
      copy.plugins.push({ id: plugin })
  })
  return copy
}
