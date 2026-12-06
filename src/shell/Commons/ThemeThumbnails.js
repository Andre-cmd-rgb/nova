.pragma library

// nova-theme's own thumbnails, the one kind of picture file the shell
// decodes as it is, with no copy (Commons/Pictures.qml): files nova-theme
// made through nova-sandboxed and wrote whole in its thumbnails folder in
// <stateHome> (src/theme/src/picker.rs). A path is one exactly when it is
// `<stateHome>/nova/thumbnails/<16 hex digits>.jpg`, a background's tile
// `<16 hex digits>.tile.jpg` there, with nothing that climbs out of the
// folder. Any other path a request or a row names may be anything (a pipe,
// an SVG naming one), and is never decoded as a thumbnail.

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
