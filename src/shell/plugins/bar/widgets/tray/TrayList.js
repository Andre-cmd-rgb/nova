.pragma library
.import "../../../../Commons/TrayKey.js" as TrayKey

// The tray icons to show: all but those <hidden> names (Settings → Menu Bar
// writes it, by Commons/TrayKey.js's keys), by id, then by title, so that
// the order is the same whichever app came first.
function shown(items, hidden) {
  const away = Array.isArray(hidden) ? hidden.map(String) : []
  const text = value => String(value || "")
  return (Array.isArray(items) ? items : []).filter(item => !TrayKey.hides(away, item))
    .sort((one, other) => text(one.id).localeCompare(text(other.id)) || TrayKey.titleOf(one).localeCompare(TrayKey.titleOf(other)))
}

// The name of an icon given by that alone, with no folder of the app's.
function nameAlone(url) {
  const named = /^image:\/\/icon\/([^?\/]+)$/.exec(String(url || ""))
  return named ? named[1] : ""
}

// An app's own words for a row or a tooltip: on one line, and no longer than
// any shows.
function line(text) {
  return String(text ?? "").slice(0, 300).replace(/[\s\u0000-\u001f\u007f-\u009f]+/g, " ").trim()
}

// What to call an icon's app. An Id that is only Chromium's counter says
// nothing of it.
function nameOf(item) {
  const id = String(item.id || "")
  return line(item.tooltipTitle) || line(item.title) || (TrayKey.shared(id) ? "" : line(id)) || "An app"
}
