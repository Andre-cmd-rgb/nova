.pragma library
.import "../../../../Commons/TrayKey.js" as TrayKey

// The tray icons to show: all but those <hidden> names (Settings → Menu Bar
// writes it, by Commons/TrayKey.js's keys), by id, then by title, so that
// the order is the same whichever app came first.
function shown(items, hidden) {
  const away = Array.isArray(hidden) ? hidden.map(String) : []
  const text = value => String(value || "")
  return (Array.isArray(items) ? items : []).filter(item => !TrayKey.hides(away, item))
    .sort((one, other) => text(one.id).localeCompare(text(other.id)) || text(one.title).localeCompare(text(other.title)))
}

// What to call an icon's app. An Id that is only Chromium's counter says
// nothing of it.
function nameOf(item) {
  const id = String(item.id || "")
  return String(item.tooltipTitle || item.title || (TrayKey.shared(id) ? "" : id)).trim() || "An app"
}
