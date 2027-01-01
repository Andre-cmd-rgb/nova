.pragma library

// What names a tray icon in the tray widget's `hidden` and `names` settings, for
// the bar, which reads them, and Settings, which writes them: its
// StatusNotifierItem Id. Electron's apps all share chrome_status_icon_1, so such
// an icon goes by its Id and its title, a tab between. An Id alone hides every
// icon with it.

function idOf(item) {
  return String(item && item.id || "")
}

// Its Title, or its tooltip's where that is empty, as it is of Electron's.
function titleOf(item) {
  return String(item && (item.title || item.tooltipTitle) || "")
}

// Whether <id> says nothing of its app: Chromium's own counter.
function shared(id) {
  return /^chrome_status_icon_[0-9]+$/.test(id)
}

// What names <item> among <items> (those in the tray now): its Id, with its
// Title when the Id says nothing of the app or another icon with a title of
// its own has it too (two the same are one to the user).
function keyOf(item, items) {
  const id = idOf(item)
  const title = titleOf(item)
  const others = (Array.isArray(items) ? items : []).filter(one => idOf(one) === id && titleOf(one) !== title)
  return shared(id) || others.length > 0 ? id + "\t" + title : id
}

// The Id a key names, and the Title, "" for a key that is an Id alone.
function idIn(key) {
  const tab = String(key).indexOf("\t")
  return tab === -1 ? String(key) : String(key).slice(0, tab)
}

function titleIn(key) {
  const tab = String(key).indexOf("\t")
  return tab === -1 ? "" : String(key).slice(tab + 1)
}

// Whether <away>, a list of keys, hides <item>: its Id alone, or its Id with
// its Title.
function hides(away, item) {
  const id = idOf(item)
  return away.indexOf(id) !== -1 || away.indexOf(id + "\t" + titleOf(item)) !== -1
}
