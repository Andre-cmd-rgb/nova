// The clipboard's history, newest first, as clipboard-history.json keeps it,
// and the rows the picker shows for it. An entry is text,
//   { "type": "text", "text": ... }
// or an image capture.sh saved, when in seconds since 1970 (an older Nova
// kept words, "Monday 14:05", shown as they are),
//   { "type": "image", "path": ..., "mime": ..., "capturedAt": 1767359100 }
// nova-clipboard-paste-text and nova-clipboard-open read the same file, and
// check they have the entry picked by the md5 of its entryKey.

.import "../../Commons/ClockFormat.js" as ClockFormat

// <value> as an entry, or null: text that is only whitespace, an image with
// no path, and anything else are none. A bare string is text, and "kind"
// stands for "type". An image's capturedAt is kept when it is a time in
// seconds, or an older Nova's words; anything else (0, a negative, words
// that are only spaces) is no time, and the picker says none, not
// "Screenshot from 0". Words that are only a number are that number: an
// older entry() kept a 0 as "0", and a -5 as "-5".
function entry(value) {
  const given = typeof value === "string" ? { type: "text", text: value } : value
  const type = given && typeof given === "object" ? String(given.type || given.kind || "") : ""
  if (type === "text") return String(given.text || "").trim() ? { type, text: String(given.text) } : null
  if (type !== "image" || !given.path) return null
  const image = { type, path: String(given.path), mime: String(given.mime || "image/png") }
  const at = numberOr(given.capturedAt)
  if (typeof at === "number" && isFinite(at) && at > 0) return Object.assign(image, { capturedAt: at })
  if (typeof at === "string" && at.trim()) return Object.assign(image, { capturedAt: at })
  return image
}

// <value> as a number where it is a string that is only one, with a sign or
// not ("0", " -5 ", "1767359100"); anything else as it is.
function numberOr(value) {
  return typeof value === "string" && /^\s*[+-]?(\d+\.?\d*|\.\d+)\s*$/.test(value) ? Number(value) : value
}

// What makes two entries the same one: the text, or the image's path.
function entryKey(item) {
  if (!item) return ""
  return item.type === "image" ? "image:" + String(item.path || "") : "text:" + String(item.text || "")
}

// The history in clipboard-history.json's <text>; [] for a file that does not
// parse.
function parse(text) {
  const list = json(String(text || "[]"))
  return Array.isArray(list) ? list.map(item => entry(item)).filter(Boolean) : []
}

// An entry from a line a watcher printed (nova-clipboard-capture, capture.sh),
// or null.
function parseLine(line) {
  const text = String(line || "").trim()
  return text ? entry(json(text)) : null
}

// <text> read as JSON; undefined for text that is not.
function json(text) {
  try {
    return JSON.parse(text)
  } catch (unreadable) {
    return undefined
  }
}

// <history> with <item> first, the same entry further down dropped, at most
// <limit> long.
function added(history, item, limit) {
  var key = entryKey(item)
  var next = [item]
  for (var i = 0; i < history.length && next.length < limit; i++)
    if (entryKey(history[i]) !== key) next.push(history[i])
  return next
}

// The entries of <before> that <after> no longer holds: dropped off the
// end, or removed. One copied again is still held, by the copy on top (an
// entry of the same key). Told apart by the objects themselves, as added()
// and removed() keep those they keep: a copy of 300 entries with none
// dropped reads no entry's key.
function left(before, after) {
  const held = new Set(after)
  const gone = before.filter(item => !held.has(item))
  if (gone.length === 0) return gone
  const was = new Set(before)
  const keys = new Set(after.filter(item => !was.has(item)).map(entryKey))
  return gone.filter(item => !keys.has(entryKey(item)))
}

function removed(history, index) {
  var next = history.slice()
  if (!(index >= 0 && index < history.length)) return next
  next.splice(index, 1)
  return next
}

// A text entry made of file:// URIs, a line each, is a copy of files: those
// are their paths. Lines that are not are left out.
function filePaths(text) {
  const uris = text.split(/\r?\n/).map(line => line.trim()).filter(line => line.startsWith("file://"))
  const local = uris.map(uri => uri.slice("file://".length).replace(/^localhost(?=\/)/, "")).filter(path => path.startsWith("/"))
  return local.map(path => decodedOr(path))
}

// A path's %XX decoded; a stray % leaves it as it is.
function decodedOr(path) {
  try {
    return decodeURIComponent(path)
  } catch (stray) {
    return path
  }
}

// The picker reads and draws no more of an entry than its first 8 KiB, cut
// at a line's end so no file:// URI is cut short. A single huge paste would
// otherwise cost hundreds of megabytes of string work and stall the shell.
// Pasting reads the whole entry back from the file, by its place.
var shownLength = 8192

function shownText(text) {
  if (text.length <= shownLength) return text
  var cut = text.lastIndexOf("\n", shownLength)
  return text.slice(0, cut > 0 ? cut : shownLength)
}

// What the picker shows for each entry, worked out once when the history
// changes, not at every key: the row's words, what a search looks in, the
// text or image in the pane beside the list, and what a paste is given.
//   kind     "text", "file" (a copy of files) or "image"
//   whole    what the pane shows of text and files, and is pasted
//   label    the row's words
//   picture  the image's path, or a lone file's that is a picture
//   path     the image's or the lone file's path
//   place    its place in the history
// An image's time of day is on the hours of <twentyFour>, the bar clock's
// (ClockFormat.twentyFourIn): "Monday 14:05", "Monday 2:05 PM".
function views(history, twentyFour) {
  return history.map((item, place) => item.type === "image" ? imageView(item, place, twentyFour !== false) : textView(item, place))
}

function imageView(item, place, twentyFour) {
  const at = item.capturedAt
  const when = typeof at === "number"
    ? Qt.formatDate(new Date(at * 1000), "dddd") + " " + ClockFormat.timeOf(at * 1000, twentyFour)
    : String(at || "")
  const label = when ? (item.mime === "image/png" ? "Screenshot" : "Image") + " from " + when : "Image"
  return {
    kind: "image", whole: "", label, picture: item.path, path: item.path, mime: item.mime, place,
    search: ("image screenshot " + item.mime + " " + when).toLowerCase()
  }
}

function textView(item, place) {
  const text = shownText(item.text)
  const paths = filePaths(text)
  const lone = paths.length === 1 ? paths[0] : ""
  const files = lone ? lone.split("/").pop() : paths.length > 1 ? paths.length + " files" : ""
  return {
    kind: paths.length > 0 ? "file" : "text",
    whole: paths.length > 0 ? paths.join("\n") : text,
    label: files || text.replace(/\s+/g, " "),
    picture: /\.(png|jpe?g|webp|gif|bmp|tiff?)$/i.test(lone) ? lone : "",
    path: lone, mime: "text/plain", place,
    search: (text + " " + files).toLowerCase()
  }
}

// The rows a search shows, at most <limit>: those whose words hold what is
// typed, trimmed, whatever its case; all of them with nothing typed.
function rows(shown, query, limit) {
  const typed = String(query || "").trim().toLowerCase()
  return shown.filter(view => view.search.includes(typed)).slice(0, limit)
}
