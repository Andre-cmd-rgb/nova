.pragma library

// The rows of a menu whose list changes by itself (networks in reach, devices
// a scan finds): a row is { key, group }, its group the section it is in.

// Where the rows stand, from <rows> in the order they would best have. <held>,
// while the user may be about to click one, those <shown> keep their places,
// gone ones too, and new ones go under them all: each in its own section
// where that is below the last one shown, of <sections> from the top, else
// in that last one.
function arrange(shown, rows, held, sections) {
  const now = rows.map(row => ({ key: row.key, group: row.group }))
  if (!held || shown.length === 0) return now
  const there = new Set(shown.map(row => row.key))
  const last = shown[shown.length - 1].group
  const below = group => sections.indexOf(group) > sections.indexOf(last)
  return shown.concat(now.filter(row => !there.has(row.key)).map(row => ({ key: row.key, group: below(row.group) ? row.group : last })))
}

// A network's or a device's name, which anybody may give theirs, on a line: no
// line break makes a row of its own of it, and no mark turns round the words
// after it.
function line(name) {
  return String(name || "").replace(/[\u202a-\u202e\u2066-\u2069]/g, "").replace(/[\s\x00-\x1f\x7f-\x9f]+/g, " ").trim()
}

// The menu's sections, top to bottom, and the rows of one.
function groups(rows) {
  return Array.from(new Set(rows.map(row => row.group)))
}

function keys(rows, group) {
  return rows.filter(row => row.group === group).map(row => row.key)
}
