.pragma library
.import "../../Commons/ClockFormat.js" as ClockFormat

// The rules of Nova's file picker, apart from its window (Picker.qml): the
// lines it and nova-sessiond exchange, paths and names, the commands that read
// a folder, links, and how a file is shown. nova-sessiond has checked and
// capped an app's words, names, paths and globs before they come here
// (filechooser.rs).

// ---------------------------------------------------------------- the request

var TITLES = { "open": "Open", "save": "Save", "folder": "Choose a Folder", "save-files": "Save Files" }
var ACCEPTS = { "open": "Open", "save": "Save", "folder": "Choose", "save-files": "Save" }

// The line of a pick as the window uses it, what it leaves out made plain;
// null for a line that is not one.
function parse(line) {
  var said
  try {
    said = JSON.parse(line)
  } catch (e) {
    return null
  }
  if (!said || said.type !== "pick" || !TITLES.hasOwnProperty(said.mode) || String(said.folder).charAt(0) !== "/") return null
  var pick = Object.assign({ multiple: false, title: "", app: "", accept: "", name: "", select: "", files: [], filters: [],
    filter: 0, choices: [], places: [], hidden: false }, said)
  pick.title = pick.title || TITLES[pick.mode]
  pick.accept = pick.accept || ACCEPTS[pick.mode]
  pick.folder = normalize(pick.folder)
  if (!pick.filters[pick.filter]) pick.filter = 0
  return pick
}

function answerLine(paths, filter, choices, hidden) {
  return JSON.stringify({ type: "answer", paths: paths, filter: filter, choices: choices, hidden: hidden }) + "\n"
}

function cancelLine() {
  return JSON.stringify({ type: "cancel" }) + "\n"
}

// "Saves 2 files: a.txt, b.txt"
function savesLine(files) {
  return "Saves " + files.length + (files.length === 1 ? " file: " : " files: ") + files.join(", ")
}

// ---------------------------------------------------------------- paths

// A path with no empty, "." or ".." parts and no trailing slash.
function normalize(path) {
  var out = []
  path.split("/").forEach(function (part) {
    if (part === "..") out.pop()
    else if (part !== "" && part !== ".") out.push(part)
  })
  return "/" + out.join("/")
}

function join(folder, name) {
  return folder === "/" ? "/" + name : folder + "/" + name
}

function parent(path) {
  return path.slice(0, path.lastIndexOf("/")) || "/"
}

function baseName(path) {
  return path.slice(path.lastIndexOf("/") + 1)
}

// Whether <path> is <folder> or in it.
function inside(path, folder) {
  return folder === "/" || path === folder || path.indexOf(folder + "/") === 0
}

// A path in home as "~/…".
function tilde(path, home) {
  return home && home !== "/" && inside(path, home) ? "~" + path.slice(home.length) : path
}

// The parts of a path to click, from home or the root. A long one loses its
// middle to an ellipsis, which goes to the last part it hides.
function crumbs(path, home) {
  var homely = home && home !== "/" && inside(path, home)
  var at = homely ? home : ""
  var all = [homely ? { label: "Home", path: home } : { label: "/", path: "/" }]
  path.slice(at.length).split("/").forEach(function (part) {
    if (part === "") return
    at += "/" + part
    all.push({ label: shown(part), path: at })
  })
  return all.length <= 5 ? all : [all[0], { label: "…", path: all[all.length - 4].path }].concat(all.slice(-3))
}

// What the words in the location field mean: "~" is home, and a path that
// does not begin with "/" starts in the folder shown.
function resolveLocation(typed, home, folder) {
  var t = typed.trim()
  if (t === "~" || t.indexOf("~/") === 0) return normalize(home + t.slice(1))
  return normalize(t.charAt(0) === "/" ? t : folder + "/" + t)
}

// The place that holds <path>, the longest of them; -1 for none.
function placeFor(places, path) {
  return places.reduce(function (best, p, i) {
    return inside(path, p.path) && (best < 0 || p.path.length > places[best].path.length) ? i : best
  }, -1)
}

