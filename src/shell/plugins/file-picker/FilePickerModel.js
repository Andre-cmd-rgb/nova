.pragma library
.import "../../Commons/ClockFormat.js" as ClockFormat

// The rules of Nova's file picker, apart from its window so that a test can
// ask them: the request nova-sessiond sends, the answer the window gives,
// paths and their addresses, what a name may be, and how a file is shown.
// Picker.qml is the window, FilePicker.qml the service that listens.

var MODES = ["open", "save", "folder", "save-files"]
// The most filters, choices, places and options a pick shows, and the most
// names a save-files pick saves, every one of which the window lists:
// nova-sessiond refuses a SaveFiles with more (filechooser.rs's SAVED).
var LIMIT = 64
// The most characters of an app's words the window shows: a title, a
// button's words, a filter's or a choice's name, as nova-sessiond caps them
// (filechooser.rs's STRING) before they come; a 32 MiB title held the
// shell up for 14 s. An id longer is passed over (a glob, plainGlob).
var CAP = 256

// ---------------------------------------------------------------- the words

var TITLES = { "open": "Open", "save": "Save", "folder": "Choose a Folder", "save-files": "Save Files" }
var ACCEPTS = { "open": "Open", "save": "Save", "folder": "Choose", "save-files": "Save" }

function title(request) {
  return request.title !== "" ? request.title : TITLES[request.mode]
}

function acceptWords(request) {
  return request.accept !== "" ? request.accept : ACCEPTS[request.mode]
}

// "Saves 2 files: a.txt, b.txt"
function savesLine(files) {
  var n = files.length
  return "Saves " + n + (n === 1 ? " file" : " files") + (n > 0 ? ": " + files.join(", ") : "")
}

// Where a save goes, its whole path: an app chooses the folder the window
// starts in, so it is said in full, a hidden folder among its parts plain
// to see, as the trail above the list leaves out the middle of a long one.
function savesIn(folder) {
  return "Saves in " + folder
}

// ---------------------------------------------------------------- the request

function text(value) {
  return typeof value === "string" ? capped(value) : ""
}

// At most CAP characters, the last an ellipsis where there were more.
function capped(text) {
  return text.length > CAP ? text.slice(0, CAP - 1) + "…" : text
}

// An id as the window takes it: a string short enough to give back as it
// is.
function short(value) {
  return typeof value === "string" && value !== "" && value.length <= CAP
}

// The most wildcards (* and ?) a glob may have, and the most characters, as
// nova-sessiond holds an app's globs to them (filechooser.rs's
// GLOB_WILDCARDS and GLOB_LENGTH), with at most one "*" before its last
// character: the list matches every glob against every file's name
// (globTest), and each "*" with more after it can multiply what a match
// costs on a long name (512 globs like "*a*a*abbb" held the shell 22 s on
// 4 names made for them).
var GLOB_WILDCARDS = 3
var GLOB_LENGTH = 32

// The most globs the window takes, every filter's together, and one
// filter's, as nova-sessiond sends them (filechooser.rs's GLOBS and
// GLOBS_PER_FILTER, a MIME type's own globs first): the globs past a
// filter's cap are not kept, and the filters past the whole cap not shown.
var GLOBS = 4096
var GLOBS_PER_FILTER = 512
// The most globs one filter keeps that the list cannot look up (lookedUp),
// the first ones, as nova-sessiond holds them (filechooser.rs's
// SLOW_GLOBS_PER_FILTER): each is matched along every name, and 512 like
// "a*<29 letters>*" cost a name of 255 characters 56 ms, which held the
// shell 1.8 s at a time (recheck193). The shared MIME database has one
// ("*.so.[0-9]*").
var SLOW_GLOBS_PER_FILTER = 8

// The characters of <text> as their code points, a pair of UTF-16 halves
// one, as Rust counts a string's characters.
function codePoints(text) {
  var out = []
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i)
    var d = i + 1 < text.length ? text.charCodeAt(i + 1) : 0
    if (c >= 0xd800 && c <= 0xdbff && d >= 0xdc00 && d <= 0xdfff) {
      out.push(0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00))
      i++
    } else {
      out.push(c)
    }
  }
  return out
}

// A glob the window takes: not empty, no "/", and within those.
function plainGlob(glob) {
  if (typeof glob !== "string" || glob === "" || glob.indexOf("/") >= 0) return false
  var codes = codePoints(glob)
  var wild = codes.filter(function (c) { return c === 0x2a || c === 0x3f }).length
  var innerStars = codes.slice(0, -1).filter(function (c) { return c === 0x2a }).length
  return codes.length <= GLOB_LENGTH && wild <= GLOB_WILDCARDS && innerStars <= 1
}

// Whether the list looks <glob> up rather than matching it along a name
// (globTest): "*", a name, or a "*" and an end, or a start and a "*", with
// no "?".
function lookedUp(glob) {
  if (glob.indexOf("?") >= 0) return false
  var star = glob.indexOf("*")
  return star < 0 || (glob.indexOf("*", star + 1) < 0 && (star === 0 || star === glob.length - 1))
}

function absolute(path) {
  return typeof path === "string" && path.charAt(0) === "/" && path.indexOf("\0") < 0
}

