// What the Battery page offers of the charge limit, from `nova battery limit
// --json` ({kind, limit, on, start, lowest, highest}), and the command each
// choice runs. A switch is on or off; a percentage battery takes a limit from
// lowest to highest, or 100 for none.

// Whether the battery has a limit to set at all.
function shown(limit) {
  return !!limit && (limit.kind === "threshold" || limit.kind === "switch")
}

// The limit a percentage battery starts at when it is turned on: 80, or the
// nearest the battery takes.
function first(limit) {
  var lowest = typeof limit.lowest === "number" ? limit.lowest : 50
  var highest = typeof limit.highest === "number" ? limit.highest : 99
  return Math.min(highest, Math.max(lowest, 80))
}

// The command the Limit charging switch runs, from what is in force.
function switchCommand(limit) {
  if (limit.on === true) return ["nova-battery-limit", "off"]
  return ["nova-battery-limit", limit.kind === "switch" ? "on" : String(first(limit))]
}

// What the page shows meanwhile: the switch turned, and a percentage at the
// limit it was turned on at.
function switchChanges(limit) {
  var changes = { "battery.limit.on": limit.on !== true }
  if (limit.on !== true && limit.kind === "threshold") changes["battery.limit.limit"] = first(limit)
  return changes
}

// Whether the battery takes more than one limit, so that a slider from its
// lowest to 100 picks one; one that stops only at 80% (an LG gram's, a
// Toshiba's) has none.
function ranged(limit) {
  return limit.kind === "threshold" && typeof limit.lowest === "number" &&
    typeof limit.highest === "number" && limit.lowest < limit.highest
}

// The slider's marks, every 5 points from its lowest to 100.
function notches(limit) {
  return Math.floor((100 - limit.lowest) / 5) + 1
}