// The folders files came from and went to last, from what nova-sessiond
// remembers of each app ("<app>\t<folder>" a line, the latest first), without
// those the sidebar has anyway.
function recent(remembered, places) {
  var out = []
  remembered.split("\n").forEach(function (line) {
    var path = line.slice(line.indexOf("\t") + 1)
    var known = function (p) { return p.path === path }
    if (line.indexOf("\t") < 0 || path.charAt(0) !== "/" || out.length >= 5 || places.some(known) || out.some(known)) return
    out.push({ label: shown(baseName(path)) || "/", path: path, glyph: "recent" })
  })
  return out
}

// ---------------------------------------------------------------- names

// Why a name will not do, in words: "" when it will.
function nameProblem(name) {
  if (name === "") return "Type a name first."
  if (name.indexOf("/") >= 0) return "A name can’t contain “/”."
  return name === "." || name === ".." ? "“.” and “..” are not names a file can have." : ""
}

// How much of a name is its stem, for selecting it without its extension.
function stemLength(name) {
  var dot = name.lastIndexOf(".")
  return dot > 0 ? dot : name.length
}

// The name with the extension of the filter now chosen ("*.jpg"), in the
// place of one of the filter's before.
function swapExtension(name, before, now) {
  var ext = /^\*(\.[\w+-]+)$/.exec(now[0] || "")
  var was = before.filter(function (g) { return /^\*\.[^*?]+$/.test(g) && name.toLowerCase().endsWith(g.slice(1).toLowerCase()) })
  return ext && was.length > 0 && name.length >= was[0].length ? name.slice(0, 1 - was[0].length) + ext[1] : name
}

// A name not taken: "New Folder", then "New Folder 2".
function freeName(base, taken) {
  var name = base
  for (var n = 2; taken.indexOf(name) >= 0; n++) name = base + " " + n
  return name
}

// ---------------------------------------------------------------- a folder

// The most of one folder the window reads.
var MOST = 50000

// For sh -c, with <folder> <hidden: 1 or 0> <most> <sort's keys> <glob>…: a
// word and then the folder's folders, and its files that match a glob or all
// of them with none, in order, each ended by NUL:
//   open, or locked where it may not be read; nothing where it is not there
//   <0 a folder, 1 a file>/<1 a link>/<size>/<time>/<name>
// A link is followed; one to nothing, a pipe and a device are left out. The
// commands that touch the disk end with the shell that runs them (setpriv),
// so that nothing waits on a drive that does not answer.
var LIST = "exec 2>/dev/null; export LC_ALL=C; folder=$1 most=$3 keys=$4 seen=-true; [ \"$2\" = 1 ] || seen='! -name .*'; shift 4; set -f; "
  + "n=$#; for glob; do set -- \"$@\" -o -iname \"$glob\"; done; shift $n; [ $# -gt 0 ] || set -- -o -true; "
  + "look='setpriv --pdeathsig KILL -- find -L'; "
  + "$look \"$folder\" -maxdepth 0 \\( -readable -executable -printf 'open\\0' -o -printf 'locked\\0' \\); "
  + "$look \"$folder\" -mindepth 1 -maxdepth 1 $seen \\( -type d -printf 0 -o -type f \\( -false \"$@\" \\) -printf 1 \\) "
  + "\\( -xtype l -printf /1 -o -printf /0 \\) -printf '/%s/%T@/%f\\0' | head -z -n \"$most\" | sort -z -t/ $keys"

// Says a line each time something in <folder> changes. The kernel tells it.
var WATCH = "LC_ALL=C GIO_USE_VFS=local setpriv --pdeathsig KILL -- gio monitor -d \"$1\" 2>/dev/null; :"

var BY_NAME = 1
var BY_TIME = 2
var BY_SIZE = 3

// sort's keys: folders first, then as asked, then by name, file2 before
// file10 and case aside.
function sortKeys(order, reversed) {
  var name = reversed && order === BY_NAME ? "-k5,5Vfr" : "-k5,5Vf"
  var first = order === BY_TIME ? "-k4,4n" : order === BY_SIZE ? "-k3,3n" : ""
  return "-k1,1 " + (first ? first + (reversed ? " " : "r ") : "") + name
}

// The command that reads a folder.
function listing(folder, hidden, order, reversed, globs) {
  return ["sh", "-c", LIST, "nova-folder-list", folder, hidden ? "1" : "0", String(MOST + 1), sortKeys(order, reversed)]
    .concat(globs.indexOf("*") >= 0 ? [] : globs)
}

function nameOf(line) {
  return line.slice(line.lastIndexOf("/") + 1)
}

