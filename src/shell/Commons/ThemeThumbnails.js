.pragma library

// nova-theme's own thumbnails, the one kind of picture file the shell decodes
// with no copy (Commons/Pictures.qml), as nova-theme made them in its sandbox:
// <stateHome>/nova/thumbnails/<16 hex digits>.jpg, or .tile.jpg for a tile; and
// those that came with Nova's own wallpapers, <share>/wallpapers/small/<name>.jpg,
// where <share> is NOVA_PATH, root's. Any other path may be anything.

function inside(path, root, folder, name) {
  const text = String(path || ""), whole = String(root || "") + folder
  return String(root || "").charAt(0) === "/" && text.startsWith(whole) && name.test(text.slice(whole.length))
}

// A picker's thumbnail, 1536x864.
function isThumbnail(path, stateHome, share) {
  return inside(path, stateHome, "/nova/thumbnails/", /^[0-9a-f]{16}\.jpg$/)
    || inside(path, share, "/wallpapers/small/", /^[a-z0-9+-]+\.jpg$/)
}

// A background's tile in Settings › Appearance, 640x360.
function isTile(path, stateHome, share) {
  return inside(path, stateHome, "/nova/thumbnails/", /^[0-9a-f]{16}\.tile\.jpg$/)
    || inside(path, share, "/wallpapers/small/", /^[a-z0-9+-]+\.tile\.jpg$/)
}
