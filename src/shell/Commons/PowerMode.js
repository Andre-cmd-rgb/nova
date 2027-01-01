.pragma library

// A power mode in words, its icon, and nova-power-profile's list of them.

// As GNOME and KDE call them.
var NAMES = { "power-saver": "Power Saver", "balanced": "Balanced", "performance": "Performance" }
var ICONS = { "power-saver": "󰌪", "balanced": "󰊚", "performance": "󰓅" }
// For a mode of another name.
var OTHER_ICON = "󰂄"

// "low-power" is "Low Power".
function name(mode) {
  var text = String(mode || "")
  if (Object.prototype.hasOwnProperty.call(NAMES, text)) return NAMES[text]
  return text.split(/[-_]+/).filter(function (word) { return word !== "" })
    .map(function (word) { return word.charAt(0).toUpperCase() + word.slice(1) }).join(" ")
}

function icon(mode) {
  var text = String(mode || "")
  return Object.prototype.hasOwnProperty.call(ICONS, text) ? ICONS[text] : OTHER_ICON
}

// Each power source has its own mode, so a choice says whose it is, and for how
// long.
function title(pluggedIn) {
  return pluggedIn ? "POWER MODE, PLUGGED IN" : "POWER MODE, ON BATTERY"
}

function lasts(pluggedIn) {
  return pluggedIn
    ? "While plugged in, and every time it is plugged in again."
    : "On battery, until it is plugged in. Every unplug starts in the mode set in Settings."
}

// `nova-power-profile list --active-state`: a mode, a tab, and 1 on the one in use.
function list(text) {
  var read = { names: [], active: "" }
  String(text || "").split("\n").forEach(function (line) {
    var cells = line.trim().split("\t")
    if (cells[0] === "" || read.names.indexOf(cells[0]) >= 0) return
    read.names.push(cells[0])
    if (cells[1] === "1") read.active = cells[0]
  })
  return read
}