function isFolder(line) {
  return line.charAt(0) === "0"
}

// A line of LIST's taken apart; an empty one is nothing.
function entry(line) {
  var part = line.split("/")
  var name = part[4] || ""
  return {
    name: name,
    folder: isFolder(line),
    link: part[1] === "1",
    size: Number(part[2]) || 0,
    time: Math.round(Number(part[3]) * 1000) || 0,
    suffix: name.indexOf(".") >= 0 ? name.slice(name.lastIndexOf(".") + 1).toLowerCase() : ""
  }
}

// Words as they are compared: case and accents aside.
function plain(text) {
  return (/[^\x00-\x7f]/.test(text) ? text.normalize("NFD").replace(/[\u0300-\u036f]/g, "") : text).toLowerCase()
}

// The lines whose name has every word typed in it, in their order.
function matching(lines, typed) {
  var words = plain(typed).split(" ").filter(function (w) { return w !== "" })
  if (words.length === 0) return lines
  return lines.filter(function (line) {
    var name = plain(nameOf(line))
    return words.every(function (w) { return name.indexOf(w) >= 0 })
  })
}

// The one of them most likely meant, the first that begins so, else the first;
// only a folder where <folders>. -1 for none.
function bestMatch(lines, typed, folders) {
  var wanted = plain(typed.trim())
  var fits = function (line) { return !folders || isFolder(line) }
  var best = lines.findIndex(function (line) { return fits(line) && plain(nameOf(line)).indexOf(wanted) === 0 })
  return best >= 0 ? best : lines.findIndex(fits)
}

// ---------------------------------------------------------------- links

// An app may have made a link where it can write, so that what would be
// granted is not where the window seemed to be. An answer through one is
// asked about, and answered as where it leads.

// For bash -c, with "-e" where each has to be there and "-m" where not, and to
// read, as more than a command's words may be, home and then the paths of an
// answer, each ended by NUL: the real path of each; "links"; then for each link
// on the way to one of them the link, the real path of the folder it is in, and
// its own. Nothing but the first where one is not there.
var REAL_PATHS = "set -f; mapfile -t -d '' all; printf '%s\\0' \"${all[@]}\" | xargs -0 realpath $1 -z -- || exit 1; printf 'links\\0'; "
  + "for p in \"${all[@]:1}\"; do q=; IFS=/; for part in ${p#/}; do q=$q/$part; "
  + "if [ -L \"$q\" ]; then printf '%s\\0' \"$q\"; realpath -m -z -- \"${q%/*}/\" \"$q\" || exit 1; fi; done; unset IFS; done"

// Whether the link {link, base, to} leads where the window does not show:
// into a hidden folder, to home or above it, or out of the folder it is in,
// but for one of the sidebar's <places>, the user's own.
function leadsAway(l, realHome, places) {
  var within = inside(l.to, l.base)
  var beyond = within ? l.to.slice(l.base.length) : tilde(l.to, realHome)
  return /\/\./.test(beyond) || inside(realHome, l.to) || (!within && !places.some(function (p) { return p.path === l.link }))
}

// What to do with an answer of <paths>, by what REAL_PATHS <said>:
//   { answer }                 give it
//   { question, yes, answer }  ask first, and on yes give this one
//   { refused }                say why not
function linkCheck(said, paths, home, mode, places) {
  var f = said.split("\0")
  if (f[paths.length + 1] !== "links") return { refused: "That is gone, or its name can’t be read. Choose something else." }
  var away = []
  for (var i = paths.length + 2; i + 2 < f.length; i += 3) {
    var l = { link: f[i], base: f[i + 1], to: f[i + 2] }
    if (leadsAway(l, f[0], places)) away.push(l)
  }
  var asked = null
  var answer = []
  for (i = 0; i < paths.length; i++) {
    var through = away.filter(function (l) { return inside(paths[i], l.link) }).pop()
    answer.push(through ? f[i + 1] : paths[i])
    if (!through) continue
    // Where it leads by what is answered: the link may have been changed
    // between the two looks.
    var rest = paths[i].slice(through.link.length)
    if (!f[i + 1].endsWith(rest)) return { refused: "Where a link chosen leads has changed. Choose it again." }
    var to = f[i + 1].slice(0, f[i + 1].length - rest.length) || "/"
    if (asked && (asked.link !== through.link || asked.to !== to))
      return { refused: "More than one link that leads elsewhere is chosen. Choose through one at a time." }
    asked = { link: through.link, to: to }
  }
  if (!asked) return { answer: paths }
  var word = mode === "open" ? "Open" : mode === "folder" ? "Choose" : "Save"
  return {
    question: "“" + oneLine(baseName(asked.link), 48) + "” is a link to " + oneLine(tilde(asked.to, f[0]), 96) + ". "
      + (word === "Save" ? "Save there?" : word + " it?"),
    yes: word === "Save" ? "Save There" : word,
    answer: answer
  }
}