// A path the window takes as nova-sessiond sends it: absolute, and with no
// ".." among its parts. The window resolves ".." by the letters and the
// system through a link, each to a folder of its own: /a/L/../../x is /x to
// the one and a folder of the app's to the other. nova-sessiond sends the
// real path of each, with no link and no ".." left (R130-A).
function plainPath(path) {
  return absolute(path) && path.split("/").indexOf("..") < 0
}

// The characters shown as nothing, or that change how the text by them is
// shown, from and to: Unicode's default ignorables but for Persian's and
// emoji's joiners (U+200C, U+200D) and the selector of an emoji's picture
// (U+FE0F), and its other format characters (the signs drawn over the
// digits after them, an interlinear note's marks, the Egyptian
// hieroglyphs' controls and blanks); among them the marks that set the
// direction of what follows, the spaces of no width, the soft hyphen and
// the invisible tags. nova-sessiond's table, kind.rs's INVISIBLE (the one
// nova-theme and the portal's card use too), is the same, which a test of
// filechooser.rs's checks.
var INVISIBLE = [
  [0x00AD, 0x00AD],
  [0x034F, 0x034F],
  [0x0600, 0x0605],
  [0x061C, 0x061C],
  [0x06DD, 0x06DD],
  [0x070F, 0x070F],
  [0x0890, 0x0891],
  [0x08E2, 0x08E2],
  [0x115F, 0x1160],
  [0x17B4, 0x17B5],
  [0x180B, 0x180F],
  [0x200B, 0x200B],
  [0x200E, 0x200F],
  [0x202A, 0x202E],
  [0x2060, 0x206F],
  [0x3164, 0x3164],
  [0xFE00, 0xFE0E],
  [0xFEFF, 0xFEFF],
  [0xFFA0, 0xFFA0],
  [0xFFF0, 0xFFFB],
  [0x110BD, 0x110BD],
  [0x110CD, 0x110CD],
  [0x13430, 0x13455],
  [0x1BCA0, 0x1BCA3],
  [0x1D173, 0x1D17A],
  [0xE0000, 0xE0FFF]
]

// Whether <name> has a character that is a control code, a line break or a
// space other than the space, or shown as nothing (INVISIBLE): what the
// window could not show as it is.
function unseen(name) {
  return codePoints(name).some(unseenCode)
}

// Whether the character <code> is one unseen() refuses.
function unseenCode(code) {
  return code < 0x20 || (code >= 0x7f && code <= 0x9f) || SPACES.indexOf(code) >= 0
    || INVISIBLE.some(function (r) { return code >= r[0] && code <= r[1] })
}

// <text> as one plain line of at most <max> characters: each run of what
// unseen() refuses (a line break, a mark shown as nothing) one space, and
// the middle of a longer one an ellipsis. A name an app made is shown so,
// that no line break of its pushes the rest out of sight.
function oneLine(text, max) {
  var parts = []
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i)
    var d = i + 1 < text.length ? text.charCodeAt(i + 1) : 0
    var ch = text.charAt(i)
    var code = c
    if (c >= 0xd800 && c <= 0xdbff && d >= 0xdc00 && d <= 0xdfff) {
      ch = text.substr(i, 2)
      code = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00)
      i++
    }
    if (code === 0x20 || unseenCode(code)) {
      if (parts.length > 0 && parts[parts.length - 1] !== " ") parts.push(" ")
    } else {
      parts.push(ch)
    }
  }
  if (parts.length > 0 && parts[parts.length - 1] === " ") parts.pop()
  if (parts.length > max) {
    var head = Math.ceil((max - 1) / 2)
    parts = parts.slice(0, head).concat(["…"], parts.slice(parts.length - (max - 1 - head)))
  }
  return parts.join("")
}

// Unicode's spaces and line breaks but the space and the control codes, as
// Rust's char::is_whitespace has them.
var SPACES = [0xa0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200a,
  0x2028, 0x2029, 0x202f, 0x205f, 0x3000]

// A plain file's name, as nova-sessiond holds an app's names to it
// (filechooser.rs's name_problem()): not empty, no dot-file's (.gitconfig),
// no "/", no longer than a file's 255 bytes, no character the window could
// not show as it is (unseen), no run of three spaces that could push its
// end out of sight, no space first or last nor dot last, Braille's blank
// (U+2800) counted as a space, and none Windows keeps for a device (CON,
// nul.txt), which a FAT drive refuses.
function plainName(name) {
  if (typeof name !== "string") return false
  var spaced = name.replace(/\u2800/g, " ")
  return name !== "" && name.charAt(0) !== "." && name.indexOf("/") < 0
    && utf8Length(name) <= 255 && !unseen(name) && spaced.indexOf("   ") < 0
    && !/^ | $/.test(spaced) && !/\.$/.test(name) && !windowsDevice(name)
}

// The bytes <text> takes in UTF-8, as the system counts a name.
function utf8Length(text) {
  return codePoints(text).reduce(function (n, code) {
    return n + (code < 0x80 ? 1 : code < 0x800 ? 2 : code < 0x10000 ? 3 : 4)
  }, 0)
}

