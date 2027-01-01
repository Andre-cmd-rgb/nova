.pragma library

// nova-theme's own thumbnails, the one kind of picture file the shell decodes
// with no copy (Commons/Pictures.qml), as nova-theme made them in its sandbox:
// <stateHome>/nova/thumbnails/<16 hex digits>.jpg, or .tile.jpg for a tile. Any
// other path may be anything.

function made(path, stateHome, ending) {
  const folder = String(stateHome || "") + "/nova/thumbnails/"
  const text = String(path || "")
  const name = text.slice(folder.length)
  return folder.charAt(0) === "/" && text.startsWith(folder) && /^[0-9a-f]{16}\./.test(name) && name.slice(16) === ending
}

// A picker's thumbnail, 1536x864.
function isThumbnail(path, stateHome) {
  return made(path, stateHome, ".jpg")
}

// A background's tile in Settings › Appearance, 640x360.
function isTile(path, stateHome) {
  return made(path, stateHome, ".tile.jpg")
}
