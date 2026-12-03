.pragma library

// A power mode as the shell shows it, from power-profiles-daemon's name for it
// (what `nova-power-profile list` prints): its name in words and its icon.
// Settings → Performance, the menu's Power Mode, the bar's battery panel and
// Battery Life read it here, so that a mode is called the same in all of them
// (tests/unit/shell/single-source.bats finds any other place that names one
// itself). And the list of them as `nova-power-profile list --active-state`
// prints it, which Commons/PowerModes.qml reads for them all.

// power-profiles-daemon's three, by the names GNOME and KDE show for them.
var NAMES = { "power-saver": "Power Saver", "balanced": "Balanced", "performance": "Performance" }
var ICONS = { "power-saver": "󰌪", "balanced": "󰊚", "performance": "󰓅" }
// A mode of another name (a daemon of the future, a driver's own): a plug.
var OTHER_ICON = "󰂄"

// "power-saver" -> "Power Saver"; one it does not know, in words the same way:
// "low-power" -> "Low Power".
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

// Each power source has its own mode (nova-power-profile), so a choice says
// whose it is: in its heading, the bar's power panel's and Settings', the
// same words in both, and in a line what a mode chosen there lasts for.
// <pluggedIn> is Commons.PowerModes's.
function title(pluggedIn) {
  return pluggedIn ? "POWER MODE, PLUGGED IN" : "POWER MODE, ON BATTERY"
}

function lasts(pluggedIn) {
  return pluggedIn
    ? "While plugged in, and every time it is plugged in again."
    : "On battery, until it is plugged in. Every unplug starts in Power Saver."
}

// `nova-power-profile list --active-state`: a mode, a tab, and 1 on the one
// in use, a line each, as { names: [...], active: "" }, a mode named twice
// taken once; nothing is none.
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
