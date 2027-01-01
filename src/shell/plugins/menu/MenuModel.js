.pragma library

// What the menu knows, apart from how it is drawn: menu.jsonc read into a
// catalog of items, the rows of a menu, a search and the chooser, how a
// search ranks and what it learns, the list's height, and the one bash script
// that answers every when: and checked:.
//
// An item is { id, parent, kind, icon, label, line, title, command, aliases,
// when, checked, fact, once, unsearched } and what a search reads of it
// (findable). kind is "menu", "action", "app", "window" or "file"; an app or a
// file also has `run`, the words that open it, a window its `address`. A catalog is { items, kids }: items a Map
// from id to item in their order, kids a Map from a menu's id to its items.

// ---------------------------------------------------------------- menu.jsonc

// menu.jsonc as JSON: its comments out, then each comma before a } or a ].
// Both passes match the strings too, and give them back as they are.
const COMMENT = /"(?:[^"\\]|\\[\s\S])*"|\/\/[^\n]*|\/\*[\s\S]*?\*\//g
const LAST_COMMA = /"(?:[^"\\]|\\[\s\S])*"|,(?=\s*[}\]])/g

// A menu file's entries as written, a Map from id to the fields it gives;
// empty for one that is not JSON.
function readMenuFile(text) {
  const blank = found => found[0] === '"' ? found : " "
  const entries = new Map()
  const read = parsed(String(text || "").replace(COMMENT, blank).replace(LAST_COMMA, blank))
  for (const id in isFields(read) ? read : {}) {
    if (id && isFields(read[id])) entries.set(id, read[id])
  }
  return entries
}

// What a page of Settings is for, asked as a guard: by its when:, or by its id,
// as Dictation is a package of its own.
const HAS = {
  wifi: "grep -qsx wlan /sys/class/rfkill/*/type",
  bluetooth: "grep -qsx bluetooth /sys/class/rfkill/*/type",
  battery: "nova-hw-battery",
  dictation: "command -v nova-dictation"
}

// The entries <shipped> and one for each of Settings' pages, which Settings
// lists in pages.json: id, label, icon, words, and when, "battery" or
// "!battery".
function withPages(shipped, text) {
  const entries = new Map(shipped)
  for (const page of parsed(text) || []) {
    const not = String(page.when || "").startsWith("!")
    const test = HAS[not ? page.when.slice(1) : page.when || page.id]
    entries.set("settings." + page.id, {
      icon: page.icon, label: page.label, aliases: page.words, action: "nova-settings " + page.id,
      when: test ? (not ? "! " : "") + test : ""
    })
  }
  return entries
}

function parsed(text) {
  try {
    return JSON.parse(text)
  } catch (notJson) {
    return null
  }
}

