// The clipboard's history, newest first, as clipboard-history.json keeps it,
// and the rows the picker shows for it. An entry is a text, or a picture that
// nova-clipboard-capture put in a file, with when it was copied, in seconds:
//   { "type": "text", "text": ..., "at": 1767359100 }
//   { "type": "image", "path": ..., "at": 1767359100 }

.import "../../Commons/ClockFormat.js" as ClockFormat

// <value> as an entry, or null for what is none.
function entry(value) {
  if (!value || typeof value !== "object") return null
  const at = value.at > 0 ? { at: Number(value.at) } : {}
  if (value.type === "text" && typeof value.text === "string" && value.text.trim()) return Object.assign({ type: "text", text: value.text }, at)
  if (value.type === "image" && typeof value.path === "string" && value.path) return Object.assign({ type: "image", path: value.path }, at)
  return null
}

// The history in the file's <text>; [] for one that does not parse.
function parse(text) {
  const list = json(text)
  return Array.isArray(list) ? list.map(entry).filter(Boolean) : []
}

function json(text) {
  try {
    return JSON.parse(text)
  } catch (unreadable) {
    return null
  }
}

function same(one, other) {
  return one.type === other.type && one.text === other.text && one.path === other.path
}

// What the history holds at most, whatever its limit: pictures, each some MB on
// the disk, and text, all of it in the shell's memory and written at each copy.
var PICTURES = 50
var LETTERS = 4 * 1024 * 1024

// <history> with <item> first, the same entry further down gone, and no more
// than <limit> entries.
function added(history, item, limit) {
  let pictures = 0
  let letters = 0
  return [item].concat(history.filter(old => !same(old, item))).slice(0, limit).filter(entry => {
    if (entry.type === "image") return ++pictures <= PICTURES
    letters += entry.text.length
    return letters <= LETTERS
  })
}

// The files a text that is a copy of files names, a file:// URI a line.
function filePaths(text) {
  return text.split(/\r?\n/).map(line => /^\s*file:\/\/(?:localhost)?(\/.*?)\s*$/.exec(line)).filter(Boolean).map(found => decoded(found[1]))
}

// A path's %XX decoded; one with a stray % is left as it is.
function decoded(path) {
  try {
    return decodeURIComponent(path)
  } catch (stray) {
    return path
  }
}

// The picker shows and searches no more of a text than this, up to a line's
// end: one huge copy would hold up the shell at every key.
var SHOWN = 8192

function shownText(text) {
  if (text.length <= SHOWN) return text
  const cut = text.lastIndexOf("\n", SHOWN)
  return text.slice(0, cut > 0 ? cut : SHOWN)
}

// What the picker shows for each entry, worked out once for a history and not
// at every key:
//   kind     "text", "link", "file" (a copy of files) or "image"
//   label    the row's words; whole, those of the pane beside the rows
//   picture  a picture's path, or a lone file's that is one
//   path     the lone file's path
//   files    whether it is files and nothing else, to be pasted as files
//   when     when it was copied, short: "14:05", "Mon", "5 Jan"
//   place    its place in the history
function views(history, now, twentyFour) {
  return history.map((item, place) => {
    const when = whenOf(item.at, now, twentyFour)
    if (item.type === "image") return { kind: "image", label: "Picture", whole: "", picture: item.path, path: "", files: false, when: when, place: place, search: "picture image screenshot" }
    const text = shownText(item.text)
    const paths = filePaths(text)
    const lone = paths.length === 1 ? paths[0] : ""
    const files = lone ? lone.replace(/\/$/, "").split("/").pop() || lone : paths.length > 1 ? paths.length + " files" : ""
    return {
      kind: files ? "file" : /^\s*https?:\/\/\S+\s*$/.test(text) ? "link" : "text",
      label: files || text.replace(/\s+/g, " ").trim(),
      whole: files ? paths.join("\n") : text,
      picture: /\.(png|jpe?g|webp|gif|bmp|tiff?)$/i.test(lone) ? lone : "",
      path: lone, files: paths.length > 0 && paths.length === text.split("\n").filter(line => line.trim()).length, when: when, place: place,
      search: (files + " " + text).toLowerCase()
    }
  })
}

// <at> as a row says it: the time today, the weekday in the week before, then
// the date.
function whenOf(at, now, twentyFour) {
  if (!at) return ""
  const then = new Date(at * 1000)
  const midnight = new Date(now)
  midnight.setHours(0, 0, 0, 0)
  if (then >= midnight) return ClockFormat.timeOf(then, twentyFour)
  return ClockFormat.dayOf(then, midnight - then < 6 * 86400000 ? "ddd" : "d MMM")
}

// The views a search finds, at most <limit>: those with every word typed.
function rows(shown, query, limit) {
  const words = query.toLowerCase().split(/\s+/)
  return shown.filter(view => words.every(word => view.search.includes(word))).slice(0, limit)
}