// Whether <name>, up to its first dot and but for the spaces before it
// (Windows reads "con .txt" as CON), is one Windows keeps for a device, in
// any case: CON, PRN, AUX, NUL, CONIN$, CONOUT$, and COM and LPT each with
// a digit or a superscript 1, 2 or 3 (COM0, COM¹), as filechooser.rs's
// windows_device().
function windowsDevice(name) {
  return /^(con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])$/i.test(name.split(".")[0].replace(/ +$/, ""))
}

function list(value) {
  return Array.isArray(value) ? value.slice(0, LIMIT) : []
}

// A save-files pick's names, every one: null for more than LIMIT, or for
// one that is no plain file's name (plainName), as nova-sessiond refuses
// them: a name the window did not list would be granted all the same.
function savedNames(value) {
  if (value === undefined) return []
  if (!Array.isArray(value) || value.length > LIMIT) return null
  return value.every(plainName) ? value.slice() : null
}

// The first line of a pick as the window uses it, or null for a line that
// is not one: not JSON, not a pick, a mode it does not know, a folder that
// is not a plain path, or names to save it would not list. A save's name
// that is no plain file's is none, and a path to select or a place that is
// no plain path is passed over.
function parse(line) {
  var said
  try {
    said = JSON.parse(line)
  } catch (e) {
    return null
  }
  if (said === null || typeof said !== "object" || said.type !== "pick") return null
  if (MODES.indexOf(said.mode) < 0 || !plainPath(said.folder)) return null

  var filters = []
  var globCount = 0
  list(said.filters).forEach(function (f) {
    if (f === null || typeof f !== "object" || typeof f.name !== "string") return
    var given = Array.isArray(f.globs) ? f.globs.slice(0, GLOBS) : []
    var slow = 0
    var globs = given.filter(function (g) {
      return plainGlob(g) && (lookedUp(g) || ++slow <= SLOW_GLOBS_PER_FILTER)
    }).slice(0, GLOBS_PER_FILTER)
    globCount += globs.length
    if (globCount <= GLOBS) filters.push({ name: capped(f.name), globs: globs })
  })

  var choices = []
  list(said.choices).forEach(function (c) {
    if (c === null || typeof c !== "object" || !short(c.id)) return
    var options = []
    list(c.options).forEach(function (o) {
      if (o !== null && typeof o === "object" && short(o.id)) options.push({ id: o.id, label: text(o.label) || o.id })
    })
    var value = text(c.value)
    if (options.length === 0) value = value === "true" ? "true" : "false"
    else if (!options.some(function (o) { return o.id === value })) value = options[0].id
    choices.push({ id: c.id, label: text(c.label) || c.id, options: options, value: value })
  })

  var places = []
  list(said.places).forEach(function (p) {
    if (p === null || typeof p !== "object" || !plainPath(p.path)) return
    places.push({ label: text(p.label) || baseName(p.path) || "/", path: normalize(p.path), glyph: text(p.glyph) })
  })

  var files = said.mode === "save-files" ? savedNames(said.files) : []
  if (files === null) return null
  var filter = Number.isInteger(said.filter) && said.filter >= 0 && said.filter < filters.length ? said.filter : 0

  return {
    mode: said.mode,
    multiple: said.multiple === true && (said.mode === "open" || said.mode === "folder"),
    title: text(said.title),
    app: text(said.app),
    accept: text(said.accept),
    folder: normalize(said.folder),
    name: said.mode === "save" && plainName(said.name) ? said.name : "",
    select: plainPath(said.select) && plainName(baseName(said.select)) ? normalize(said.select) : "",
    files: files,
    filters: filters,
    filter: filter,
    choices: choices,
    places: places,
    hidden: said.hidden === true
  }
}

function answerLine(paths, filter, choices, hidden) {
  return JSON.stringify({ type: "answer", paths: paths, filter: filter, choices: choices, hidden: hidden === true }) + "\n"
}

function cancelLine() {
  return JSON.stringify({ type: "cancel" }) + "\n"
}

// The choices as the answer has them: every id with its value.
function choiceValues(choices, values) {
  var all = {}
  choices.forEach(function (c) { all[c.id] = values.hasOwnProperty(c.id) ? values[c.id] : c.value })
  return all
}

// What the answer's `paths` hold: <selected> are the paths chosen in the
// list (files and folders), <dirs> the ones of them that are folders.
function answerPaths(request, folder, name, selected, dirs) {
  var isDir = function (p) { return dirs.indexOf(p) >= 0 }
  if (request.mode === "open") return selected.filter(function (p) { return !isDir(p) })
  if (request.mode === "save") return [join(folder, name)]
  var chosen = selected.filter(isDir)
  if (request.mode === "save-files") return [chosen.length > 0 ? chosen[0] : folder]
  return chosen.length > 0 ? chosen : [folder]
}

// ---------------------------------------------------------------- links

// A command for sh -c, with home and then the paths of an answer as its
// arguments, that says, each ended by NUL: the real path of home and of
// each path, in that order; then "links", and for each link on the way to
// one of the paths the link, the real path of the folder it is in, and its
// own. One program started for the paths, and one more for each link.
var REAL_PATHS = "set -f; realpath -m -z -- \"$@\" || exit 1; shift; printf 'links\\0'; "
  + "for p in \"$@\"; do q=; IFS=/; for part in ${p#/}; do q=$q/$part; "
  + "if [ -L \"$q\" ]; then printf '%s\\0' \"$q\"; realpath -m -z -- \"${q%/*}/\" \"$q\" || exit 1; fi; done; unset IFS; done"

