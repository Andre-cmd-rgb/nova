.pragma library

// The notifications' rules, apart from their QML: what a notification says
// and may run, how long its toast stays, which toasts share a pile, and what
// is kept of it.

// Quickshell's NotificationUrgency.
var LOW = 0
var CRITICAL = 2

// How many piles of toasts are up at once, and how many notifications the
// list keeps.
var PILES = 5
var KEPT = 50

// The longest a toast stays by itself, in ms.
var LONGEST = 30000

// ------------------------------------------------------------------ words

var ENTITIES = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " " }

// A body's text with its entities read, those it does not know as written.
function decoded(text) {
  return text.replace(/&(?:#x([0-9a-f]{1,6})|#(\d{1,7})|([a-z]+));/gi, (whole, hex, number, name) => {
    if (name) return ENTITIES[name.toLowerCase()] || whole
    const code = hex ? parseInt(hex, 16) : Number(number)
    return code >= 32 && code <= 0x10FFFF ? String.fromCodePoint(code) : ""
  })
}

function escaped(text) {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

// What each tag a sender may use is drawn as: a tag of ours, a new line, or
// nothing. Any other "<...>" is text: "Vec<u8>", "I <3 you>".
var TAGS = {
  b: "b", strong: "b", i: "i", em: "i", cite: "i", u: "u", a: "a",
  br: "\n", p: "\n", div: "\n", li: "\n", tr: "\n", h1: "\n", h2: "\n", h3: "\n", h4: "\n", blockquote: "\n", pre: "\n",
  img: "", span: "", font: "", code: "", tt: "", small: "", big: "", sub: "", sup: "", s: "", del: "", mark: "", center: "",
  ul: "", ol: "", hr: "", table: "", tbody: "", thead: "", td: "", th: "", html: "", body: "", head: "", meta: "", q: ""
}

// A whole tag, its attributes included: "a <b && c> d" has none.
var TAG = /^<(\/?)([a-z][a-z0-9]*)(?:\s+[a-z_:-]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'>]+))?)*\s*\/?>$/i

// The address of a link's tag, if it is one to open: the web's or a mail's.
function addressOf(tag) {
  const href = /\shref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i.exec(tag)
  const address = href ? decoded(href[1] || href[2] || href[3] || "").trim() : ""
  return /^(?:https?:\/\/|mailto:)[^\s\u0000-\u001f]+$/i.test(address) ? address : ""
}

// A body as the card draws it, { text, links, plain }. Nothing of the
// sender's markup reaches Qt, whose StyledText would fetch an <img src> from
// anywhere the moment it shows: the text is written anew, of four tags at
// most, all else in it escaped. A link names its place in <links>.
function markup(body) {
  const open = []
  const links = []
  let text = ""
  let plain = ""
  const close = tag => {
    while (open.length > 0) {
      const last = open.pop()
      text += "</" + last + ">"
      if (last === tag) return
    }
  }
  const say = words => {
    text += escaped(words)
    plain += words
  }
  const pieces = String(body || "").replace(/\r\n?/g, "\n").match(/<[^<>]*>|[^<]+|</g) || []
  for (const piece of pieces) {
    const tag = TAG.exec(piece)
    const drawn = tag ? TAGS[tag[2].toLowerCase()] : undefined
    if (typeof drawn !== "string") say(decoded(piece))
    else if (drawn === "\n") {
      text += "\n"
      plain += "\n"
    } else if (drawn === "") continue
    else if (tag[1]) {
      if (open.indexOf(drawn) >= 0) close(drawn)
    } else if (drawn === "a") {
      const address = addressOf(piece)
      if (!address || open.indexOf("a") >= 0) continue
      text += "<a href=\"" + links.length + "\">"
      links.push(address)
      open.push("a")
    } else {
      text += "<" + drawn + ">"
      open.push(drawn)
    }
  }
  while (open.length > 0) close(open[open.length - 1])
  const lines = whole => whole.split("\n").map(line => line.trim()).filter(line => line !== "").join("\n")
  return { text: lines(text).replace(/\n/g, "<br/>"), links: links, plain: lines(plain) }
}

// <value> as text, <most> characters of it, no half of a pair at the end.
function cut(value, most) {
  const text = String(value === undefined || value === null ? "" : value)
  return text.length <= most ? text : text.slice(0, most - 1).replace(/[\uD800-\uDBFF]$/, "") + "…"
}

// <value> on one line, cut.
function line(value, most) {
  return cut(String(value === undefined || value === null ? "" : value).split(/\s+/).join(" ").trim(), most)
}

// A name (an icon's, a picture's path) cut short would name nothing.
function named(value) {
  const text = String(value || "")
  return text.length <= 4096 ? text : ""
}

// Chromium, and the browsers made from it, start a web page's notification
// with the site's address on a line of its own, which the card shows apart.
function withSite(app, entry, body) {
  const browser = /chrom|brave|vivaldi|microsoft-edge|opera/i.test(app + " " + entry)
  const words = browser ? body.trim() : body
  const first = browser && /^(?:<a\b[^>]*>)?\s*((?:https?:\/\/)?(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?)\/?\s*(?:<\/a>\s*|\n\s*|$)/i.exec(words)
  return first ? { site: first[1].replace(/^https?:\/\//i, ""), body: words.slice(first[0].length) } : { site: "", body: body }
}

// --------------------------------------------------------------- commands
//
// What a click on one of Nova's own notifications runs, and its buttons, are
// in a file its sender left in Nova's runtime folder, which no sandbox sees,
// under a random name the nova-command hint carries. No hint holds a command:
// any program may send one, a sandboxed app's too.

function commandName(hints) {
  const name = String(hints && hints["nova-command"] || "")
  return /^[0-9a-f]{32}$/.test(name) ? name : ""
}

// A command as its words, the program first, or null. One that starts with
// "-" would pass for an option.
function command(argv) {
  return Array.isArray(argv) && argv.length > 0 && argv.every(word => typeof word === "string")
    && /^[^-]/.test(argv[0]) ? argv : null
}

// What such a file says, {"argv": [...], "buttons": [{"says", "argv",
// "main"}]}, each optional, as { run, answers }; null for no such file.
function commandsOf(text) {
  let file
  try {
    file = JSON.parse(text)
  } catch (e) {
    return null
  }
  if (!file || typeof file !== "object" || Array.isArray(file)) return null
  const buttons = Array.isArray(file.buttons) ? file.buttons : []
  return {
    run: command(file.argv),
    answers: buttons.filter(button => button && typeof button.says === "string" && button.says.trim() !== "" && command(button.argv))
      .slice(0, 3).map(button => ({ says: line(button.says, 40), argv: button.argv, main: button.main === true }))
  }
}

// ------------------------------------------------------------------- rows

// How far along a transfer is, 0 to 100, as the "value" hint says; -1 for a
// notification that has no such line.
function progressOf(hints) {
  const text = String(hints && hints.value !== undefined ? hints.value : "").trim()
  const number = Math.round(Number(text))
  return text !== "" && number >= 0 ? Math.min(100, number) : -1
}

// How long a toast stays, in ms: until it is closed (0) for a critical one
// and one whose sender asks so, else as long as asked, at least 5 s (low) or
// 8 s and at most LONGEST.
function stays(urgency, timeout) {
  if (urgency === CRITICAL || timeout === 0 && urgency !== LOW) return 0
  return Math.min(LONGEST, Math.max(urgency === LOW ? 5000 : 8000, Math.round(timeout) || 0))
}

// A notification's buttons, but "default", which is a click on the card.
// Chromium puts "settings" on every web page's: the list shows it, a toast
// does not.
function actionsOf(note) {
  return Array.prototype.filter.call(note.actions || [], action => action && action.identifier !== "default" && String(action.text).trim() !== "")
    .slice(0, 4).map(action => ({ says: line(action.text, 40), id: action.identifier, main: false, minor: action.identifier === "settings" }))
}

// A notification as a row, which the cards draw: a copy, as the server frees
// the object when the notification goes. <said> is its file of commands
// (commandsOf), null for none, and <was> the row before its sender changed
// it.
function rowOf(note, said, was, now) {
  const app = line(note.appName, 256)
  const entry = cut(note.desktopEntry, 256)
  const parts = withSite(app, entry, cut(note.body, 4096))
  const urgency = Number(note.urgency)
  const own = !!said
  return {
    key: was ? was.key : now + "-" + note.id,
    time: was ? was.time : now,
    version: was ? was.version + 1 : 0,
    app: app,
    entry: entry,
    icon: named(note.appIcon),
    // picture-paths: only compared, never loaded: some apps send their own
    // icon as the picture too.
    image: note.appIcon && note.image === "image://icon/" + note.appIcon ? "" : named(note.image),
    glyph: line(note.hints && note.hints["nova-glyph"], 8),
    summary: line(note.summary, 1024),
    body: parts.body,
    site: parts.site,
    urgency: urgency,
    stays: stays(urgency, Number(note.expireTimeout)),
    progress: progressOf(note.hints),
    own: own,
    command: own ? commandName(note.hints) : "",
    run: own ? said.run : null,
    answers: own && said.answers.length > 0 ? said.answers : actionsOf(note),
    reply: note.hasInlineReply ? line(note.inlineReplyPlaceholder || "Reply", 80) : null,
    // No one looks back at these: marked so by their sender, or Nova's own
    // answer to what was just done.
    passing: note.transient === true || own && app === "nova-action" && urgency === LOW && said.answers.length === 0,
    up: false,
    unread: false,
    missed: false
  }
}

var DRAWN = ["app", "entry", "icon", "image", "glyph", "summary", "body", "site", "urgency", "stays", "progress", "command", "answers", "reply"]

function changed(was, now, names) {
  return (names || DRAWN).some(name => JSON.stringify(was[name]) !== JSON.stringify(now[name]))
}

// Whether a change says something new, to show again. A transfer under way
// says something new all the time, until it is done.
function isNews(was, now) {
  return changed(was, now, ["summary", "body", "image", "urgency", "answers"]) && !(was.progress >= 0 && now.progress >= 0)
}

// ------------------------------------------------------------- held back

// What still comes up while toasts are held back: Nova's own answers, and
// what a script marks critical. Chat apps mark messages so too, under their
// own names. Under the lock no one sees an answer, and all that is critical
// waits for the unlocking.
function comesUp(row, why) {
  if (why === "locked") return row.urgency === CRITICAL
  return row.own && row.app === "nova-action" || row.app === "notify-send" && row.urgency === CRITICAL
}

var WHILE = {
  sharing: "while you shared the screen",
  watching: "while you were in full screen",
  locked: "while the screen was locked",
  on: "while Do Not Disturb was on"
}

// ------------------------------------------------------------------ piles

function groupOf(row) {
  return row.own && row.app === "nova-action" ? "nova" : (row.entry || row.app).toLowerCase()
}

// What waits for an answer stands alone, and so does what names no app.
function alone(row) {
  return row.own || row.stays === 0 || groupOf(row) === "" || row.app === "notify-send"
}

// The toasts that are up, an app's in one pile, as [{ key, rows }]: critical
// ones first, then the newest first. <first>, the key of one being replied
// to, stays on top of its pile.
function piles(rows, first) {
  const out = []
  for (const row of rows) {
    if (!row.up) continue
    const key = alone(row) ? row.key : "app " + groupOf(row)
    const pile = out.find(one => one.key === key)
    if (!pile) out.push({ key: key, rows: [row] })
    else if (row.key === first) pile.rows.unshift(row)
    else pile.rows.push(row)
  }
  const critical = pile => pile.rows[0].urgency === CRITICAL
  return out.filter(critical).concat(out.filter(pile => !critical(pile)))
}

// The list's lines: an app's name over its notifications, the app with the
// newest one first: { key, head, rows } and { key, row }.
function lines(rows) {
  const apps = []
  for (const row of rows) {
    const group = groupOf(row)
    const app = apps.find(one => one.group === group)
    if (app) app.rows.push(row)
    else apps.push({ group: group, rows: [row] })
  }
  return [].concat(...apps.map(app => [{ key: "app " + app.group, head: true, rows: app.rows }]
    .concat(app.rows.map(row => ({ key: row.key, head: false, row: row })))))
}

// The rows over KEPT to let go, the oldest first, those no longer up before
// those that are.
function over(rows) {
  const down = rows.filter(row => !row.up).reverse()
  return down.concat(rows.filter(row => row.up).reverse()).slice(0, Math.max(0, rows.length - KEPT))
}

// ---------------------------------------------------------- across a restart

// What the next shell is told: the rows, when each toast runs out, and which
// session they are of.
function written(rows, ends, session) {
  return JSON.stringify({ rows: rows.filter(row => !row.list && !row.passing), ends: ends, session: session })
}

// The rows a shell before this one left in this <session>; the runtime folder
// outlives a quick logout and login. Their senders are not this one's to
// answer, so their buttons are gone; an offer of Nova's own and a transfer
// were the other shell's to follow, and a picture sent as data went with it.
function readBack(text, session) {
  let file
  try {
    file = JSON.parse(text)
  } catch (e) {
    return { rows: [], ends: {} }
  }
  const rows = file && file.session === session && Array.isArray(file.rows) ? file.rows : []
  return {
    rows: rows.filter(row => row && typeof row.key === "string" && !(row.own && row.answers.length > 0) && !(row.progress >= 0))
      .map(row => Object.assign(row, { answers: [], reply: null, run: null, command: "", image: /^image:\/\/(?!icon\/)/.test(row.image) ? "" : row.image })),
    ends: file && file.ends || {}
  }
}
