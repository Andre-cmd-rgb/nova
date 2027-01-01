.pragma library

// The battery menu's rules, apart from its items: what the battery is doing,
// in one word, and what is shown for it. UPower's state comes in as a word as
// well: "charging", "full", "pending", or "" for any other.

// A battery in tenths, from empty to full, with a bolt and without.
var TENTHS = {
  bolt: ["󰢜", "󰂆", "󰂇", "󰂈", "󰢝", "󰂉", "󰢞", "󰂊", "󰂋", "󰂅"],
  bare: ["󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]
}

var LINES = { charging: "Charging", spending: "On battery", held: "At its charge limit", stopped: "Not charging", full: "Fully charged" }

// Kept short of full by a charge limit, asked while it is plugged in: a
// limit is on (Charge.limited), and UPower says it holds in one of three
// ways: pending-charge; fully-charged below 99%; or charging below 99% with
// next to nothing flowing in (0.2 W at most, or eight hours or more to go).
// The charger's own rest after a full charge is no limit's, and Charge reads
// it as full. <level> is Charge's, 0 to 1.
function held(device, state, level, limited) {
  if (!limited) return false
  var short = level < 0.99
  var trickle = Number(device.changeRate || 0) <= 0.2 || Number(device.timeToFull || 0) >= 8 * 60 * 60
  return state === "pending" || (state === "full" && short) || (state === "charging" && short && trickle)
}

// What the battery is doing: "none" without one; "held" by its limit; "full";
// "spending"; and plugged in, "stopped" when UPower says it waits with no limit
// on (a charger too weak, a battery too warm), else "charging".
function flow(device, onBattery, state, level, limited) {
  if (!device || !device.isPresent) return "none"
  if (!onBattery && held(device, state, level, limited)) return "held"
  if (state === "full") return "full"
  if (onBattery) return "spending"
  if (state === "pending") return "stopped"
  return level >= 1 ? "full" : "charging"
}

// The battery at its tenth of <charge>, with a bolt while it charges or is
// full.
function icon(flow, charge) {
  if (flow === "none") return ""
  return TENTHS[flow === "charging" || flow === "full" ? "bolt" : "bare"][flow === "full" ? 9 : Math.max(0, Math.min(9, Math.floor(charge * 10)))]
}

function line(flow) {
  return LINES[flow] || ""
}

// UPower's guess at a time, in seconds, for when Nova's own record has none,
// written as that is.
function span(seconds) {
  const minutes = Math.round(Number(seconds || 0) / 60)
  if (minutes < 1) return ""
  return [minutes >= 60 ? Math.floor(minutes / 60) + "h" : "", minutes % 60 ? minutes % 60 + "m" : ""].filter(Boolean).join(" ")
}

// The figures under the charge, each [name, value], of what nova-battery-info
// printed; one it does not know is left out. What it printed before the
// charger went in or out is a time and a power of the other way.
function figures(facts, flow, guess) {
  const moving = flow === "spending" || flow === "charging"
  const before = facts.state === (flow === "spending" ? "charging" : "discharging")
  return [
    moving ? [flow === "spending" ? "Time left" : "Time to full", (before ? "" : facts.time) || span(guess) || "Not known yet"] : ["", ""],
    [flow === "spending" ? "Using" : "Charging at", moving && !before && facts.rate !== "0W" ? facts.rate : ""],
    ["Battery size", facts.size],
    ["Charge cycles", facts.cycles]
  ].filter(pair => pair[1])
}

// nova-battery-info --shell: a field's name, a tab and its value, a line each.
function fields(text) {
  const read = {}
  for (const line of String(text || "").split("\n")) {
    const tab = line.indexOf("\t")
    if (tab > 0) read[line.slice(0, tab)] = line.slice(tab + 1).trim()
  }
  return read
}

// ----------------------------------------------------------- charge limit

// What `nova-battery-limit --json` says, as { on, label, command }: whether
// charging stops short, where that is or would be, and the command that turns
// it the other way. Null for a battery with no limit to set.
function limit(text) {
  var told
  try {
    told = JSON.parse(text)
  } catch (e) {
    return null
  }
  if (!told || told.kind !== "threshold" && told.kind !== "switch") return null
  const on = told.on === true
  const at = on ? told.limit : Math.min(told.highest || 99, Math.max(told.lowest || 50, 80))
  return {
    on: on,
    label: told.kind === "switch" ? "Stop charging before full" : "Stop charging at " + at + "%",
    command: ["nova-battery-limit", on ? "off" : told.kind === "switch" ? "on" : String(at)]
  }
}