// What REAL_PATHS said of home and <paths>: { home: its real path, paths:
// { shown: real }, links: [path], leads: { link: { folder, to } } }, each
// link's folder's real path and its own; null where it did not say it
// all, so that the paths are answered as they are and nova-sessiond
// decides.
function realPaths(output, paths) {
  var f = String(output).split("\0")
  var at = f.indexOf("links")
  if (at !== paths.length + 1) return null
  var out = { home: f[0], paths: {}, links: [], leads: {} }
  paths.forEach(function (p, i) { out.paths[p] = f[i + 1] })
  var said = f.slice(at + 1)
  if (said[said.length - 1] === "") said.pop()
  if (said.length % 3 !== 0) return null
  for (var i = 0; i < said.length; i += 3) {
    var link = said[i]
    if (link.charAt(0) !== "/" || out.links.indexOf(link) >= 0) continue
    out.links.push(link)
    out.leads[link] = { folder: said[i + 1], to: said[i + 2] }
  }
  return out
}

// Whether the path <real> is <folder> or in it.
function inside(real, folder) {
  return folder === "/" || real === folder || real.indexOf(folder + "/") === 0
}

// Whether a link on <shown>'s way leads out of the folder it is in, as
// REAL_PATHS <found> it: ~/Downloads/Exports to ~/Documents does, a link
// to a folder beside it in ~/Downloads does not. An app may have made the
// link where it can write, so that what is granted is not where the window
// seemed to be. A link that is one of <places>, the sidebar's (~/Downloads
// itself a link to another drive), is the user's: an app able to make it
// could write home itself.
function leadsOut(shown, found, places) {
  return found.links.some(function (l) {
    var lead = found.leads ? found.leads[l] : undefined
    if (shown !== l && shown.indexOf(l + "/") !== 0) return false
    if (Array.isArray(places) && places.indexOf(l) >= 0) return false
    return !lead || !inside(lead.to, lead.folder)
  })
}

// The hidden folders on a path, each by its place: the path to it, up to
// a part that begins with a dot; from home on where it is in home (as home
// is written or as its real path), as "~/…", as filechooser.rs's
// Bounds::hidden_places. A place, not a name: ~/Downloads/.ssh, a link to
// ~/.ssh, is not ~/.ssh (recheck181).
function hiddenPlaces(path, home, realHome) {
  var at = ""
  var rest = path
  ;[home, realHome].some(function (h) {
    if (!h || h === "/" || (path !== h && path.indexOf(h + "/") !== 0)) return false
    at = "~"
    rest = path.slice(h.length)
    return true
  })
  var places = []
  split(rest).forEach(function (part) {
    at += "/" + part
    if (part.charAt(0) === ".") places.push(at)
  })
  return places
}

// Whether <path> is home or a folder above it (/, /home), as home is
// written or as its real path.
function holdsHome(path, home, realHome) {
  return [home, realHome].some(function (h) {
    return !!h && (path === "/" || h === path || h.indexOf(path + "/") === 0)
  })
}

// Whether <real>, what the path <shown> really is, is in a hidden folder
// <shown> does not pass through (by its place, hiddenPlaces), or is home
// or a folder above it, which <shown>
// is not (a link ~/Downloads/Photos to home, whose folder pick would grant
// all of it): nova-sessiond refuses such an answer, as an app could have
// made the link (Bounds::unshown). It refuses too, and the window does not
// ask about, a link into the runtime folder, to a folder above it, or into
// /proc, /sys or /dev.
function unshown(real, shown, home, realHome) {
  var seen = hiddenPlaces(shown, home, realHome)
  return hiddenPlaces(real, home, realHome).some(function (place) { return seen.indexOf(place) < 0 })
    || (holdsHome(real, home, realHome) && !holdsHome(shown, home, realHome))
}

// A path in home as "~/…".
function tilde(path, home) {
  if (!home || home === "/" || (path !== home && path.indexOf(home + "/") !== 0)) return path
  return "~" + path.slice(home.length)
}

// The link <shown> goes through to <real>, its real path, and where that
// link leads, as <real> itself says: the deepest of <links> on <shown>'s
// way whose rest of <shown> <real> ends with, { link, target }; null for
// none. Where it leads is <real> without that rest, so that what the
// question shows is what is granted, not what another look at the link
// found (it may have been swapped in between).
function linkOf(shown, real, links) {
  var best = null
  links.forEach(function (l) {
    if (shown !== l && shown.indexOf(l + "/") !== 0) return
    var rest = shown.slice(l.length)
    if (rest !== "" && real.slice(-rest.length) !== rest) return
    var target = real.slice(0, real.length - rest.length) || "/"
    if (!best || l.length > best.link.length) best = { link: l, target: target }
  })
  return best
}

