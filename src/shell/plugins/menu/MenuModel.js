.pragma library

// What the menu knows, apart from how it is drawn: menu.jsonc read into a
// catalog of items, the rows the apps and the providers add to it, routes,
// the rows a menu, a search and the chooser list, a sum's answer, the
// list's height, and the one bash script that answers every when: and
// checked:.
//
// A catalog is { items, kids }: items a Map from id to item, in the order
// the items came (the default file's, the user's new ones, then the rows
// added since), and kids a Map from a menu's id to its items, in that order.
// No function here changes a catalog it is handed; each change is a new
// one, which the menu puts in place of the old.
//
// An item is { id, parent, kind, icon, label, line, title, command,
// provider, aliases, when, checked, once, unsearched, order, haystack, words,
// destinations }; an app's has its appId, appIcon and exec (its entry's Exec)
// too, and a provider's row the menu it fills (filling). kind is "menu",
// "action" or "app"; line is the app's generic name, "" for the rest;
// unsearched is true for an entry a search does not find (search: false);
// order is the item's place among the items when it came; destinations are
// what it opens (destinationsOf).
//
// The site runs this file too, as it is (tools/build-site, site/playground.js):
// it stays plain JavaScript, and a function the site calls that goes fails
// the site's build.

// ---------------------------------------------------------------- menu.jsonc

// menu.jsonc as JSON: its comments out, // to the end of the line and /* to
// */, then each comma before a } or a ] dropped; neither inside a string,
// where a label or a command may hold "//", "/*" or ",}" of its own. Each
// pass matches the strings too, first, and gives them back as they are.
const COMMENT = /"(?:[^"\\]|\\[\s\S])*"|\/\/[^\n]*|\/\*[\s\S]*?\*\//g
const LAST_COMMA = /"(?:[^"\\]|\\[\s\S])*"|,(?=\s*[}\]])/g

function asJson(text) {
  const blank = found => found[0] === '"' ? found : " "
  return String(text || "").replace(COMMENT, blank).replace(LAST_COMMA, blank)
}

// A menu file's entries as written, a Map from id to the fields it gives:
// empty for a file that is blank or not JSON. The fields are made into an
// item only once both files are read: a user's entry names only what it
// changes.
function readMenuFile(text) {
  const entries = new Map()
  let parsed = null
  try {
    parsed = JSON.parse(asJson(text))
  } catch (notJson) {
    return entries
  }
  if (!isFields(parsed)) return entries
  for (const id in parsed) {
    if (id && isFields(parsed[id])) entries.set(id, parsed[id])
  }
  return entries
}