// The characters shown as nothing, or that turn the text by them, from and
// to. nova-sessiond's table (kind.rs), which a test of its holds this one to.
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

// <text> as one plain line of at most <max> characters, the middle of a
// longer one an ellipsis: no line break or unseen mark in a name an app made
// pushes the rest of a question out of sight.
function oneLine(text, max) {
  var seen = Array.from(text).map(function (ch) {
    var code = ch.codePointAt(0)
    return /[\s\x00-\x1f\x7f-\x9f]/.test(ch) || INVISIBLE.some(function (r) { return code >= r[0] && code <= r[1] }) ? " " : ch
  })
  var line = Array.from(seen.join("").replace(/ +/g, " ").trim())
  if (line.length <= max) return line.join("")
  var half = Math.floor((max - 1) / 2)
  return line.slice(0, half).concat(["…"], line.slice(-half)).join("")
}

// A name or a path as it is shown: on one line, with no unseen mark that turns
// the words by it round.
function shown(name) {
  return /^[\x20-\x7e]*$/.test(name) ? name : oneLine(name, 4096)
}

// ---------------------------------------------------------------- how a file is shown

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
  var units = ["B", "KB", "MB", "GB", "TB"]
  var n = bytes
  var i = 0
  for (; n >= 999.5 && i < units.length - 1; i++) n /= 1000
  return (i === 0 || n >= 9.95 ? Math.round(n) : n.toFixed(1).replace(/\.0$/, "")) + " " + units[i]
}

// The pictures a row shows small, and the glyph of each other kind of file.
var IMAGES = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif"]

var KINDS = {
  image: IMAGES.concat(["tif", "tiff", "ico", "heic", "xcf", "psd"]),
  audio: ["mp3", "flac", "ogg", "opus", "wav", "m4a", "aac", "oga", "mid"],
  video: ["mp4", "mkv", "webm", "mov", "avi", "m4v", "ogv"],
  archive: ["zip", "tar", "gz", "xz", "bz2", "zst", "7z", "rar", "tgz", "iso"],
  pdf: ["pdf"],
  document: ["doc", "docx", "odt", "rtf", "xls", "xlsx", "ods", "ppt", "pptx", "odp", "epub",
    "txt", "md", "log", "csv", "json", "toml", "yaml", "yml", "ini", "conf", "xml"],
  code: ["c", "h", "cc", "cpp", "hpp", "rs", "go", "py", "js", "ts", "qml", "lua", "sh", "java", "rb", "php", "html", "css", "nix"]
}

var GLYPHS = {
  folder: 0xF024B, image: 0xF02E9, audio: 0xF0386, video: 0xF022B, archive: 0xF05C4,
  pdf: 0xF0226, document: 0xF0219, code: 0xF0169, file: 0xF0214, link: 0xF005C,
  home: 0xF02DC, desktop: 0xF0379, documents: 0xF0219, downloads: 0xF01DA, music: 0xF0388,
  pictures: 0xF02E9, videos: 0xF0567, bookmark: 0xF00C0, drive: 0xF02CA, computer: 0xF0322, recent: 0xF02DA,
  back: 0xF004D, forward: 0xF0054, up: 0xF0143, down: 0xF0140, plus: 0xF0415, shown: 0xF0208, hidden: 0xF0209,
  find: 0xF0349, lock: 0xF033E, "cloud-off": 0xF0164
}

// A glyph of Nova's icon font: a place's, a kind of file's, a button's.
function glyph(name) {
  return String.fromCodePoint(GLYPHS[name] || GLYPHS.folder)
}

function fileGlyph(file) {
  return glyph(file.folder ? "folder" : Object.keys(KINDS).find(function (k) { return KINDS[k].indexOf(file.suffix) >= 0 }) || "file")
}
