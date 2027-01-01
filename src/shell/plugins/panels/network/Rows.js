.pragma library

// The rows of a menu whose list changes by itself (networks in reach, devices
// a scan finds): a row is { key, group }, its group the section it is in.

// Where the rows stand, from <rows> in the order they would best have. <held>,
// while the user may be about to click one, those <shown> keep their places,
// gone ones too, and new ones go under them all.
function arrange(shown, rows, held) {
  const now = rows.map(row => ({ key: row.key, group: row.group }))
  if (!held || shown.length === 0) return now
  const there = new Set(shown.map(row => row.key))
  const last = shown[shown.length - 1].group
  return shown.concat(now.filter(row => !there.has(row.key)).map(row => ({ key: row.key, group: last })))
}

// The menu's sections, top to bottom, and the rows of one.
function groups(rows) {
  return Array.from(new Set(rows.map(row => row.group)))
}

function keys(rows, group) {
  return rows.filter(row => row.group === group).map(row => row.key)
}
