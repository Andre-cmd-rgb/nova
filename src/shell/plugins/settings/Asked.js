.pragma library

// The changes asked of Settings and not read back yet, laid over what was
// read (SettingsState). A change names what it sets by its path in
// `nova-settings state`, "bar.transparent", and the value it sets there; an
// array's place is a number, "displays.displays.0". What is not on a path
// stays the very object that was read.

// <read> with each change in <asked> ({path, value}, in the order asked) set.
function over(read, asked) {
  return asked.reduce((out, change) => put(out, String(change.path).split("."), change.value), read)
}

function put(node, keys, value) {
  if (keys.length === 0) return value
  const copy = Array.isArray(node) ? node.slice() : Object.assign({}, node)
  copy[keys[0]] = put(copy[keys[0]], keys.slice(1), value)
  return copy
}

// <changes>, by their paths in what a view is given, by their paths in the
// whole state: under <section>, or from the top for one with a slash before
// it, "/bar.shown". null for none.
function under(section, changes) {
  if (!changes) return null
  const out = {}
  for (const path in changes) out[path[0] === "/" ? path.slice(1) : section + "." + path] = changes[path]
  return out
}
