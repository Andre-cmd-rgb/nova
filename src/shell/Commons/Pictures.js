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
//                            image://qspixmap/), a data: URL
//   { kind: "file", path }   a file, loaded only from its copy
//   { kind: "icon", dirs, name }
//                            an icon an app keeps in folders of its own (a
//                            tray icon's IconThemePath): the theme's icon of
//                            that name, else the file's copy
//   { kind: "web", url }     a picture at an https address, where <options>
//                            is { web: true } (a player's cover): fetched
//                            into a copy, never loaded by Qt itself
//
// A file is one by its path or a file:// URL, or as Quickshell's icon
// provider (src/core/iconimageprovider.cpp) takes it: image://icon/<absolute
// path> is the file, and image://icon/<name>?path=<folder> is the theme's
// <name>, else <folder>/<name> (with any picture ending). The provider opens
// either on the shell's main thread: a pipe there stops the whole shell for
// good. So does a name that climbs out of the theme's folders
// (image://icon/../../<path>), which is why only a plain name is looked up.

// An icon's name as an icon theme names its icons: no folder, no scheme.
var PLAIN = /^[A-Za-z0-9_][A-Za-z0-9_.+-]*$/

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

function file(path) {
  return path.charAt(0) === "/" ? { kind: "file", path: path } : NONE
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
    var dirs = decoded(query.slice("path=".length)).split(":").filter(function (dir) { return dir.charAt(0) === "/" })
    return dirs.length > 0 ? { kind: "icon", dirs: dirs, name: name } : asIs(themed)
  }
  var fallback = query.indexOf("fallback=") === 0 ? query.slice("fallback=".length) : ""
  return asIs(isIconName(fallback) ? themed + "?fallback=" + fallback : themed)
}

function plan(source, options) {
  var text = String(source === undefined || source === null ? "" : source).trim()
  if (text === "") return NONE
  if (text.indexOf("https://") === 0) return options && options.web === true && WEB.test(text) ? { kind: "web", url: text } : NONE
  if (text.indexOf("image://icon/") === 0) return icon(text.slice("image://icon/".length))
  if (/^image:\/\/(qsimage|qspixmap)\//.test(text)) return asIs(text)
  if (/^data:image\//i.test(text)) return asIs(text)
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
  if (plan.kind === "web") return "web\n" + plan.url
  var where = plan.kind === "icon" ? plan.dirs.join(":") + "\n" + plan.name : plan.path
  return plan.kind + "\n" + where + "\n" + String(version === undefined || version === null ? "" : version)
}
