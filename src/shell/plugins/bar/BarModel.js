.pragma library

// The bar's rules, kept apart from its windows.

const SECTIONS = ["left", "center", "right"]

// The layout's sections as lists of { key, entry }. An entry's key is its
// alone: by it the bar keeps a widget where others come, go or move.
function keyed(layout) {
  const seen = {}
  const sections = {}
  for (const name of SECTIONS) {
    sections[name] = layout[name].map(entry => {
      seen[entry.id] = (seen[entry.id] || 0) + 1
      return { key: entry.id + "#" + seen[entry.id], entry: entry }
    })
  }
  return sections
}

function items(layout) {
  return [].concat(layout.left, layout.center, layout.right)
}

function byKey(layout) {
  const entries = {}
  for (const item of items(layout)) entries[item.key] = item.entry
  return entries
}

// The users' commands to run, each as JSON: [key, command, seconds between
// runs, or 0 for one that runs on].
function commands(layout) {
  return items(layout).filter(item => item.entry.exec)
    .map(item => JSON.stringify([item.key, String(item.entry.exec), Math.max(0, Number(item.entry.interval) || 0)]))
}

// An entry's settings: everything in it but its id.
function settingsOf(entry) {
  const settings = Object.assign({}, entry)
  delete settings.id
  return settings
}

// The id of the widget the <center> is centred on: the one shell.json names,
// else the clock; "" centres the whole section.
function anchorOf(asked, center) {
  return asked === "" ? "" : [asked, "nova.clock"].find(id => center.some(item => item.entry.id === id)) ?? ""
}

// The file of a user's own QML widget, ~/ expanded.
function userFile(source, home) {
  return String(source).replace(/^(~|\$HOME)(?=\/)/, home)
}

// Of a widget's copies, one on each screen's bar, the one a key or a call
// reaches: an open one wherever it is, else one that is drawn on the focused
// screen, else one that is drawn.
function reached(slots, focusedScreen) {
  const rank = slot => (slot.widget.opened === true ? 4 : 0) + (slot.screenName === focusedScreen ? 2 : 0) + (slot.drawn ? 1 : 0)
  return slots.reduce((best, slot) => !best || rank(slot) > rank(best) ? slot : best, null)
}

// A widget's length along the bar: whole pixels, and none for what is no
// length, which would leave every widget without one.
function pixels(wanted) {
  return isFinite(wanted) ? Math.max(0, Math.ceil(wanted)) : 0
}

// Takes <over> px from <items>, in their order, each down to its <least> at
// most. What is left to take; below 0, the room there is to spare.
function squeeze(items, over) {
  for (const item of items) {
    const given = Math.max(0, Math.min(over, item.width - item.least))
    item.width -= given
    over -= given
  }
  return over
}

// Fits the three sections, lists of { key, width, least, vital }, into a bar
// <length> long, <edge> in from each end, with the centre's <anchor>-th item
// (or for -1 the centre as a whole) in the middle. What does not fit takes,
// in turn: the room that widgets can spare, the centre's own first; the
// middle, moved over to where there is room; the room the middle can spare;
// and whole widgets, the centre's first and then those beside it, a <vital>
// one last. { x: where the centre starts, widths: { key: px } }, 0 for a
// widget left out.
function fit(length, edge, left, center, right, anchor) {
  const sum = items => items.reduce((all, item) => all + item.width, 0)
  const core = anchor < 0 ? center : [center[anchor]]
  const before = anchor < 0 ? [] : center.slice(0, anchor)
  const after = anchor < 0 ? [] : center.slice(anchor + 1).reverse()
  // With nothing in the centre, the left section ends where the right begins.
  const middle = sum(center) > 0 ? length / 2 : length - edge - sum(right)
  const sides = [[before.concat(left.slice().reverse()), middle], [after.concat(right), length - middle]]
    .map(([items, half]) => ({ items: items, over: squeeze(items, sum(items) - (half - sum(core) / 2 - edge)) }))
  let shift = 0
  const tight = sides.findIndex(side => side.over > 0)
  if (tight !== -1 && sides[1 - tight].over <= 0) {
    const short = Math.max(0, squeeze(sides[1 - tight].items, sides[1 - tight].over + sides[tight].over))
    shift = (sides[tight].over - short) * (tight === 0 ? 1 : -1)
    sides[tight].over = short
  }
  const over = sides.reduce((all, side) => all + Math.max(0, side.over), 0)
  if (over > 0 && squeeze(core, over) < over) return fit(length, edge, left, center, right, anchor)
  for (const side of sides) {
    for (const item of side.items.filter(item => !item.vital).concat(side.items.filter(item => item.vital))) {
      if (side.over <= 0) break
      side.over -= item.width
      item.width = 0
    }
  }
  const widths = {}
  for (const item of left.concat(center, right)) widths[item.key] = item.width
  return { x: Math.round(middle - sum(core) / 2 + shift - sum(before)), widths: widths }
}

// Where a widget dropped at <x> goes: beside the widget whose edge is the
// nearest, of <places>, { slot, x, width }. { slot, after }, or null.
function dropPlace(places, x) {
  let nearest = null
  for (const place of places) {
    for (const after of [false, true]) {
      const off = Math.abs(x - place.x - (after ? place.width : 0))
      if (!nearest || off < nearest.off) nearest = { slot: place.slot, after: after, off: off }
    }
  }
  return nearest && { slot: nearest.slot, after: nearest.after }
}

// Where <key>'s widget is in shell.json's own <layout>, which lists those
// that are off too: { section, index }, or null.
function placeIn(layout, key) {
  const seen = {}
  for (const section of SECTIONS) {
    const list = Array.isArray(layout?.[section]) ? layout[section] : []
    for (let index = 0; index < list.length; index++) {
      const entry = list[index]
      if (typeof entry !== "string" && (!entry?.id || entry.off === true)) continue
      const id = String(entry.id ?? entry)
      seen[id] = (seen[id] || 0) + 1
      if (id + "#" + seen[id] === key) return { section: section, index: index }
    }
  }
  return null
}

// The move that puts <key>'s widget before or <after> <beside>'s, in
// shell.json's <layout>, by their places there: an id may be on the bar
// twice. null where one of them is not in it.
function moved(layout, key, beside, after) {
  const from = placeIn(layout, key)
  const to = placeIn(layout, beside)
  if (!from || !to) return null
  // It is taken out first, and those after it move up.
  const ahead = from.section === to.section && from.index < to.index
  return { fromSection: from.section, fromIndex: from.index, section: to.section, index: to.index + (after ? 1 : 0) - (ahead ? 1 : 0) }
}