function isFields(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

// The catalog of Nova's entries with the user's laid over them a field at a
// time, then the items <added> (the apps, the power modes).
function catalogOf(shipped, mine, added) {
  const merged = new Map([["root", {}]])
  for (const file of [shipped, mine]) {
    for (const [id, fields] of file || []) merged.set(id, Object.assign({}, merged.get(id), fields))
  }
  const catalog = { items: new Map(), kids: new Map() }
  const add = item => {
    if (catalog.items.has(item.id)) return
    catalog.items.set(item.id, item)
    if (!catalog.kids.has(item.parent)) catalog.kids.set(item.parent, [])
    catalog.kids.get(item.parent).push(item)
  }
  for (const [id, fields] of merged) add(fileItem(id, fields))
  for (const item of added || []) add(item)
  return catalog
}

// An entry as an item. It sits in the menu its id extends; one with an action
// runs it, any other is a menu.
function fileItem(id, fields) {
  const text = key => fields[key] ? String(fields[key]) : ""
  const name = id.slice(id.lastIndexOf(".") + 1)
  return findable({
    id: id,
    parent: id === "root" ? "" : id.includes(".") ? id.slice(0, id.lastIndexOf(".")) : "root",
    kind: fields.action ? "action" : "menu",
    icon: text("icon"),
    label: text("label") || id,
    line: "",
    title: text("title"),
    command: text("action"),
    aliases: Array.isArray(fields.aliases) ? fields.aliases.filter(Boolean).map(String) : [],
    when: text("when"),
    checked: text("checked"),
    fact: text("fact"),
    once: fields.once === true,
    unsearched: fields.search === false
  }, [name])
}

// The app library's apps (MenuApps.qml) as the Apps menu's items.
function appItems(apps) {
  return apps.map(app => findable({
    id: "apps." + app.id, parent: "apps", kind: "app", icon: "", appIcon: app.icon,
    label: app.name, line: app.line, title: "", command: "", run: app.run, aliases: app.words
  }, app.line ? [app.line] : []))
}

// The open windows ([{ address, title, app, icon, place }]) as items that only a
// search from the top has: by the title, or by the app's name.
function windowItems(windows) {
  return windows.map(window => findable({
    id: "window:" + window.address, parent: "root", kind: "window", icon: "\u{F05B2}", appIcon: window.icon,
    label: oneLine(window.title), line: "Open on " + window.place, title: "", command: "", address: window.address, aliases: []
  }, [window.app]))
}

// The power modes as the Power mode menu's items, the one in use marked:
// <names> by power-profiles-daemon's names, <label> what each is called.
function modeItems(names, active, label, glyph) {
  return names.map(mode => findable({
    id: "power." + mode, parent: "power", kind: "action", icon: glyph(mode), label: label(mode), line: "",
    title: "", command: "", mode: mode, mark: mode === active ? "check" : "", aliases: []
  }, [mode]))
}

// ------------------------------------------------------------------ the tree

// The menus above an item, its own first, up to the root.
function above(catalog, item) {
  const menus = []
  for (let at = catalog.items.get(item.parent); at; at = catalog.items.get(at.parent)) menus.push(at)
  return menus
}

// What `nova menu <route>` opens: an id, else the item with the route among
// its aliases, in any case and with _ for -. Never an app, whose aliases are
// its keywords.
function resolve(catalog, route) {
  const plain = name => String(name).toLowerCase().replace(/_/g, "-")
  const wanted = plain(route)
  if (catalog.items.has(wanted)) return wanted
  for (const item of catalog.items.values()) {
    if (item.kind !== "app" && item.aliases.some(alias => plain(alias) === wanted)) return item.id
  }
  return "root"
}

// Whether an item shows: not when its when: said no, and a menu only while it
// has something to show. Apps always does: its rows are on their way.
function shows(catalog, item, answers) {
  if (item.when && answers.when.get(item.id) === false) return false
  if (item.kind !== "menu" || item.id === "apps") return true
  return (catalog.kids.get(item.id) || []).some(kid => shows(catalog, kid, answers))
}

// "System › Restart a service": where an item is, "Nova" at the top.
function placeOf(catalog, item) {
  const names = above(catalog, item).filter(menu => menu.id !== "root").map(menu => menu.label)
  return names.reverse().join(" › ") || "Nova"
}

// -------------------------------------------------------------------- search

// The words of a text as a search compares them: in lower case, without
// accents, and with the parts of LibreOffice and Wi-Fi each a word.
function wordsOf(text) {
  return String(text).replace(/([a-z])([A-Z])/g, "$1 $2").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/ς/g, "σ")
    .split(/[\s._\-\u2010-\u2015\/\\,;:&()\[\]"'’…]+/).filter(Boolean)
}

// The item with what a search reads of it: the words of its name, and those of
// its aliases and of <others>, each a phrase of its own.
function findable(item, others) {
  const name = wordsOf(item.label)
  const phrases = item.aliases.concat(others || []).map(wordsOf).filter(words => words.length > 0)
  item.find = {
    name: name,
    joined: name.join(""),
    initials: name.map(word => word[0]).join(""),
    phrases: phrases,
    all: phrases.reduce((all, phrase) => all.concat(phrase), name)
  }
  return item
}

// Whether each of <words> begins one of <known>.
function begin(known, words) {
  return words.every(word => known.some(one => one.startsWith(word)))
}

// How well an item is what was typed, 0 the best, -1 not at all: its name is
// that (Wi-Fi is "wifi") or begins with it; another name for it is that; its
// name has each word at the start of one of its own, or has those initials;
// another name for it has the words; the name has it inside; the words are in
// several of these; or some only in the menus above it ("toggle night").
function fit(find, words, menus) {
  const joined = words.join("")
  if (find.joined === joined) return 0
  if (find.joined.startsWith(joined)) return 1
  if (find.phrases.some(phrase => phrase.join("") === joined)) return 2
  if (begin(find.name, words)) return 3
  if (joined.length > 1 && find.initials.startsWith(joined)) return 4
  if (find.phrases.some(phrase => begin(phrase, words))) return 5
  if (joined.length > 1 && find.joined.includes(joined)) return 6
  if (begin(find.all, words)) return 7
  const rest = words.filter(word => !begin(find.all, [word]))
  if (rest.length < words.length && rest.every(word => menus.some(menu => menu.id !== "root" && begin(menu.find.all, [word])))) return 8
  return -1
}

// As fit(), for a word typed wrong, where nothing fits: 9 for one close to the
// whole name, 10 to a word of it, 11 to another name.
function nearly(find, words) {
  const close = known => words.every(word => known.some(one => one.startsWith(word) || slips(word, one)))
  if (slips(words.join(""), find.joined)) return 9
  return close(find.name) ? 10 : close(find.all) ? 11 : -1
}

// Whether <typed> is <word>, or its beginning, with a slip: a letter missing,
// too many, wrong or swapped with the next; two in a long word, and in a short
// one not its first letter.
function slips(typed, word) {
  const most = typed.length >= 8 ? 2 : typed.length >= 4 ? 1 : 0
  if (most === 0 || word.length < typed.length - most || (typed.length < 6 && typed[0] !== word[0])) return false
  // One of the letters typed first is right, and near where it was typed: most
  // words are out without the rest, which would take long with many apps.
  const near = word.slice(0, 2 * most + 1)
  if (!typed.slice(0, most + 1).split("").some(letter => near.includes(letter))) return false
  // No longer beginning of it is as close.
  word = word.slice(0, typed.length + most)
  let before = []
  let row = Array.from({ length: word.length + 1 }, (none, at) => at)
  for (let i = 1; i <= typed.length; i++) {
    const next = [i]
    for (let j = 1; j <= word.length; j++) {
      const same = typed[i - 1] === word[j - 1] ? 0 : 1
      next[j] = Math.min(row[j] + 1, next[j - 1] + 1, row[j - 1] + same)
      if (i > 1 && j > 1 && typed[i - 1] === word[j - 2] && typed[i - 2] === word[j - 1]) next[j] = Math.min(next[j], before[j - 2] + 1)
    }
    before = row
    row = next
    if (Math.min.apply(null, row) > most) return false
  }
  return true
}

// The rows a search shows, at most.
const MOST = 50

// What the search <query> finds under the menu <menuId>, best first: by how
// well it fits; then what is used most; then an app, unless this is only one
// of its keywords ("audio", "preferences") and another name of Nova's own; a
// switch last, as Return on it changes something; then the shortest of the
// names that begin so; then the shallower, then the earlier. What was picked
// for these words before goes first of all. Nothing under a menu that its when:
// hides is found, nor an item of search: false, which only its menu shows.
// <windows> (windowItems) are found from the top, after what fits as well.
function searchRows(catalog, menuId, query, answers, memory, windows) {
  const words = wordsOf(query)
  if (words.length === 0) return []
  const reached = []
  for (const item of catalog.items.values()) {
    const menus = above(catalog, item)
    if (item.id === "root" || item.unsearched || !menus.some(menu => menu.id === menuId)) continue
    if (!shows(catalog, item, answers) || menus.some(menu => menu.when && answers.when.get(menu.id) === false)) continue
    reached.push({ item: item, menus: menus, at: reached.length, uses: memory ? memory.uses.get(item.id) || 0 : 0 })
  }
  if (menuId === "root") {
    for (const item of windows || []) reached.push({ item: item, menus: above(catalog, item), at: reached.length, uses: 0 })
  }
  const found = how => {
    for (const find of reached) find.fit = how(find)
    return reached.filter(find => find.fit >= 0)
  }
  let finds = found(find => fit(find.item.find, words, find.menus))
  if (finds.length === 0) finds = found(find => nearly(find.item.find, words))
  const picked = pickFor(memory, words, finds)
  const kind = find => find.item.kind === "app" ? (find.fit === 2 ? 1.5 : 0) : find.item.checked || find.item.fact ? 2 : find.item.kind === "window" ? 3 : 1
  const left = find => find.fit === 1 ? find.item.find.joined.length : 0
  finds.sort((a, b) => (b === picked) - (a === picked) || a.fit - b.fit || b.uses - a.uses
    || kind(a) - kind(b) || left(a) - left(b) || a.menus.length - b.menus.length || a.at - b.at)
  return finds.slice(0, MOST).map(find =>
    listRow(find.item, answers, find.item.line || (find.item.kind === "app" ? "App" : placeOf(catalog, find.item)), ""))
}

// ------------------------------------------------------------------ learning

// What picks taught the search, kept in menu-use.json: { uses, picks }. uses
// is a Map from an item's id to how much it is used. A pick counts one and
// halves every two weeks; what is kept is the logarithm of that sum as it
// would have been in 1970, so that two are compared with no clock. picks has
// the item taken for each search, [words, id], the last first.
const HALF_LIFE = 14 * 24 * 3600 * 1000
const REMEMBERED = 200

function readMemory(text) {
  const read = parsed(text) || {}
  const memory = { uses: new Map(), picks: [] }
  for (const id in isFields(read.uses) ? read.uses : {}) {
    if (isFinite(read.uses[id])) memory.uses.set(id, Number(read.uses[id]))
  }
  if (Array.isArray(read.picks)) memory.picks = read.picks.filter(pick => Array.isArray(pick) && pick.length === 2).map(pick => pick.map(String))
  return memory
}

function writtenMemory(memory) {
  const uses = {}
  for (const [id, use] of memory.uses) uses[id] = Math.round(use * 1000) / 1000
  return JSON.stringify({ uses: uses, picks: memory.picks }) + "\n"
}

// <memory> after the item <id> was picked for <query> at <now>.
function remembered(memory, query, id, now) {
  const today = now / HALF_LIFE
  const before = memory.uses.has(id) ? Math.pow(2, memory.uses.get(id) - today) : 0
  const uses = new Map(memory.uses)
  uses.set(id, today + Math.log2(1 + before))
  const words = wordsOf(query).join(" ")
  const picks = words ? [[words, id]].concat(memory.picks.filter(pick => pick[0] !== words)) : memory.picks
  return {
    uses: new Map(Array.from(uses).sort((a, b) => b[1] - a[1]).slice(0, REMEMBERED)),
    picks: picks.slice(0, REMEMBERED)
  }
}

// The one of <finds> that was picked last for <words>; else, as they are still
// being typed, the most used of those picked for a search that begins so.
function pickFor(memory, words, finds) {
  const typed = words.join(" ")
  const picks = memory ? memory.picks.filter(pick => pick[0].startsWith(typed)) : []
  const last = picks.find(pick => pick[0] === typed)
  const ids = last ? [last[1]] : picks.map(pick => pick[1])
  return finds.filter(find => ids.includes(find.item.id)).sort((a, b) => b.uses - a.uses)[0]
}

// --------------------------------------------------------- answers and files

// The answer to a sum (Calculator.answer), as the row before a search's
// others; Return copies it.
function answerRows(answer, sum) {
  if (!answer || !answer.label) return []
  return [listRow({
    id: "answer", kind: "answer", icon: "\u{F00EC}", label: answer.label, run: ["wl-copy", "--", answer.copy]
  }, null, String(sum || "").trim().replace(/\s*=$/, "") + " =", "")]
}

// "timer 10 min tea" and "10 minute timer" as the row that sets one.
function timerRows(query) {
  const length = "(\\d{1,4}) ?(s|secs?|seconds?|m|mins?|minutes?|h|hrs?|hours?)?"
  const said = query.trim().match(new RegExp("^timer (?:for )?" + length + "(?: (?:for )?(.+))?$", "i"))
    || query.trim().match(new RegExp("^" + length + " timer(?: (?:for )?(.+))?$", "i"))
  if (!said || Number(said[1]) === 0) return []
  const number = Number(said[1])
  const unit = { s: "second", h: "hour" }[(said[2] || "m")[0].toLowerCase()] || "minute"
  if (number * { second: 1, minute: 60, hour: 3600 }[unit] > 86400) return []
  return [listRow({
    id: "timer", kind: "action", icon: "\u{F051B}", label: "Timer for " + number + " " + unit + (number === 1 ? "" : "s"),
    run: ["nova-timer", number + unit[0]].concat(said[3] ? [said[3]] : [])
  }, null, said[3] || "Says when the time is up", "")]
}

// Where nothing is found, the one thing left to do.
function storeRow(query) {
  const wanted = query.trim()
  return listRow({
    id: "store-search", kind: "action", icon: "\u{F03D3}", label: "Look for “" + wanted + "”",
    run: ["nova-shell", "shell", "summon", "nova.store", JSON.stringify({ search: wanted })]
  }, null, "App Center", "")
}

// The files found for an earlier search, <found> ([{ path, folder }]), that
// still have each word of <query>: until the answer to this one comes, they
// stay where they are. <home> is ~ in the line that says where they are.
function fileRows(found, query, home) {
  const words = wordsOf(query)
  return found.filter(file => {
    const path = wordsOf(file.path.slice(home.length)).join("")
    return words.every(word => path.includes(word))
  }).map(file => {
    const at = file.path.lastIndexOf("/")
    const folder = file.path.slice(0, at)
    return listRow({
      id: "file:" + file.path, kind: "file", icon: file.folder ? "\u{F024B}" : "\u{F0214}", label: oneLine(file.path.slice(at + 1)),
      run: ["nova-launch", "--", "xdg-open", file.path], path: file.path
    }, null, oneLine(folder.startsWith(home) ? "~" + folder.slice(home.length) : folder), "files")
  })
}

// A file's name as a row shows it, whatever is in it: on one line, and with no
// character that turns round those after it ("gpj.exe" for "exe.jpg").
function oneLine(name) {
  return name.replace(/[\u202a-\u202e\u2066-\u2069]/g, "").replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029]+/g, " ")
}

