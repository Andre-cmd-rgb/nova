.pragma library
.import "../../Commons/TrayKey.js" as TrayKey

// The Bar page's tray icons: a row for each icon in the tray and each hidden
// one, and the tray widget's `hidden` and `names` as a switch changes them.
// Both go by an icon's key (Commons/TrayKey.js); `names` keeps what a hidden
// icon is called, as its app may not be there to say.

// What an icon calls its app, in one line.
function nameOf(item) {
  return String(item && (item.title || item.tooltipTitle) || "").replace(/\s+/g, " ").trim().slice(0, 60)
}

// { id, name, hidden, here } by name: id is the key, here whether its app
// shows the icon now.
function rows(items, hidden, names) {
  const out = []
  const seen = {}
  for (const item of items) {
    const id = TrayKey.idOf(item)
    const key = TrayKey.keyOf(item, items)
    if (id === "" || seen[key]) continue
    // What hides it is listed with it, not as one not running.
    seen[key] = seen[id] = seen[id + "\t" + TrayKey.titleOf(item)] = true
    out.push({ id: key, name: nameOf(item) || names[key] || names[id] || id, hidden: TrayKey.hides(hidden, item), here: true })
  }
  for (const key of hidden) {
    if (seen[key]) continue
    seen[key] = true
    out.push({ id: key, name: names[key] || TrayKey.titleIn(key) || TrayKey.idIn(key), hidden: true, here: false })
  }
  return out.sort((one, other) => one.name.toLowerCase().localeCompare(other.name.toLowerCase()) || one.id.localeCompare(other.id))
}

function itemOf(items, key) {
  return items.find(one => TrayKey.keyOf(one, items) === key)
}

// <hidden> without what hides <key>'s icon: the key, and its Id alone, which
// hides every icon with it; the others stay hidden by their own keys.
function show(hidden, key, items) {
  const id = TrayKey.idIn(key)
  const out = hidden.filter(one => one !== key && one !== id && !(id === key && TrayKey.idIn(one) === id))
  if (id === key || hidden.indexOf(id) === -1) return out
  for (const other of items) {
    const theirs = TrayKey.keyOf(other, items)
    if (TrayKey.idOf(other) === id && theirs !== key && out.indexOf(theirs) === -1) out.push(theirs)
  }
  return out
}
