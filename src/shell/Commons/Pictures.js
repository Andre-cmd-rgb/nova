.pragma library

// What Pictures.qml does with a picture another program names. plan(source,
// options) is one of:
//
//   { kind: "none" }              nothing to load
//   { kind: "as-is", url }        an icon theme's icon by a plain name, or
//                                 pixels Quickshell holds
//   { kind: "file", path }        a file, loaded only from its copy
//   { kind: "icon", dirs, name }  an icon an app keeps in folders of its own:
//                                 the theme's of that name, else a copy
//   { kind: "web", url }          an https address, with { web: true }
//   { kind: "thumb", path, px }   a file, with { thumb: <px> }
//
// With { room: <px> } a file, an icon and an address have px too.
//
// Quickshell's icon provider opens image://icon/<path>, <folder>/<name> of
// image://icon/<name>?path=<folder>, and a name that climbs out of the theme,
// on the shell's main thread: each is a file here. A data: URL is nothing, as
// its picture may be an SVG that names a file. Paths are at most PATH_MAX, and
// an app's folders 16, so that a run's command line always fits.

var PLAIN = /^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,254}$/

var NONE = { kind: "none" }

var WEB = /^https:\/\/[^\s\x00-\x1f\x7f]{1,2040}$/

function isIconName(name) {
  return PLAIN.test(String(name === undefined || name === null ? "" : name))
}

function decoded(text) {
  try {
    return decodeURIComponent(text)
  } catch (e) {
    return text
  }
}

function asIs(url) {
  return { kind: "as-is", url: url }
}

var LONGEST = 4096

// <text>'s length in UTF-8.
function bytes(text) {
  var n = 0
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i)
    if (c < 0x80) n += 1
    else if (c < 0x800) n += 2
    else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length) {
      n += 4
      i++
    } else n += 3
  }
  return n
}

function file(path) {
  return path.charAt(0) === "/" && bytes(path) <= LONGEST ? { kind: "file", path: path } : NONE
}

// image://icon/<name>, then ?path=<folders, : between> or ?fallback=<name>.
function icon(rest) {
  var mark = rest.indexOf("?")
  var name = mark < 0 ? rest : rest.slice(0, mark)
  var query = mark < 0 ? "" : rest.slice(mark + 1)
  if (name.charAt(0) === "/") return file(decoded(name))
  if (!isIconName(name)) return NONE
  var themed = "image://icon/" + name
  if (query.indexOf("path=") === 0) {
    var dirs = decoded(query.slice("path=".length)).split(":").filter(function (dir) {
      return dir.charAt(0) === "/" && bytes(dir) <= LONGEST
    }).slice(0, 16)
    return dirs.length > 0 ? { kind: "icon", dirs: dirs, name: name } : asIs(themed)
  }
  var fallback = query.indexOf("fallback=") === 0 ? query.slice("fallback=".length) : ""
  return asIs(isIconName(fallback) ? themed + "?fallback=" + fallback : themed)
}

// <size> as a room's pixels a side, rounded up: 1 to 4096, else 0.
function side(size) {
  var px = Math.ceil(Number(size))
  return px >= 1 && px <= 4096 ? px : 0
}

function plan(source, options) {
  if (options && options.thumb !== undefined) {
    var px = side(options.thumb)
    var made = plan(source)
    return made.kind === "file" && px > 0 ? { kind: "thumb", path: made.path, px: px } : NONE
  }
  if (options && options.room !== undefined) {
    var room = side(options.room)
    var found = plain(source, options)
    if (found.kind !== "file" && found.kind !== "icon" && found.kind !== "web") return found
    if (room === 0) return NONE
    found.px = room
    return found
  }
  return plain(source, options)
}

// The plan of <source> with no room.
function plain(source, options) {
  var text = String(source === undefined || source === null ? "" : source).trim()
  if (text === "") return NONE
  if (text.indexOf("https://") === 0) return options && options.web === true && WEB.test(text) ? { kind: "web", url: text } : NONE
  if (text.indexOf("image://icon/") === 0) return icon(text.slice("image://icon/".length))
  if (/^image:\/\/(qsimage|qspixmap)\//.test(text)) return asIs(text)
  if (/^file:\/\//i.test(text)) {
    var path = text.slice("file://".length).replace(/[?#].*$/, "")
    if (path.indexOf("localhost/") === 0) path = path.slice("localhost".length)
    return file(decoded(path))
  }
  return file(text)
}

// The key a plan's copy is kept by. An address is one picture whatever the
// version: the next track's cover is often the same one.
function key(plan, version) {
  var room = plan.kind !== "thumb" && plan.px !== undefined ? "\nroom " + plan.px : ""
  if (plan.kind === "web") return "web\n" + plan.url + room
  var where = plan.kind === "icon" ? plan.dirs.join(":") + "\n" + plan.name
    : plan.kind === "thumb" ? plan.px + "\n" + plan.path : plan.path
  return plan.kind + "\n" + where + "\n" + String(version === undefined || version === null ? "" : version) + room
}