// ----------------------------------------------------------- the list's rows

// A row of the list: what it shows, and the item it is. mark is "check" for
// the one chosen of several, "on" or "off" for a switch, "more" for a menu.
var ROLES = ["key", "kind", "glyph", "appIcon", "label", "line", "section", "mark"]

function listRow(item, answers, line, section) {
  const mark = item.mark || (item.kind === "menu" ? "more" : item.checked || item.fact ? answers.checked.get(item.id) ? "on" : "off" : "")
  return {
    key: item.id, kind: item.kind, glyph: item.icon, appIcon: item.appIcon || "", label: item.label,
    line: line, section: section, mark: mark, item: item
  }
}

// The rows of the menu <menuId>, in their order.
function menuRows(catalog, menuId, answers) {
  return (catalog.kids.get(menuId) || []).filter(item => shows(catalog, item, answers)).map(item => listRow(item, answers, "", ""))
}

// The chooser's rows: its options with <query> in the label or the line. An
// option is "label", "glyph<TAB>label" or "glyph<TAB>label<TAB>line"; two that
// are the same are told apart by their count.
function choiceRows(options, query) {
  const words = wordsOf(query)
  const seen = new Map()
  return options.map(option => {
    const parts = String(option || "").split("\t")
    const glyph = parts.length > 1 ? parts.shift() : ""
    const pick = parts.join("\t")
    seen.set(pick, (seen.get(pick) || 0) + 1)
    const item = { id: "option\n" + pick + "\n" + seen.get(pick), kind: "choice", icon: glyph, label: parts.shift(), pick: pick }
    return listRow(item, null, parts.join("\t"), "")
  }).filter(row => {
    const text = wordsOf(row.label + " " + row.line).join("")
    return words.every(word => text.includes(word))
  })
}

