.pragma library

// The rows of a menu whose list changes by itself (networks in reach, devices
// a scan finds): a row is { key, group }, its group the heading it is under.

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

// The heading over row <index>: its group's, over the group's first.
function heading(rows, index) {
  const row = rows[index]
  return row && (index === 0 || rows[index - 1].group !== row.group) ? row.group : ""
}