// What to do with an answer of <paths>, given what REAL_PATHS <found> and
// the paths of the sidebar's <places>:
//   { answer: paths }                 answer, none leads where it does not
//                                     show, nor through a link out of the
//                                     folder it is in (or nothing is
//                                     known: nova-sessiond decides)
//   { question, yes, paths }          ask first: the paths go through one
//                                     link into a hidden folder (~/Notes
//                                     to ~/.local/share/notes) or to home
//                                     or above (unshown()), which
//                                     nova-sessiond refuses, an app could
//                                     have made it; or through one that
//                                     leads out of its folder and is no
//                                     place (leadsOut(): ~/Downloads/Exports
//                                     to ~/Documents);
//                                     on yes answer <paths>, those as
//                                     their real paths, which it grants,
//                                     the window having shown them
//   { refused }                       say <refused> and answer nothing: they
//                                     go through more than one such link,
//                                     or one not found again
// The question names the link and where it leads as one plain line each,
// so that no name an app made pushes the rest out of sight.
function linkCheck(paths, found, home, mode, places) {
  if (found === null) return { answer: paths }
  var realHome = found.home
  var asked = {}
  var through = []
  paths.forEach(function (p) {
    var real = found.paths[p]
    if (typeof real !== "string" || real.charAt(0) !== "/") return
    if (!unshown(real, p, home, realHome) && !leadsOut(p, found, places)) return
    asked[p] = real
    through.push(linkOf(p, real, found.links))
  })
  if (through.length === 0) return { answer: paths }
  var one = through[0]
  if (through.some(function (l) { return l === null })) return { refused: "Where a link chosen leads has changed. Choose it again." }
  if (through.some(function (l) { return l.link !== one.link || l.target !== one.target }))
    return { refused: "More than one link that leads elsewhere is chosen. Choose through one at a time." }
  var saving = mode === "save" || mode === "save-files"
  return {
    question: "“" + oneLine(baseName(one.link), 48) + "” is a link to " + oneLine(tilde(one.target, realHome || home), 96) + ". "
      + (saving ? "Save there?" : mode === "open" ? "Open it?" : "Choose it?"),
    yes: saving ? "Save There" : mode === "open" ? "Open" : "Choose",
    paths: paths.map(function (p) { return asked.hasOwnProperty(p) ? asked[p] : p })
  }
}

// ---------------------------------------------------------------- paths

// A path with no empty, "." or ".." parts and no trailing slash.
function normalize(path) {
  var out = []
  String(path).split("/").forEach(function (part) {
    if (part === "" || part === ".") return
    if (part === "..") out.pop()
    else out.push(part)
  })
  return "/" + out.join("/")
}

function split(path) {
  return normalize(path).split("/").filter(function (p) { return p !== "" })
}

function join(folder, name) {
  return folder === "/" ? "/" + name : folder + "/" + name
}

function parent(path) {
  var parts = split(path)
  parts.pop()
  return "/" + parts.join("/")
}

function baseName(path) {
  var parts = split(path)
  return parts.length > 0 ? parts[parts.length - 1] : ""
}

// The parts of a path to click: the root, then each folder down to the last.
function breadcrumbs(path, home) {
  var parts = split(path)
  var crumbs = [{ label: "/", path: "/" }]
  var at = ""
  parts.forEach(function (part) {
    at += "/" + part
    crumbs.push({ label: part, path: at })
  })
  if (home && home !== "/" && (path === home || path.indexOf(home + "/") === 0)) {
    var skip = split(home).length
    crumbs = crumbs.slice(skip)
    crumbs[0] = { label: "Home", path: home }
  }
  return crumbs
}

// A long trail with its middle gone: the first part, an ellipsis that goes
// to the last part it hides, and the last <tail> parts.
function collapse(crumbs, most, tail) {
  if (crumbs.length <= most) return crumbs
  var keep = crumbs.length - tail
  return [crumbs[0], { label: "…", path: crumbs[keep - 1].path }].concat(crumbs.slice(keep))
}

// The address of a path, each part percent-encoded so that "#", "?" and "%"
// in a name stay in it.
function fileUrl(path) {
  var parts = split(path)
  return parts.length === 0 ? "file:///" : "file://" + parts.map(function (part) { return "/" + encodeURIComponent(part) }).join("")
}

// What the location field's words mean: "~" is home, a relative path starts
// in the folder shown.
function resolveLocation(typed, home, folder) {
  var t = String(typed).trim()
  if (t === "~") return normalize(home)
  if (t.indexOf("~/") === 0) return normalize(home + "/" + t.slice(2))
  if (t.charAt(0) === "/") return normalize(t)
  return t === "" ? folder : normalize(folder + "/" + t)
}

// The place that holds <path>, the longest of them; -1 for none.
function placeFor(places, path) {
  var best = -1
  var length = -1
  places.forEach(function (p, i) {
    var inside = p.path === "/" || path === p.path || path.indexOf(p.path + "/") === 0
    if (inside && p.path.length > length) {
      best = i
      length = p.path.length
    }
  })
  return best
}

// ---------------------------------------------------------------- history

function history(path) {
  return { stack: [path], at: 0 }
}

function visit(h, path) {
  if (h.stack[h.at] === path) return h
  return { stack: h.stack.slice(0, h.at + 1).concat([path]), at: h.at + 1 }
}

function canBack(h) { return h.at > 0 }
function canForward(h) { return h.at < h.stack.length - 1 }
function stepped(h, by) {
  var at = Math.max(0, Math.min(h.stack.length - 1, h.at + by))
  return { stack: h.stack, at: at }
}