// How tall the list is in <room>: all of it when it fits; else it ends
// size.peek into a row, as a row cut short is what says there is more. Never
// less than a row, which is also the height of none. A row is size.tall with
// a line and size.row without, size.gap apart, with size.divider more above
// the first of a section.
function listHeight(rows, room, size) {
  const ends = []
  let end = 0
  rows.forEach((row, at) => {
    const divider = row.section && (at === 0 || rows[at - 1].section !== row.section) ? size.divider : 0
    end += (at === 0 ? 0 : size.gap) + divider + (row.line ? size.tall : size.row)
    ends.push(end)
  })
  if (end <= room) return Math.max(end, size.row)
  let whole = ends.findIndex(end => end > room)
  while (whole > 1 && ends[whole - 1] + size.gap + size.peek > room) whole--
  return whole < 1 ? Math.max(room, size.row) : ends[whole - 1] + size.gap + size.peek
}

// ------------------------------------------------------- when: and checked:

function noAnswers() {
  return { when: new Map(), checked: new Map() }
}

// The guards answered without bash: one whose fact: the shell knows
// (<facts>, by name; null for what it does not know just now), and the when:
// of an entry marked once, which <kept> has from the first time it was asked.
function knownAnswers(catalog, facts, kept) {
  const known = noAnswers()
  for (const item of catalog.items.values()) {
    const fact = facts[item.fact]
    if (typeof fact === "boolean") known.checked.set(item.id, fact)
    else if (item.once && kept.has(item.when)) known.when.set(item.id, kept.get(item.when))
  }
  return known
}

