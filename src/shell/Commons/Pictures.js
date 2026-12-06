.pragma library

// What Pictures.qml does with a picture another program names, worked out
// apart from Qt so that the tests reach it. plan(source, options) is one of:
//
//   { kind: "none" }         nothing to load: the network (http, and https
//                            but where <options> says web), an image
//                            provider Quickshell does not hold pixels in,
//                            an icon's name with more than a name in it,
//                            nothing
//   { kind: "as-is", url }   loaded as it is: an icon theme's icon by a
//                            plain name, pixels Quickshell holds (a tray
//                            icon's or a menu entry's, image://qsimage/ and
//                            image://qspixmap/)
//   { kind: "file", path }   a file, loaded only from its copy
//   { kind: "icon", dirs, name }
//                            an icon an app keeps in folders of its own (a
//                            tray icon's IconThemePath): the theme's icon of
//                            that name, else the file's copy
//   { kind: "web", url }     a picture at an https address, where <options>
//                            is { web: true } (a player's cover): fetched
//                            into a copy, never loaded by Qt itself
//   { kind: "thumb", path, px }
//                            a file, where <options> is { thumb: <px> } (a
//                            picker's picture of a file in a folder the
//                            user looks through, or Quick Look's): loaded
//                            only from a copy, the file as it is when its
//                            header says it is 4 times <px> squared pixels
//                            at most, else drawn no larger than <px> a side
//                            (nova-picture-copy: vips in Nova's sandbox);
//                            a thumbnail is of a file alone, <px> rounded
//                            up, 1 to 4096
//
// With <options> { room: <px> } (the most pixels a side the caller shows it
// at: a tray icon's, a cover's), a file, an icon or a web plan has px too,
// rounded up, 1 to 4096 (none for any other): its copy is kept as it is
// when its header says it is twice the room a side at most, else drawn no
// larger than the room, as a thumbnail is.
//
// A data: URL is none: its picture may be an SVG that names a file, which
// Qt's SVG reader opens. So is a path over 4096 bytes (PATH_MAX, counted
// in UTF-8, as the command line has it), and an app's folders of icons
// past 16, or past that each: one too long for the copy's command line
// would fail the whole run (Pictures.qml also keeps a run's command line
// short, and has a job of a run that could not start try alone).
//
// A file is one by its path or a file:// URL, or as Quickshell's icon
// provider (src/core/iconimageprovider.cpp) takes it: image://icon/<absolute
// path> is the file, and image://icon/<name>?path=<folder> is the theme's
// <name>, else <folder>/<name> (with any picture ending). The provider opens
// either on the shell's main thread: a pipe there stops the whole shell for
// good. So does a name that climbs out of the theme's folders
// (image://icon/../../<path>), which is why only a plain name is looked up.

// An icon's name as an icon theme names its icons: no folder, no scheme.
var PLAIN = /^[A-Za-z0-9_][A-Za-z0-9_.+-]{0,254}$/

var NONE = { kind: "none" }

// An https address as it is fetched: no space or control character in it,
// and not past 2048 characters.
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

// PATH_MAX, in bytes as the command line takes them: a character past
// U+07FF is three.
var LONGEST = 4096

// <text>'s length in UTF-8, as the copy's command line has it.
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

// image://icon/<rest>, as Quickshell writes it (IconImageProvider::
// requestString): <name>, then ?path=<folders, : between> or
// ?fallback=<name>.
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

// The key a plan's copy is kept by: the same file asked for again, of the
// same <version>, finds the copy made; another version is copied anew (a
// player that writes each track's cover to one file). An address is one
// picture whatever the version: the next track's cover at the same address
// (an album's) is not fetched again.
function key(plan, version) {
  // A room's copy is kept apart from another room's and from the one with
  // none: its room ends the key.
  var room = plan.kind !== "thumb" && plan.px !== undefined ? "\nroom " + plan.px : ""
  if (plan.kind === "web") return "web\n" + plan.url + room
  var where = plan.kind === "icon" ? plan.dirs.join(":") + "\n" + plan.name
    : plan.kind === "thumb" ? plan.px + "\n" + plan.path : plan.path
  return plan.kind + "\n" + where + "\n" + String(version === undefined || version === null ? "" : version) + room
}