// ---------------------------------------------------------------- names

// Why a name to save under will not do: "" when it will.
function nameProblem(name) {
  if (name === "") return "empty"
  if (name.indexOf("/") >= 0) return "slash"
  if (name === "." || name === "..") return "dots"
  if (name.indexOf("\0") >= 0) return "null"
  return ""
}

function nameMessage(problem) {
  switch (problem) {
  case "slash": return "A name can’t contain “/”."
  case "dots": return "“.” and “..” are not names a file can have."
  case "null": return "A name can’t contain that character."
  default: return "Type a name first."
  }
}

function overwriteQuestion(name, folder) {
  return "“" + name + "” already exists in “" + (baseName(folder) || "/") + "”. Replace it?"
}

// How much of a name is its stem, for selecting it without its extension.
function stemLength(name) {
  var dot = name.lastIndexOf(".")
  return dot > 0 ? dot : name.length
}

// A glob as a test of a name, case-insensitive: * any run, ? any one
// character, the rest as it is. One walk along the two, going back only to
// the last * seen, so that what it costs grows with their lengths and never
// with the ways the wildcards could split the name, as a regular
// expression's did ("*?" seven times took half a second on one name).
function globMatches(glob, name) {
  var g = codePoints(String(glob).toLowerCase())
  var n = codePoints(String(name).toLowerCase())
  var gi = 0, ni = 0, star = -1, mark = 0
  while (ni < n.length) {
    if (gi < g.length && g[gi] === 0x2a) {
      star = gi++
      mark = ni
    } else if (gi < g.length && (g[gi] === 0x3f || g[gi] === n[ni])) {
      gi++
      ni++
    } else if (star >= 0) {
      gi = star + 1
      ni = ++mark
    } else {
      return false
    }
  }
  while (gi < g.length && g[gi] === 0x2a) gi++
  return gi === g.length
}

// The extension a glob such as "*.png" names, or "" for any other glob.
function simpleExtension(glob) {
  var m = /^\*\.([A-Za-z0-9_+-]+)$/.exec(glob)
  return m ? m[1] : ""
}

// The name with the extension of the filter chosen now, when the old one's
// globs matched it and the new filter's first glob is a plain "*.ext".
function swapExtension(name, oldGlobs, newGlobs) {
  if (name === "" || newGlobs.length === 0) return name
  var ext = simpleExtension(newGlobs[0])
  if (ext === "") return name
  var dot = name.lastIndexOf(".")
  if (dot <= 0) return name
  if (!oldGlobs.some(function (g) { return globMatches(g, name) })) return name
  if (name.slice(dot + 1) === ext) return name
  return name.slice(0, dot + 1) + ext
}

// A name not taken: "New Folder", then "New Folder 2", "New Folder 3".
function freeName(base, taken) {
  if (!taken(base)) return base
  for (var n = 2; n < 10000; n++)
    if (!taken(base + " " + n)) return base + " " + n
  return base
}

// ---------------------------------------------------------------- reading a folder

// The most entries of one folder the window reads: one with more is read
// as far as this, in the order the system gives them (FolderList.qml's
// cut).
var MOST = 50000

// The folder's stamp, for sh: its device, inode and times of change, which
// a file made, removed or renamed in it changes; LIST and WATCH take
// "none" for a folder that is not there. A command alone in its $( ), so
// that sh runs it without a shell of its own in between, it ends with the
// shell that waits for it (setpriv's parent-death signal): a folder whose
// mount did not answer kept a stat and a shell waiting for each command of
// a window closed on it (recheck193). Hence `|| now=none` outside, and the
// commands' errors sent away once (`exec 2>/dev/null`), not by the stat.
var STAMP = "setpriv --pdeathsig KILL -- stat -L --printf '%d %i %.9Y %.9Z' -- \"$2\""

// A command for sh -c that lists a folder for FolderList.qml, run as
//   sh -c LIST nova-folder-list <read> <folder> <hidden> <keys> <most>
// with <read> the read's number, <hidden> 1 to list the names that begin
// with a dot, <keys> sortKeys()' and <most> the most entries to read. It
// says, each ended by NUL, "<read> <stamp>" as it begins (STAMP), then
// each folder and plain file in the folder, a link followed (one to
// nothing, a pipe or a device is left out), as
//   <0 for a folder, else 1>/<1 for a link, else 0>/<size>/<time>/<name>
// in order, the name last as the only part that may hold anything but a
// "/". Each command of it ends with the shell that runs it, killed or not
// (setpriv's parent-death signal), so that a read the window is done with
// stops at once.
var LIST = "set -f; exec 2>/dev/null; now=$(" + STAMP + ") || now=none; printf '%s %s\\0' \"$1\" \"$now\"; "
  + "seen=; [ \"$3\" = 1 ] || seen='! -name .*'; "
  + "setpriv --pdeathsig KILL -- find -L \"$2\" -mindepth 1 -maxdepth 1 $seen \\( -type d -o -type f \\) "
  + "\\( -type d -printf 0 -o -printf 1 \\) \\( -xtype l -printf /1 -o -printf /0 \\) -printf '/%s/%T@/%f\\0' "
  + "| setpriv --pdeathsig KILL -- head -z -n \"$5\" | LC_ALL=C setpriv --pdeathsig KILL -- sort -z -t/ $4"