function isFields(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

// Entries an earlier Nova had and this one does not, which a user's file
// may still name: what it changed of one (an icon, a label) would make an
// entry of its own with nothing to run, and a whole copy one whose command
// is gone. Dropped as the files are read. AirDrop's left Nova in
// 1.0.0-rc.15.
const RETIRED = new Set(["toggle.airdrop", "settings.airdrop"])

// The catalog of Nova's entries with the user's laid over them a field at a
// time, and a root, Go, first when neither file has one.
function catalogOf(shipped, mine) {
  const merged = new Map()
  for (const file of [shipped, mine]) {
    for (const [id, fields] of file || []) {
      if (!RETIRED.has(id)) merged.set(id, Object.assign({}, merged.get(id), fields))
    }
  }
  const items = merged.has("root") ? [] : [fileItem("root", { label: "Go" })]
  for (const [id, fields] of merged) items.push(fileItem(id, fields))
  return catalogFrom(items.map((item, place) => Object.assign(item, { order: place })))
}

// An entry as an item. It sits in the menu its id extends (capture in the
// root, capture.screenrecord in capture); one with an action runs it, any
// other is a menu.
function fileItem(id, fields) {
  return searchable({
    id: id,
    parent: id === "root" ? "" : id.includes(".") ? id.slice(0, id.lastIndexOf(".")) : "root",
    kind: fields.action ? "action" : "menu",
    icon: text(fields.icon),
    label: text(fields.label) || id,
    line: "",
    title: text(fields.title),
    command: text(fields.action),
    provider: text(fields.provider),
    aliases: Array.isArray(fields.aliases) ? fields.aliases.filter(Boolean) : [],
    when: text(fields.when),
    checked: text(fields.checked),
    once: fields.once === true,
    unsearched: fields.search === false
  })
}

// A field as text: JSON lets a label be 2048 or true, and the rows and the
// search read text.
function text(value) {
  return value ? String(value) : ""
}

function catalogFrom(items) {
  const catalog = { items: new Map(), kids: new Map() }
  for (const item of items) {
    catalog.items.set(item.id, item)
    if (!catalog.kids.has(item.parent)) catalog.kids.set(item.parent, [])
    catalog.kids.get(item.parent).push(item)
  }
  return catalog
}

// ----------------------------------------------------------- the rows added

// The catalog without the items <old> picks, and with <fresh> after the
// rest, each with its place among them then; one whose id is taken is left
// out.
function swapped(catalog, old, fresh) {
  const items = Array.from(catalog.items.values()).filter(item => !old(item))
  const ids = new Set(items.map(item => item.id))
  for (const item of fresh) {
    if (ids.has(item.id)) continue
    ids.add(item.id)
    items.push(Object.assign(item, { order: items.length }))
  }
  return catalogFrom(items)
}

// The Apps menu's items, from the shell's app library, in its order. An app
// is found by its name, the line under it (its generic name) and its
// Keywords, and by the words of that line taken whole.
function appItems(library) {
  return library.sortedEntries().map(row => {
    const entry = row.entry
    const appId = String(entry.id || "")
    if (!appId) return null
    const line = library.entrySubtext(entry)
    let keywords = []
    try {
      keywords = Array.from(entry.keywords || [])
    } catch (unreadable) { }
    return searchable({
      id: "apps." + appId, parent: "apps", kind: "app", icon: "", label: library.entryName(entry), line: line,
      title: "", command: "", provider: "", aliases: (line ? [line] : []).concat(keywords), when: "", checked: "",
      appId: appId, appIcon: String(entry.icon || ""), exec: String(entry.execString || "")
    })
  }).filter(Boolean)
}

function withApps(catalog, apps) {
  return swapped(catalog, item => item.kind === "app", apps)
}

// A bash provider's items for the menu <menuId>, from what it printed: the
// value set now on the first line, then a value a line. The one set now has
// a ✓ for its glyph, each is labelled labelFor(value) (the value itself
// without one: a font's name) and runs commandFor(value). Values that make
// the same id (Fira Code and Fira-Code) get one each.
function providerItems(menuId, printed, glyph, commandFor, labelFor) {
  const lines = String(printed || "").split("\n").map(line => line.trim())
  const now = lines.shift()
  const ids = new Set()
  return lines.filter(Boolean).map(value => {
    let id = menuId + "." + (value.toLowerCase().split(/[^a-z0-9]+/).filter(Boolean).join("-") || "item")
    while (ids.has(id)) id += "-"
    ids.add(id)
    return searchable({
      id: id, parent: menuId, filling: menuId, kind: "action", icon: value === now ? "✓" : glyph, label: labelFor ? labelFor(value) : value,
      line: "", title: "", command: commandFor(value), provider: "", aliases: [], when: "", checked: ""
    })
  })
}

// The catalog with the rows the provider of <menuId> gave last time
// swapped for <fresh>: a value it no longer gives goes, and the menu's own
// entries stay.
function withFilled(catalog, menuId, fresh) {
  return swapped(catalog, item => item.filling === menuId, fresh)
}

// ------------------------------------------------------------------ the tree

// The ids above an item, its menu's first: up to the root, or to the first
// that is not in the catalog.
function above(catalog, item) {
  const ids = []
  for (let at = item; at && at.parent; at = catalog.items.get(at.parent)) ids.push(at.parent)
  return ids
}

// What `nova menu <route>` opens: an id, else the first item with the route
// among its aliases, either in any case and with _ for -; else the route as
// it is, which opens the root. Apps are never a route: their aliases are
// their Keywords, and an app could take a menu's name (htop has "system").
function resolve(catalog, route) {
  const plain = name => String(name).toLowerCase().replace(/_/g, "-")
  const wanted = plain(route)
  if (catalog.items.has(wanted)) return wanted
  for (const item of catalog.items.values()) {
    if (item.kind !== "app" && item.aliases.some(alias => plain(alias) === wanted)) return item.id
  }
  return wanted
}

// Whether a row shows: not when its when: said no, and a menu only while
// it has a row to show or a provider to fill it.
function shows(catalog, item, answers) {
  if (item.when && answers.when.get(item.id) === false) return false
  if (item.kind !== "menu" || item.provider) return true
  return (catalog.kids.get(item.id) || []).some(kid => shows(catalog, kid, answers))
}

// "Update › Restart a Service › Shell": the labels from below the root down to the
// item, or "" for none.
function pathOf(catalog, item) {
  if (!item || item.id === "root") return ""
  const menus = above(catalog, item).map(id => catalog.items.get(id)).filter(menu => menu && menu.id !== "root")
  return menus.reverse().map(menu => menu.label).concat([item.label]).join(" › ")
}

// -------------------------------------------------------------------- search

// A name with . _ and - as spaces, as an item's haystack has it, so that
// power-profiles-daemon's name for a mode finds the mode by its words.
function spaced(value) {
  return String(value).replace(/[._-]+/g, " ")
}

// What a search reads of an item, made with it: its label, the last part of
// its id and its aliases, with . _ and - as spaces, as one text; and the
// words of its line, which match only whole. And what it opens.
function searchable(item) {
  item.haystack = [item.label, spaced(item.id.split(".").pop()), item.aliases.map(spaced).join(" ")].join(" ").toLowerCase()
  item.words = item.line.toLowerCase().split(/\s+/)
  item.destinations = destinationsOf(item.command, item.appId, item.exec)
  return item
}

// A label or a search without the ellipsis it ends in: "Restart…" says
// it asks first, and is still what "restart" names.
function bare(text) {
  return String(text).replace(/\s*(?:\u2026|\.\.\.)$/, "")
}

// How good a find is, lower first. Its tier: the label is the search,
// starts with it or holds it; the haystack has it at the start of a word,
// or inside one; the line has each of its words; last, a find that has
// some of the search's words only in a menu above it. A menu goes a little
// ahead within its tier and an app further, as the apps come after every
// entry of menu.jsonc, which a tie goes by. Then the shallower, then the
// earlier. "volume" is Sound's word, and only inside a word of an app's
// own ("subvolume"), which no app's lead may bring ahead of it.
function rank(item, wanted, terms, depth, throughMenus) {
  const label = bare(item.label).toLowerCase()
  // The search as typed and with . _ - as spaces, against the label as it is
  // and so spaced: a mode by its daemon's name is as good as its label, "wi-fi" Wi-Fi.
  const forms = Array.from(new Set([wanted, spaced(wanted)]))
  const labels = [label, spaced(label)]
  const inLabel = test => forms.some(form => labels.some(text => test(text, form)))
  const inHaystack = test => forms.some(form => test(item.haystack, form))
  const exact = inLabel((text, form) => text === form)
  const tiers = [
    [throughMenus, 90],
    [exact && item.parent !== "root", 0],
    [exact, 2],
    // An app whose name has the search as a word ("zen" in Zen Browser) is
    // as good as an exact label, such as Zen in a menu.
    [item.kind === "app" && forms.some(form => label.split(/\s+/).includes(form)), 0],
    [inLabel((text, form) => text.startsWith(form)), 10],
    [inLabel((text, form) => text.includes(form)), 30],
    [inHaystack((text, form) => (" " + text).includes(" " + form)), 40],
    [inHaystack((text, form) => text.includes(form)), 50],
    [terms.every(term => item.words.includes(term)), 60],
    [true, 80]
  ]
  const tier = tiers.find(([holds]) => holds)[1] - ({ menu: 2, app: 5 }[item.kind] || 0)
  return tier * 1000 + depth * 25 + item.order
}

// What the search <query> finds under the menu <menuId>: the menu's own
// items best first, then those deeper down best first, under a divider when
// there are both, each with the path of the menu it is in, and one row for
// each thing they open (oneEach). A menu whose when: said no keeps what is
// under it from the search too, down to the menu searched; an entry of
// search: false (Restart Now, under Restart…'s question) is never found,
// but only reached through its menu.
function searchRows(catalog, menuId, query, answers) {
  const wanted = bare(String(query).trim().toLowerCase())
  const terms = wanted.split(/\s+/).filter(Boolean)
  if (!terms.length) return []
  const near = [], deeper = []
  for (const item of catalog.items.values()) {
    const menus = above(catalog, item)
    if (item.id === "root" || item.unsearched || menuId !== "root" && !menus.includes(menuId)) continue
    const how = matched(catalog, item, menus, terms)
    if (!how) continue
    if (!shows(catalog, item, answers) || hiddenBetween(catalog, menus, menuId, answers)) continue
    const depth = menus.filter(id => id !== "root").length
    ;(item.parent === menuId ? near : deeper).push({ item: item, rank: rank(item, wanted, terms, depth, how === "menus"), path: pathOf(catalog, item) })
  }
  const best = (a, b) => a.rank - b.rank || a.path.localeCompare(b.path)
  const own = new Set(near)
  const finds = oneEach(near.sort(best).concat(deeper.sort(best)))
  const ownCount = finds.filter(find => own.has(find)).length
  const section = ownCount && ownCount < finds.length ? "deeper" : ""
  return finds.map((find, at) => listRow(find.item, answers, pathOf(catalog, catalog.items.get(find.item.parent)), at < ownCount ? "" : section))
}

// How the item has the search's terms: "own" when it has every one itself,
// "menus" when it has some and the menus above it (the root aside) the
// rest, as Shell under Restart a Service has "restart shell"; "" for
// neither. A term only the menus have is not enough: "restart" alone does
// not list every row under Restart a Service.
function matched(catalog, item, menus, terms) {
  const own = term => item.haystack.includes(term) || item.words.includes(term) || item.haystack.includes(spaced(term))
  if (terms.every(own)) return "own"
  if (!terms.some(own)) return ""
  const outer = menus.filter(id => id !== "root").map(id => catalog.items.get(id)).filter(Boolean)
  return terms.every(term => own(term) || outer.some(menu => menu.haystack.includes(term) || menu.haystack.includes(spaced(term)))) ? "menus" : ""
}

function hiddenBetween(catalog, menus, menuId, answers) {
  for (const id of menus) {
    const menu = catalog.items.get(id)
    if (id === menuId || !menu) return false
    if (menu.when && answers.when.get(id) === false) return true
  }
  return false
}

// ------------------------------------------------------ one row a place

// What an item opens, as keys that two items share when they open the same
// thing: "entry <id>" for the desktop entry it opens, by its ID in any case
// and without .desktop, as the App Center finds an app; and "runs <words>"
// for the command it runs. An app has both, its Exec for the command; an
// entry of menu.jsonc has its action's command, or the desktop entry that
// command opens by its ID (nova-launch -- <id>.desktop, gtk-launch <id>).
// The App Center's entry (nova apps store %u) and the menu's own App Center
// (nova apps store) run the same command. A menu opens nothing.
function destinationsOf(command, appId, exec) {
  const keys = []
  const entry = id => keys.push("entry " + String(id).replace(/\.desktop$/i, "").toLowerCase())
  if (appId) entry(appId)
  for (let words of [commandWords(command), execWords(exec)]) {
    // nova-launch -- <command> runs the command, in a scope of its own.
    if (words[0] === "nova-launch" && words[1] === "--") words = words.slice(2)
    if (words[0] === "gtk-launch" && words.length === 2) entry(words[1])
    else if (words.length === 1 && /^[^/]+\.desktop$/i.test(words[0])) entry(words[0])
    else if (words.length) keys.push("runs " + words.join("\n"))
  }
  return Array.from(new Set(keys))
}

// A command's words as it runs them: a word in quotes ("" or '') or with a
// \ is one word, without them, and a program in /usr/bin, /bin or
// /usr/local/bin is named without its folder.
const WORD = /(?:"(?:[^"\\]|\\[\s\S])*"|'[^']*'|\\[\s\S]|[^\s"'\\])+/g
const PART = /"((?:[^"\\]|\\[\s\S])*)"|'([^']*)'|\\([\s\S])|([^"'\\]+)/g