// <kept> with this run's answers to the entries marked once.
function keptOnce(catalog, answers, kept) {
  const next = new Map(kept)
  for (const item of catalog.items.values()) {
    if (item.once && answers.when.has(item.id)) next.set(item.when, answers.when.get(item.id))
  }
  return next
}

// <answers> with <known> laid over them.
function withKnown(answers, known) {
  return {
    when: new Map(Array.from(answers.when).concat(Array.from(known.when))),
    checked: new Map(Array.from(answers.checked).concat(Array.from(known.checked)))
  }
}

// One bash script for every guard <known> does not answer, "" for none. Each
// runs by eval in a subshell of its own, so that one bash cannot read, or that
// exits, is a no for its own row alone; and prints "w1 <id>" or "w0 <id>", c
// for a checked:.
function guardScript(catalog, known) {
  const quoted = text => "'" + text.replace(/'/g, "'\\''") + "'"
  let script = ""
  for (const item of catalog.items.values()) {
    for (const [tag, test, done] of [["w", item.when, known.when], ["c", item.checked, known.checked]]) {
      if (!test || done.has(item.id)) continue
      const said = yes => "echo " + quoted(tag + yes + " " + item.id)
      script += "if ( eval " + quoted(test) + " ) >/dev/null 2>&1; then " + said(1) + "; else " + said(0) + "; fi\n"
    }
  }
  return script
}

function readAnswers(printed) {
  const answers = noAnswers()
  for (const line of String(printed || "").split("\n")) {
    if (/^[wc][01] /.test(line)) answers[line[0] === "w" ? "when" : "checked"].set(line.slice(3), line[1] === "1")
  }
  return answers
}