// A command for sh -c that watches a folder for FolderList.qml, run as
//   sh -c WATCH nova-folder-watch <watch> <folder>
// It says "<watch> <stamp>" on a line at once, and again whenever the
// stamp has changed, looking once a second.
var WATCH = "exec 2>/dev/null; last=; while :; do now=$(" + STAMP + ") || now=none; "
  + "[ \"$now\" = \"$last\" ] || printf '%s %s\\n' \"$1\" \"$now\" || exit; last=$now; "
  + "setpriv --pdeathsig KILL -- sleep 1; done"

// The list's orders, as Qt's FolderListModel numbered them.
var BY_NAME = 1
var BY_TIME = 2
var BY_SIZE = 3

// sort(1)'s keys for LIST's lines, the folders first either way: by name,
// case aside; by time, newest first, or by size, largest first, then by
// name; and reversed but for the folders coming first.
function sortKeys(order, reversed) {
  var name = reversed ? "-k5,5fr" : "-k5,5f"
  if (order === BY_TIME) return "-k1,1 " + (reversed ? "-k4,4n " : "-k4,4nr ") + name
  if (order === BY_SIZE) return "-k1,1 " + (reversed ? "-k3,3n " : "-k3,3nr ") + name
  return "-k1,1 " + name
}

// A line of LIST's as a row of the window's list of <folder>: fileName,
// filePath, fileIsDir, fileIsLink, fileSize, fileModified (milliseconds
// since 1970) and fileSuffix; null for a line that is not one.
function entry(line, folder) {
  if (line.charAt(1) !== "/" || line.charAt(3) !== "/") return null
  var size = line.indexOf("/", 4)
  var time = size < 0 ? -1 : line.indexOf("/", size + 1)
  if (time < 0 || time === line.length - 1) return null
  var name = line.slice(time + 1)
  var dot = name.lastIndexOf(".")
  return {
    fileName: name,
    filePath: join(folder, name),
    fileIsDir: line.charAt(0) === "0",
    fileIsLink: line.charAt(2) === "1",
    fileSize: Number(line.slice(4, size)) || 0,
    fileModified: Math.round(Number(line.slice(size + 1, time)) * 1000) || 0,
    fileSuffix: dot >= 0 ? name.slice(dot + 1) : ""
  }
}

// A test of a file's name against <globs>, as the list filters a folder:
// true for every name where there are none, or "*" is one. The globs are
// taken apart once. A name, or a "*" and an end, or a start and a "*"
// ("Makefile", "*.png", "IMG*"), with no "?" (lookedUp), is looked up, a
// lookup a length, so that 512 of them cost a name a few lookups; any other
// is matched in as many steps as it has characters, but for one with a "*"
// inside and one at its end ("a*b*"), which looks for its middle along the
// name (a filter keeps few such, SLOW_GLOBS_PER_FILTER). What globMatches()
// says, every way. The tables are plain objects, each key after a ":" so
// that none is "__proto__": Qt's JavaScript looks a Map's or a Set's keys
// up one by one (tools/lint-patterns' keyed).
function globTest(globs) {
  var names = Object.create(null), ends = Object.create(null), starts = Object.create(null)
  var endLengths = [], startLengths = [], others = []
  var every = !Array.isArray(globs) || globs.length === 0
  var add = function (table, lengths, part) {
    if (lengths.indexOf(part.length) < 0) lengths.push(part.length)
    table[":" + part] = true
  }
  ;(Array.isArray(globs) ? globs : []).forEach(function (glob) {
    var g = String(glob).toLowerCase()
    var star = g.indexOf("*")
    if (g === "*") every = true
    else if (!lookedUp(g)) others.push(globParts(g))
    else if (star < 0) names[":" + g] = true
    else if (star === 0) add(ends, endLengths, g.slice(1))
    else add(starts, startLengths, g.slice(0, -1))
  })
  return function (name) {
    if (every) return true
    var n = String(name).toLowerCase()
    if (names[":" + n] === true) return true
    var i, length
    for (i = 0; i < endLengths.length; i++) {
      length = endLengths[i]
      if (n.length >= length && ends[":" + n.slice(n.length - length)] === true) return true
    }
    for (i = 0; i < startLengths.length; i++) {
      length = startLengths[i]
      if (n.length >= length && starts[":" + n.slice(0, length)] === true) return true
    }
    if (others.length === 0) return false
    var codes = codePoints(n)
    for (i = 0; i < others.length; i++) if (partsMatch(others[i], codes, n)) return true
    return false
  }
}

// A lowercase glob taken apart for globTest: what comes before its "*"
// that is not its last character (head) and after (tail, null for none),
// as code points, 0x3f any one, and whether it ends in a "*". A glob with
// two such stars, which no app's glob has (plainGlob), is kept whole.
function globParts(glob) {
  var c = codePoints(glob)
  var trailing = c.length > 0 && c[c.length - 1] === 0x2a
  var body = trailing ? c.slice(0, -1) : c
  var star = body.indexOf(0x2a)
  if (star >= 0 && body.indexOf(0x2a, star + 1) >= 0) return { glob: glob }
  return { head: star < 0 ? body : body.slice(0, star), tail: star < 0 ? null : body.slice(star + 1), trailing: trailing }
}