function commandWords(command) {
  const unquoted = word => word.replace(PART, (all, double, single, escaped, plain) =>
    double !== undefined ? double.replace(/\\([\s\S])/g, "$1") : single !== undefined ? single : escaped !== undefined ? escaped : plain)
  const words = (String(command || "").match(WORD) || []).map(unquoted)
  if (words.length) words[0] = words[0].replace(/^\/(?:usr\/(?:local\/)?)?bin\//, "")
  return words
}

// An Exec's words, as a command's, without its field codes (%u, %F...) and
// Flatpak's @@ marks, which only say where the files opened go.
function execWords(exec) {
  return commandWords(String(exec || "").replace(/%([%fFuUdDnNickvm])/g, (code, letter) => letter === "%" ? "%" : ""))
    .filter(word => !/^@@[a-z]?$/.test(word))
}

// The finds, in their order, without those that open what another one
// opens: of those, only the better one stays (better). A find is { item }.
function oneEach(finds) {
  const group = finds.map((find, at) => at)
  const head = at => group[at] === at ? at : (group[at] = head(group[at]))
  const first = new Map()
  finds.forEach((find, at) => {
    for (const key of find.item.destinations || []) {
      if (first.has(key)) group[head(at)] = head(first.get(key))
      else first.set(key, at)
    }
  })
  const kept = new Map()
  finds.forEach((find, at) => {
    const own = head(at)
    if (!kept.has(own) || better(find.item, finds[kept.get(own)].item)) kept.set(own, at)
  })
  return finds.filter((find, at) => kept.get(head(at)) === at)
}

// Whether <one> is a better row than <other>, which opens the same thing
// and comes before it in the list. First an app with an icon of its own
// (the App Center's entry, which a search shows with the line Apps under
// it, over the menu's own App Center, a glyph with no line); then the
// menu's own entry, over an app without an icon; then an app with a generic
// name, its line in the Apps menu. Else the one first in the list stays.
function better(one, other) {
  const tests = [item => item.kind === "app" && item.appIcon !== "", item => item.kind !== "app", item => item.line !== ""]
  for (const has of tests) {
    if (has(one) !== has(other)) return has(one)
  }
  return false
}

// ------------------------------------------------------------------- answers

// The answer to a sum (Calculator.answer), as the row that goes before a
// search's others, or none: the answer by a calculator, and Return copies it
// (Ctrl+Return opens the sum in the Calculator: Menu.qml).
function answerRows(answer) {
  if (!answer || !answer.label) return []
  return [{
    key: "answer", kind: "answer", glyph: "\u{F00EC}", appIcon: "", appId: "", label: answer.label,
    line: "", command: "wl-copy -- " + quoted(answer.copy), section: ""
  }]
}

// ----------------------------------------------------------- the list's rows

// A row of the list, as its model holds it: the item it is, what it does,
// and the line under it.
function listRow(item, answers, line, section) {
  return {
    key: item.id,
    kind: item.kind,
    glyph: item.icon,
    appIcon: item.appIcon || "",
    appId: item.appId || "",
    label: item.checked && answers.checked.get(item.id) ? item.label + " ✓" : item.label,
    line: line,
    command: item.command,
    section: section
  }
}

// The rows of the menu <menuId>, in the order of menu.jsonc; the apps by
// name, as DesktopEntries may list them in another order now, and one row
// for two entries of one program (oneEach). A menu of menu.jsonc keeps each
// of its entries, as its file lists them: Update has Nova and Firmware,
// which open the same page of Settings. An app's line shows under it once
// anything is typed, blanks too, which search nothing.
function menuRows(catalog, menuId, answers, lined) {
  const finds = (catalog.kids.get(menuId) || []).filter(item => shows(catalog, item, answers))
    .map(item => ({ item: item, row: listRow(item, answers, lined ? item.line : "", "") }))
  const name = find => find.row.label.toLowerCase()
  const key = find => find.row.key
  const byName = (a, b) => name(a) < name(b) ? -1 : name(a) > name(b) ? 1 : key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0
  return (menuId === "apps" ? oneEach(finds.sort(byName)) : finds).map(find => find.row)
}

// The chooser's rows: its options that hold <query> in the label or in the
// line under it. An option is "label", "glyph<TAB>label" or
// "glyph<TAB>label<TAB>line"; the glyph is drawn and never given back.
function choiceRows(options, query) {
  const wanted = String(query).trim().toLowerCase()
  const holds = row => row.label.toLowerCase().includes(wanted) || row.line.toLowerCase().includes(wanted)
  return options.map(option => {
    const parts = String(option || "").split("\t")
    const glyph = parts.length > 1 ? parts.shift() : ""
    const label = parts.shift()
    return { key: "", kind: "choice", glyph: glyph, appIcon: "", appId: "", label: label, line: parts.join("\t"), command: "", section: "" }
  }).filter(row => !wanted || holds(row))
}

// What makes a row the same row from one list to the next, for the window to
// keep it as it is typed into (MenuWindow.show): its key; for a chooser's
// options, which have none, the label and the line. A second row of the
// same is told apart by its count.
function rowIds(rows) {
  const seen = new Map()
  return rows.map(row => {
    const id = row.key ? "key\n" + row.key : "option\n" + row.label + "\t" + row.line
    const count = seen.get(id) || 0
    seen.set(id, count + 1)
    return count ? id + "\n" + count : id
  })
}

// --------------------------------------------------------- the list's height

// How tall the list is in <room>: all of it when it fits. When it does not,
// it ends size.peek into a row, never on a row's edge: the row cut short is
// what says there is more below. One cut above its first row's peek takes
// the room, never less than a row, which is also the height of no rows. A
// row is size.tall with a line under it and size.row without, size.gap
// apart, and size.divider more above the first of a search's deeper rows.
function listHeight(rows, room, size) {
  if (!rows.length) return size.row
  const ends = []
  rows.reduce((end, row, i) => {
    const divider = row.section && (i === 0 || rows[i - 1].section !== row.section) ? size.divider : 0
    ends.push((i === 0 ? 0 : end + size.gap) + divider + (row.line ? size.tall : size.row))
    return ends[i]
  }, 0)
  if (ends[ends.length - 1] <= room) return ends[ends.length - 1]
  let whole = ends.findIndex(end => end > room)
  while (whole > 1 && ends[whole - 1] + size.gap + size.peek > room) whole--
  return whole < 1 ? Math.max(room, size.row) : ends[whole - 1] + size.gap + size.peek
}

// ------------------------------------------------------- when: and checked:

// The guards about the shell's own state, which the shell answers itself,
// at once, rather than run a command that asks it over IPC or reads again
// what it has read: the guard as menu.jsonc writes it, and the fact that
// answers it (MenuSource's shellFacts). A guard written any other way runs
// in bash, as one about a fact the shell does not know just now does.
const SHELL_ANSWERS = new Map([
  ['[[ "$(nova-shell notifications dndState)" == on ]]', "doNotDisturb"],
  ["nova-caffeine armed", "caffeine"],
  ["nova-screentime enabled", "screenTime"],
  ['[[ "$(nova-bar transparent)" == on ]]', "transparentBar"],
  ["nova-session-pgrep -f '^gpu-screen-recorder'", "recording"]
])

// The answers known without bash: the guards about the shell's own state,
// from <facts> ({ doNotDisturb: true, ... }, a fact not known null), and the
// when: of an entry marked once (`"once": true`, what the computer is, which
// cannot change while it runs), which <kept> holds from the first run that
// asked it, a Map from the guard to its answer.
function knownAnswers(catalog, facts, kept) {
  const known = noAnswers()
  for (const item of catalog.items.values()) {
    for (const [into, test] of [[known.when, item.when], [known.checked, item.checked]]) {
      if (!test) continue
      const fact = facts ? facts[SHELL_ANSWERS.get(test.trim())] : undefined
      if (typeof fact === "boolean") into.set(item.id, fact)
      else if (into === known.when && item.once && kept && kept.has(test)) into.set(item.id, kept.get(test))
    }
  }
  return known
}

// <kept> with the answers of this run to the when: of each entry marked once
// that it asked: a new Map, kept for the session.
function keptOnce(catalog, answers, kept) {
  const next = new Map(kept || [])
  for (const item of catalog.items.values()) {
    if (item.once && item.when && answers.when.has(item.id) && !next.has(item.when)) next.set(item.when, answers.when.get(item.id))
  }
  return next
}

// <answers> with <known> laid over them.
function withKnown(answers, known) {
  const both = { when: new Map(answers.when), checked: new Map(answers.checked) }
  for (const [id, yes] of known.when) both.when.set(id, yes)
  for (const [id, yes] of known.checked) both.checked.set(id, yes)
  return both
}

function quoted(text) {
  return "'" + String(text).replace(/'/g, "'\\''") + "'"
}

// One bash script for every when: (w) and checked: (c) of the catalog that
// <known> (knownAnswers) does not answer, "" when there is none. Each guard
// runs by eval in a subshell of its own, so that one bash cannot read is a
// no for its own row alone, and one that exits, sets a variable or changes
// directory does so for itself. Each prints a line, "w1 <id>" or "w0 <id>":
// the id last, as it may hold anything. The menu opens on the last answers,
// so the time this takes is how long a row can be wrong.
function guardScript(catalog, known) {
  let guards = ""
  for (const item of catalog.items.values()) {
    for (const [tag, test, done] of [["w", item.when, known ? known.when : null], ["c", item.checked, known ? known.checked : null]]) {
      if (!test || (done && done.has(item.id))) continue
      const id = quoted(item.id)
      guards += "if ( eval " + quoted(test) + " ) >/dev/null 2>&1; then echo " + tag + "1 " + id + "; else echo " + tag + "0 " + id + "; fi\n"
    }
  }
  return guards
}

// The guard script's answers: { when, checked }, each a Map from an id to
// whether its guard said yes.
function readAnswers(printed) {
  const answers = noAnswers()
  for (const line of String(printed || "").split("\n")) {
    const into = { w: answers.when, c: answers.checked }[line[0]]
    if (into && /^.[01] /.test(line)) into.set(line.slice(3), line[1] === "1")
  }
  return answers
}

function noAnswers() {
  return { when: new Map(), checked: new Map() }
}
