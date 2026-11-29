.pragma library

// A power mode as the shell shows it, from power-profiles-daemon's name for it
// (what `nova-power-profile list` prints): its name in words and its icon.
// Settings → Performance and the menu's Power Mode read it here, so that a
// mode is called the same in both; the bar's battery panel and Battery Life
// still name theirs themselves, until they are moved onto it
// (tests/unit/shell/single-source.bats lists them, and finds any other
// place that names one itself).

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