function partsMatch(parts, codes, name) {
  if (parts.glob !== undefined) return globMatches(parts.glob, name)
  var head = parts.head.length
  if (!partAt(parts.head, codes, 0)) return false
  if (parts.tail === null) return parts.trailing || codes.length === head
  var tail = parts.tail.length
  if (codes.length < head + tail) return false
  if (!parts.trailing) return partAt(parts.tail, codes, codes.length - tail)
  for (var at = head; at + tail <= codes.length; at++) if (partAt(parts.tail, codes, at)) return true
  return false
}

// Whether <part> is in <codes> from <at> on, 0x3f standing for any one.
function partAt(part, codes, at) {
  if (at + part.length > codes.length) return false
  for (var i = 0; i < part.length; i++) if (part[i] !== 0x3f && part[i] !== codes[at + i]) return false
  return true
}

// ---------------------------------------------------------------- the list

// The first row, from <start> on and round again, whose name begins with
// what was typed, ignoring case; -1 for none.
function typeAhead(count, nameAt, typed, start) {
  var wanted = typed.toLowerCase()
  if (wanted === "" || count <= 0) return -1
  for (var k = 0; k < count; k++) {
    var i = (start + k) % count
    if (nameAt(i).toLowerCase().indexOf(wanted) === 0) return i
  }
  return -1
}

var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

// "Today 14:02", "Yesterday 09:10", "12 Mar", "12 Mar 2025"; the time on the
// bar clock's hours (<twentyFour>, by default 24): "Today 2:02 PM".
function dateLabel(when, now, twentyFour) {
  var d = new Date(when)
  if (isNaN(d.getTime())) return ""
  var n = new Date(now)
  var day = function (x) { return new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime() }
  var days = Math.round((day(n) - day(d)) / 86400000)
  var clock = ClockFormat.timeOf(d, twentyFour !== false)
  if (days === 0) return "Today " + clock
  if (days === 1) return "Yesterday " + clock
  var words = d.getDate() + " " + MONTHS[d.getMonth()]
  return d.getFullYear() === n.getFullYear() ? words : words + " " + d.getFullYear()
}

// "812 B", "4 KB", "1.2 MB": thousands, as the rest of Nova.
function sizeLabel(bytes) {
  var n = Number(bytes)
  if (!isFinite(n) || n < 0) return ""
  var units = ["B", "KB", "MB", "GB", "TB"]
  var i = 0
  while (n >= 1000 && i < units.length - 1) {
    n /= 1000
    i++
  }
  if (i === 0) return Math.round(n) + " B"
  var shown = n >= 9.95 ? String(Math.round(n)) : n.toFixed(1).replace(/\.0$/, "")
  return shown + " " + units[i]
}

var IMAGES = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif"]

function isImage(suffix) {
  return IMAGES.indexOf(String(suffix).toLowerCase()) >= 0
}

var KINDS = {
  image: IMAGES.concat(["tif", "tiff", "ico", "heic", "xcf", "psd"]),
  audio: ["mp3", "flac", "ogg", "opus", "wav", "m4a", "aac", "oga", "mid"],
  video: ["mp4", "mkv", "webm", "mov", "avi", "m4v", "ogv"],
  archive: ["zip", "tar", "gz", "xz", "bz2", "zst", "7z", "rar", "tgz", "iso"],
  pdf: ["pdf"],
  document: ["doc", "docx", "odt", "rtf", "xls", "xlsx", "ods", "ppt", "pptx", "odp", "epub"],
  text: ["txt", "md", "log", "csv", "json", "toml", "yaml", "yml", "ini", "conf", "xml"],
  code: ["c", "h", "cc", "cpp", "hpp", "rs", "go", "py", "js", "ts", "qml", "lua", "sh", "java", "rb", "php", "html", "css", "nix"]
}

// The kind of file a suffix says: image, audio, video, archive, pdf,
// document, text, code, or file.
function kindOf(suffix) {
  var s = String(suffix).toLowerCase()
  for (var kind in KINDS) if (KINDS[kind].indexOf(s) >= 0) return kind
  return "file"
}

var GLYPHS = {
  folder: 0xF024B, image: 0xF02E9, audio: 0xF0386, video: 0xF022B, archive: 0xF05C4,
  pdf: 0xF0226, document: 0xF0219, text: 0xF0219, code: 0xF0169, file: 0xF0214,
  home: 0xF02DC, desktop: 0xF0379, documents: 0xF0219, downloads: 0xF01DA, music: 0xF0388,
  pictures: 0xF02E9, videos: 0xF0567, bookmark: 0xF00C0, drive: 0xF02CA, computer: 0xF0322,
  back: 0xF004D, forward: 0xF0054, up: 0xF0143, down: 0xF0140, plus: 0xF0415, link: 0xF005C
}

// A glyph of Nova's icon font by name: a place's, a kind of file's, or a
// button's.
function glyph(name) {
  return String.fromCodePoint(GLYPHS.hasOwnProperty(name) ? GLYPHS[name] : GLYPHS.folder)
}

function fileGlyph(isDir, suffix) {
  return glyph(isDir ? "folder" : kindOf(suffix))
}
