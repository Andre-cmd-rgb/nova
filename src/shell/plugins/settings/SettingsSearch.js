.pragma library

// Settings' search: what each page says, read from the QML that draws it,
// and what a search for some words lists of it.
//
// Nothing here keeps a list of what is on a page. A page is the Component
// Panel.qml's Loader shows for it, and what it says is read from that
// Component, from the Settings files it uses, and from the files those use:
// a title given as plain text becomes a section, a label given as plain
// text a row, with the detail under it and the labels of the options it
// offers (a ButtonGroup's, written there or in a property it names) as words
// of its own. A Repeater's model of labels is a row each (About's). Words
// worked out as the page runs (a device's name, a network's) are not read:
// they are not a setting to look for; a page whose rows all come as it
// runs (Keyboard Shortcuts) names a command that lists them
// (searchCommand). A sheet (SettingsSheet, and a file built on one) is a
// question asked over a page, not part of it, and so is a row that asks one
// or says there is nothing ("Keep these display settings?", "No printers",
// "Not in use"). A row that says when it shows (visible:) is marked, as the
// page may not show it here or now. An inline component (component Kind:
// Section {) is read where it is used. A page's other words are its entry's
// aliases in menu.jsonc (settings.<page>), which the menu's search goes by
// too.
//
// index() reads the pages; find() lists what a search finds; targetIn()
// finds the row a result names on the page as it is drawn. index() runs
// ahead of time, not as Settings does: tools/settings-index writes what it
// reads to search-index.json, committed, which SettingsIndex.qml reads, and
// tests/qml/settings-search-test.qml fails while that file is not what
// index() reads from the pages now.

// ---------------------------------------------------------------- reading

// The keywords a regular expression may follow: return /x/.test(a).
const REGEX_AFTER = ["return", "typeof", "case", "in", "of", "instanceof", "new", "delete", "void",
  "throw", "yield", "await", "else", "do"]
// Those whose condition, in brackets, a statement follows: if (x) /x/.test(a).
const CONDITION_OF = ["if", "while", "for", "with"]

// <text> with every comment as spaces and the inside of every string,
// template and regular expression as spaces too, line breaks kept: the same
// length, so that a place in one is the same place in the other, and a
// brace, a quote or a // in a string or a comment is never read as code.
function skeleton(text) {
  const out = []
  const n = text.length
  const blank = part => part.indexOf("\n") < 0 ? " ".repeat(part.length) : part.replace(/[^\n]/g, " ")
  const space = c => c === " " || c === "\n" || c === "\t" || c === "\r"
  const special = /\/\/|\/\*|["'`/]/g
  const word = c => c === "_" || c === "$" || (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9")
  let i = 0
  // The last character of code that is not a space, and where it is: a /
  // after what ends a value (a name, a number, a ) or a ], a string)
  // divides; after anything else (an operator, an opening bracket, =>, a
  // keyword such as return, a block's }, the ) of an if's condition) it
  // starts a regular expression.
  let last = ""
  let lastAt = -1
  const wordBefore = (code, at) => {
    let j = at
    while (j >= 0 && word(code[j])) j--
    return code.slice(j + 1, at + 1)
  }
  // Whether the ) at <at> closes an if's, a while's, a for's or a with's
  // condition: found by its ( in the code read so far, its strings and
  // regular expressions already blanked.
  const closesCondition = at => {
    const code = out.join("")
    let depth = 0
    let j = at
    for (; j >= 0; j--) {
      if (code[j] === ")") depth++
      else if (code[j] === "(" && --depth === 0) break
    }
    j--
    while (j >= 0 && space(code[j])) j--
    return j >= 0 && CONDITION_OF.indexOf(wordBefore(code, j)) >= 0
  }
  const opens = () => {
    if (last === "" || last === "}") return true
    if (last === ")") return closesCondition(lastAt)
    if (!word(last)) return "]\"'`".indexOf(last) < 0
    return REGEX_AFTER.indexOf(wordBefore(text, lastAt)) >= 0
  }
  let m
  while ((m = special.exec(text)) !== null) {
    const at = m.index
    if (at > i) {
      out.push(text.slice(i, at))
      let k = at - 1
      while (k >= i && space(text[k])) k--
      if (k >= i) {
        last = text[k]
        lastAt = k
      }
    }
    const token = m[0]
    let stop
    if (token === "//" || token === "/*") {
      const end = token === "//" ? text.indexOf("\n", at) : text.indexOf("*/", at + 2)
      stop = end < 0 ? n : token === "//" ? end : end + 2
      out.push(blank(text.slice(at, stop)))
    } else if (token === "/" && !opens()) {
      out.push("/")
      last = "/"
      stop = at + 1
    } else {
      // A string, a template or a regular expression: its quotes kept, all
      // inside blanked; one its line ends before it closes ends there.
      let j = at + 1
      let inClass = false
      while (j < n) {
        const d = text[j]
        if (d === "\\") j++
        else if (token === "/" && d === "[") inClass = true
        else if (token === "/" && d === "]") inClass = false
        else if (d === token && !inClass) break
        else if (d === "\n" && token !== "`") break
        j++
      }
      j = Math.min(j, n)
      const closed = j < n && text[j] === token
      out.push(token, blank(text.slice(at + 1, j)), closed ? token : "")
      last = token
      stop = closed ? j + 1 : j
    }
    i = stop
    special.lastIndex = stop
  }
  if (i < n) out.push(text.slice(i))
  return out.join("")
}

// A string literal as the text it holds: "Wi-Fi", 'Wi-Fi', "\u{F042A}".
function literal(source) {
  const quote = source[0]
  let inner = source.slice(1, -1)
  if (quote === "'") inner = inner.replace(/\\'/g, "'").replace(/"/g, "\\\"")
  inner = inner.replace(/\\u\{([0-9a-fA-F]+)\}/g, (all, hex) => String.fromCodePoint(parseInt(hex, 16)))
  try {
    return JSON.parse("\"" + inner + "\"")
  } catch (notJson) {
    return inner
  }
}

// The objects of a QML file as a tree, under a root of no type. An object
// is { type, qualified, top, props, refs, conditional, labels, unread,
// children, definition, definitions }: the name before its brace (the last
// part of Commons.Foo, which is qualified); the file's outermost object it
// is in; its own
// properties set to one string or to a list of strings (and its id), by
// name; those set to a name alone (options: root.providers); whether it
// says when it shows (visible:, but for true); the label: strings in the
// JavaScript objects of its own properties, each with the property it is
// under ({ prop: "options", label: "Sleep" }); the label and title strings
// it does not take, each with why ({ label, why }: "worked out" for one
// added to something, "script" for one in a handler or a function); the
// objects inside it; the name it defines, for an inline component's body
// (component Kind: Section {); and, on the outermost object, those bodies
// by name.
function outline(text) {
  text = String(text || "")
  const bare = skeleton(text)
  const root = blank("", false, -1, bare.length, false, null)
  const stack = [root]
  const braces = /[{}]/g
  const isName = c => c === "_" || c === "." || (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9")
  let m
  while ((m = braces.exec(bare)) !== null) {
    const i = m.index
    if (m[0] === "{") {
      const parent = stack[stack.length - 1]
      // An object is a type's name and a brace (Line {, Commons.Foo {); any
      // other brace is script's (a function, an if, an object), and so is
      // all inside it.
      let type = ""
      let qualified = false
      let definition = null
      if (!parent.script) {
        let k = i - 1
        while (k >= 0 && (bare[k] === " " || bare[k] === "\n" || bare[k] === "\t" || bare[k] === "\r")) k--
        const end = k + 1
        while (k >= 0 && isName(bare[k])) k--
        const parts = bare.slice(k + 1, end).split(".")
        const last = parts[parts.length - 1]
        if (bare[k] !== "$" && last >= "A" && last < "[" && parts.every(part => /^[A-Za-z_]\w*$/.test(part))) {
          type = last
          qualified = parts.length > 1
          // An inline component, component Kind: Section {: a type of the
          // file's own, not an object on its page.
          const named = /\bcomponent\s+([A-Z]\w*)\s*:\s*$/.exec(bare.slice(Math.max(0, k - 80), k + 1))
          if (named && parent.top) definition = named[1]
        }
      }
      const block = blank(type, qualified, i, bare.length, !type, parent.top)
      if (!block.top && !block.script) block.top = block
      if (definition) {
        block.definition = definition
        parent.top.definitions[definition] = block
      }
      ;(block.script ? parent.blocks : parent.children).push(block)
      stack.push(block)
    } else if (stack.length > 1) {
      stack.pop().end = i
    }
  }
  read(root, text, bare)
  return root
}

// An object of outline() with nothing read into it yet.
function blank(type, qualified, start, end, script, top) {
  return {
    type: type, qualified: qualified, start: start, end: end, script: script, top: top,
    props: {}, refs: {}, conditional: false, labels: [], unread: [], children: [], blocks: [], definitions: {}
  }
}

// Fills in an object's props and labels, and its children's.
function read(object, text, bare) {
  const from = object.start + 1
  // Its own text: what is inside it, with what is inside its children and
  // its script as spaces, the same length.
  const inner = object.children.concat(object.blocks).sort((a, b) => a.start - b.start)
  const parts = []
  let at = from
  for (const part of inner) {
    // An object inside ends a statement, as a line does.
    parts.push(bare.slice(at, part.start), " ".repeat(part.end - part.start) + (part.script ? " " : ";"))
    at = part.end + 1
  }
  parts.push(bare.slice(at, object.end))
  const body = parts.join("")
  let m
  // name: at the start of a statement, a property declared with one too,
  // or a function.
  const starts = []
  const found = /(^|[\n;])[ \t]*(?:(?:readonly|required|default)[ \t]+)*(?:(?:property[ \t]+[\w<>.]+[ \t]+)?([a-z_]\w*)[ \t]*:|function[ \t]+\w+[ \t]*\()/g
  const value = /[ \t]*(["']|[a-z_]\w*)?/g
  const after = /[ \t\r]*([\n;]?)/g
  const statementEnd = /[\n;]/g
  while ((m = found.exec(body)) !== null) {
    const start = m.index + m[0].length
    starts.push({ name: m[2] || "function", at: from + start })
    if (!m[2]) continue
    value.lastIndex = start
    const given = value.exec(body)
    const first = given[1] || ""
    // What it is set to, to the end of its statement.
    statementEnd.lastIndex = start
    const stop = statementEnd.exec(body)
    const said = body.slice(start, stop ? stop.index : body.length).trim()
    if (m[2] === "visible" && said !== "true") object.conditional = true
    if (first === "\"" || first === "'") {
      const open = start + given[0].length - 1
      const close = body.indexOf(first, open + 1)
      if (close < 0) continue
      after.lastIndex = close + 1
      const tail = after.exec(body)
      const value = literal(text.slice(from + open, from + close + 1))
      if (tail[1] || tail.index + tail[0].length === body.length) object.props[m[2]] = value
      else if (m[2] === "label" || m[2] === "title") object.unread.push({ label: value, why: "worked out" })
    } else if (/^[A-Za-z_][\w.]*$/.test(said)) {
      if (m[2] === "id") object.props.id = said
      else object.refs[m[2]] = said
    } else if (said[0] === "[" && said[said.length - 1] === "]") {
      // A list of strings, as a command is written.
      try {
        const open = body.indexOf("[", start)
        const list = JSON.parse(text.slice(from + open, from + open + said.length))
        if (Array.isArray(list) && list.every(item => typeof item === "string")) object.props[m[2]] = list
      } catch (notAList) {}
    }
  }
  // The label: strings in the script under each property; a handler's or
  // a function's say nothing on the page, and a label worked out from
  // something else is left out.
  const labels = /\blabel\s*:\s*(["'])/g
  const ends = /\s*([,}\]]?)/g
  let under = -1
  for (const block of object.blocks) {
    while (under + 1 < starts.length && starts[under + 1].at <= block.start) under++
    const prop = under >= 0 ? starts[under].name : ""
    const script = prop === "function" || /^on[A-Z]/.test(prop)
    const span = bare.slice(block.start, block.end + 1)
    if (span.indexOf("label") < 0) continue
    labels.lastIndex = 0
    while ((m = labels.exec(span)) !== null) {
      const open = m.index + m[0].length - 1
      const close = span.indexOf(m[1], open + 1)
      if (close < 0) break
      ends.lastIndex = close + 1
      const label = literal(text.substr(block.start + open, close + 1 - open))
      if (script) object.unread.push({ label: label, why: "script" })
      else if (ends.exec(span)[1]) object.labels.push({ prop: prop, label: label })
      else object.unread.push({ label: label, why: "worked out" })
    }
  }
  for (const child of object.children) read(child, text, bare)
}

// ---------------------------------------------------------------- the index

// What each page says: { pages, commands, unread }.
//
// pages: by the page's id, its entries in the page's order. An entry is
// { kind, label, section, words, conditional }: kind "section" or "row";
// label its title or label as written; section the title of the section
// it is in ("" for none); words what else it says (its detail, the labels
// of the options it offers); conditional whether it, or what it is in,
// says when it shows (visible:), so that the page may not show it here or
// now.
//
// commands: by the page's id, the commands its views name for rows that
// come only as the page runs (searchCommand: ["nova-shortcuts", "--json"]),
// which SettingsIndex runs, and rowsOf() reads.
//
// unread: the label and title strings the pages' files hold that are not
// in an entry, each with why: "sheet" (a question asked over a page),
// "message" (a row that asks one, or says there is nothing), "worked out"
// (one added to something), "script" (in a handler or a function),
// "overridden" (a file's own, which the page sets again), "no row" (an
// option in no row or section, as a range's Today and Week).
//
// <panel> is Panel.qml's text; read(type) gives the text of <type>.qml in
// Settings' folder, or "" for a type that has none there (Text, Toggle).
function index(panel, readType) {
  const files = new Map()
  const fileOf = type => {
    if (!files.has(type)) {
      const text = readType(type)
      const top = text ? outline(text).children[0] : null
      files.set(type, top || null)
    }
    return files.get(type)
  }
  const unread = []
  // An object with what its type's file adds: its types, outermost last;
  // its props and refs over the file's (a title or a label the file writes
  // and the object sets again is unread, "overridden"); whether either says
  // when it shows; the file's labels and children, then its own.
  // <seen> holds the types being read, which a file that uses its own type,
  // or one that uses it, is not read again for. A type is a Settings file,
  // or an inline component of the file the object is in.
  const expand = (object, seen) => {
    const file = object.qualified || seen.has(object.type) ? null
      : fileOf(object.type) || (object.top && object.top.definitions[object.type]) || null
    if (!file) return object.types ? object : Object.assign({ types: [object.type] }, object)
    const inner = expand(file, new Set(seen).add(object.type))
    for (const key of ["title", "label"]) {
      if (inner.props[key] && key in object.props) unread.push({ label: inner.props[key], why: "overridden" })
    }
    return {
      types: [object.type].concat(inner.types),
      top: object.top,
      props: Object.assign({}, inner.props, object.props),
      refs: Object.assign({}, inner.refs, object.refs),
      conditional: object.conditional || inner.conditional,
      labels: inner.labels.concat(object.labels),
      unread: inner.unread.concat(object.unread),
      children: inner.children.concat(object.children)
    }
  }
  // The types <whole> is read through, added to <seen>, for what is in it.
  const within = (seen, whole) => whole.types.reduce((all, type) => all.add(type), new Set(seen))
  // Every string of <object> and what is in it, as unread for <why>.
  const leave = (object, why, seen) => {
    const whole = expand(object, seen)
    for (const key of ["title", "label"]) {
      if (typeof whole.props[key] === "string") unread.push({ label: whole.props[key], why: why })
    }
    for (const found of whole.labels) unread.push({ label: found.label, why: why })
    for (const found of whole.unread) unread.push({ label: found.label, why: why })
    for (const child of whole.children) if (!child.definition) leave(child, why, within(seen, whole))
  }

  const visit = (object, at, entries, commands, seen) => {
    const whole = expand(object, seen)
    if (whole.types.indexOf("SettingsSheet") >= 0) return leave(object, "sheet", seen)
    const props = whole.props
    const conditional = at.conditional || whole.conditional
    let here = at
    if (Array.isArray(props.searchCommand)) commands.push(props.searchCommand)
    for (const found of whole.unread) unread.push(found)
    if (typeof props.title === "string" && props.title.trim()) {
      const section = { kind: "section", label: props.title.trim(), section: "", words: [], conditional: conditional }
      entries.push(section)
      here = { section: section, row: null, conditional: conditional }
    }
    if (typeof props.label === "string" && props.label.trim()) {
      if (/\?$|^Not?\s/.test(props.label.trim())) return leave(object, "message", seen)
      const row = { kind: "row", label: props.label.trim(), section: here.section ? here.section.label : "", words: [], conditional: conditional }
      if (typeof props.detail === "string" && props.detail.trim()) row.words.push(props.detail.trim())
      entries.push(row)
      here = { section: here.section, row: row, conditional: conditional }
    } else if (conditional !== here.conditional) {
      here = { section: here.section, row: here.row, conditional: conditional }
    }
    const holder = here.row || here.section
    // The options it offers: written in it, or in a property of its file
    // that it names (options: root.providers).
    const offered = whole.labels.slice()
    const named = /^(?:\w+\.)?(\w+)$/.exec(whole.refs.options || "")
    if (named && whole.top) offered.push(...whole.top.labels.filter(found => found.prop === named[1]))
    for (const found of offered) {
      if (!found.label.trim()) continue
      // A model's labels are rows a delegate draws; any other's are what a
      // row offers.
      if (found.prop === "model") entries.push({ kind: "row", label: found.label.trim(), section: here.section ? here.section.label : "", words: [], conditional: conditional })
      else if (holder) holder.words.push(found.label.trim())
      else if (found.prop === "options") unread.push({ label: found.label, why: "no row" })
    }
    for (const child of whole.children) if (!child.definition) visit(child, here, entries, commands, within(seen, whole))
  }

  const top = outline(panel)
  const objects = []
  const gather = object => {
    for (const child of object.children) {
      objects.push(child)
      gather(child)
    }
  }
  gather(top)
  const components = new Map()
  for (const object of objects) {
    if (object.type === "Component" && object.props.id) components.set(object.props.id, object)
  }
  // The page Loader's switch: case "wifi": return wifiPage, and the default.
  const text = String(panel || "")
  const cases = new Map()
  let m
  const found = /case\s+"([^"]+)"\s*:\s*return\s+(\w+)/g
  while ((m = found.exec(text)) !== null) cases.set(m[1], m[2])
  const fallback = (text.match(/default\s*:\s*return\s+(\w+)/) || [])[1] || ""

  const pages = {}
  const commands = {}
  const start = { section: null, row: null, conditional: false }
  for (const id of pageIds(text)) {
    const component = components.get(cases.has(id) ? cases.get(id) : fallback)
    const entries = []
    const asked = []
    // The Page in the Component: its title is the page's, not a section.
    for (const page of component ? component.children : []) {
      const whole = expand(page, new Set())
      for (const child of whole.children) if (!child.definition) visit(child, start, entries, asked, within(new Set(), whole))
    }
    pages[id] = entries
    if (asked.length) commands[id] = asked
  }
  return { pages: pages, commands: commands, unread: unread }
}

// The rows a page's searchCommand answers with: every object in its JSON
// with a label (or a description) is a row, in its section, if it says
// one; none for an answer that is not JSON.
function rowsOf(answer) {
  let read
  try {
    read = JSON.parse(String(answer || ""))
  } catch (notJson) {
    return []
  }
  const rows = []
  const seen = new Set()
  const walk = value => {
    if (Array.isArray(value)) return value.forEach(walk)
    if (!value || typeof value !== "object") return
    const label = typeof value.label === "string" ? value.label : typeof value.description === "string" ? value.description : ""
    const section = typeof value.section === "string" ? value.section : ""
    if (label.trim() && !seen.has(section + "\n" + label)) {
      seen.add(section + "\n" + label)
      rows.push({ kind: "row", label: label.trim(), section: section, words: [], conditional: false })
    }
    for (const key in value) {
      if (value[key] && typeof value[key] === "object") walk(value[key])
    }
  }
  walk(read)
  return rows
}

// The ids of the pages in Panel.qml's allPages, in its order.
function pageIds(panel) {
  const list = (String(panel || "").match(/\ballPages\s*:\s*\[([\s\S]*?)\n\s*\]/) || [])[1] || ""
  const ids = []
  const found = /\{\s*id:\s*"([^"]+)"/g
  let m
  while ((m = found.exec(list)) !== null) ids.push(m[1])
  return ids
}

// Each page's other words, by its id: the aliases of its entry in the menu,
// settings.<id>, from MenuModel's catalog.
function keywordsOf(catalog) {
  const words = {}
  for (const [id, item] of catalog.items) {
    if (id.indexOf("settings.") === 0 && item.parent === "settings") words[id.slice(9)] = item.aliases.slice()
  }
  return words
}

// ---------------------------------------------------------------- searching

// A text folded for comparing: lower case, without accents.
function folded(text) {
  return String(text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
}

// The words of a text: its letters and digits, and the ones a hyphen joins
// taken whole too, so that "Wi-Fi" is wi, fi and wifi; an apostrophe joins
// as it is dropped (can't, cant).
function wordsOf(text) {
  const plain = folded(text).replace(/['’]/g, "")
  const words = plain.split(/[^a-z0-9]+/).filter(Boolean)
  for (const joined of plain.match(/[a-z0-9]+(?:-[a-z0-9]+)+/g) || []) words.push(joined.replace(/-/g, ""))
  return words
}

// The words of a search: as wordsOf(), without the joined ones ("wi-fi" is
// wi and fi, each of which Wi-Fi has).
function termsOf(query) {
  return folded(query).replace(/['’]/g, "").split(/[^a-z0-9]+/).filter(Boolean)
}

// A text with nothing but its letters and digits, to say whether two are
// the same name: "wifi" is Wi-Fi, "keyboard mouse" Keyboard & Mouse.
function compact(text) {
  return folded(text).replace(/[^a-z0-9]+/g, "")
}

// Whether a word of a search starts a word of a text, the search's word
// without its ending too, so that "charge" finds charging and "displays"
// display.
function starts(word, term) {
  if (word.indexOf(term) === 0) return true
  const stem = term.length >= 5 ? term.replace(/(?:ing|ed|es|e|s)$/, "") : term
  return stem.length >= 4 && stem !== term && word.indexOf(stem) === 0
}

// Whether <words> has a word <term> starts.
function has(words, term) {
  return words.some(word => starts(word, term))
}

// Whether every one of <terms> starts one of <words>.
function holds(words, terms) {
  return terms.every(term => has(words, term))
}

// A section's title as a result shows it: one in capitals in the case of a
// sentence ("CHARGE LIMIT", Charge limit), its words that some other text
// writes with capitals inside them as that one does ("WI-FI BAND", Wi-Fi
// band; "CUSTOM DNS", Custom DNS); a title of one short word stays (PIN).
function titled(title, forms) {
  if (/[a-z]/.test(title)) return title
  const words = title.split(/\s+/)
  if (words.length === 1 && title.length <= 3) return title
  const said = words.map(word => forms[word.toLowerCase()] || word.toLowerCase()).join(" ")
  return said.charAt(0).toUpperCase() + said.slice(1)
}

// The words written with a capital after their first letter (Wi-Fi, DNS,
// GPU) in <texts>, by their lower case; a text all in capitals (a title)
// says nothing of its words.
function capitalised(texts) {
  const forms = {}
  for (const text of texts) {
    if (!/[a-z]/.test(text)) continue
    for (const word of String(text || "").split(/[\s,.;:()]+/)) {
      if (word.length > 1 && /[A-Z]/.test(word.slice(1)) && !/[a-z]{2}[A-Z]/.test(word)) forms[word.toLowerCase()] = word
    }
  }
  return forms
}

// An entry's words as find() compares them, worked out at the first search
// and kept with it: its label compacted, its label's words, those with its
// other words', and its section's.
function wordsOfEntry(entry) {
  if (!entry.known) {
    const own = wordsOf(entry.label)
    entry.known = {
      label: compact(entry.label),
      own: own,
      said: own.concat([].concat.apply([], entry.words.map(wordsOf))),
      section: wordsOf(entry.section)
    }
  }
  return entry.known
}

// What a search for <query> lists: { rows, best }. For each page it finds,
// best first, a row for the page, then a row for each section and row
// found on it, in the page's order. A row of the list is
// { kind: "page" | "section" | "row", page, icon, label, hint, target }:
// label is what it shows, hint a line under it (the section, between two
// rows of one name; the option or detail that matched), target what
// targetIn() looks for ({ kind, label, section } as the page writes them;
// null for a page). best is the index of the row the search found best.
//
// <read> is what SettingsIndex read: { pages, keywords, forms }, what
// index() read of each page, each page's other words (keywordsOf()) and the
// words some text writes with capitals (capitalised()); <pages> the pages
// to search, in the sidebar's order, { id, label, icon }.
function find(read, pages, query) {
  const index = (read && read.pages) || {}
  const keywords = (read && read.keywords) || {}
  const forms = (read && read.forms) || {}
  const terms = termsOf(query)
  const wanted = compact(query)
  if (!terms.length) return { rows: [], best: -1 }
  const groups = []
  pages.forEach((page, order) => {
    const others = keywords[page.id] || []
    const name = compact(page.label)
    const nameWords = wordsOf(page.label)
    const otherWords = [].concat.apply([], others.map(wordsOf))
    // The page itself: by its name, else by its other words.
    let pageRank = -1
    if (name === wanted) pageRank = 0
    else if (name.indexOf(wanted) === 0 && holds(nameWords, terms)) pageRank = 1
    else if (holds(nameWords, terms)) pageRank = 2
    else if (others.some(other => compact(other) === wanted)) pageRank = 2
    else if (holds(nameWords.concat(otherWords), terms)) pageRank = 3
    const context = nameWords.concat(otherWords)
    const hits = []
    for (const entry of index[page.id] || []) {
      const known = wordsOfEntry(entry)
      const label = known.label
      const own = known.own
      const said = known.said
      const around = context.concat(known.section)
      // Every word its own, or some its own and the rest the section's or
      // the page's: "battery limit" finds Battery's Limit charging, and
      // "battery" alone none of Battery's rows but those that say it.
      if (!terms.some(term => has(said, term))) continue
      if (!holds(said.concat(around), terms)) continue
      let rank = 6
      if (label === wanted) rank = 1
      else if (label.indexOf(wanted) === 0) rank = 2
      else if (holds(own, terms)) rank = 3
      else if (holds(said, terms)) rank = 4
      // The option or the detail that has a word the label does not.
      let hint = ""
      if (rank >= 4) {
        const missing = terms.filter(term => !has(own, term))
        hint = entry.words.find(word => missing.some(term => has(wordsOf(word), term))) || ""
      }
      // One the page may not show here or now comes after one it always
      // shows.
      if (entry.conditional) rank += 0.5
      hits.push({ entry: entry, rank: rank, hint: hint })
    }
    if (pageRank < 0 && !hits.length) return
    groups.push({ page: page, order: order, pageRank: pageRank, hits: tidy(hits) })
  })
  const bestOf = group => Math.min(group.pageRank < 0 ? 99 : group.pageRank, ...group.hits.map(hit => hit.rank))
  groups.sort((a, b) => bestOf(a) - bestOf(b) || a.order - b.order)

  const rows = []
  let best = -1
  let bestRank = 99
  for (const group of groups) {
    const page = group.page
    if (group.pageRank >= 0 && group.pageRank < bestRank) { best = rows.length; bestRank = group.pageRank }
    rows.push({ kind: "page", page: page.id, icon: page.icon || "", label: page.label, hint: "", target: null })
    for (const hit of group.hits) {
      const entry = hit.entry
      if (hit.rank < bestRank) { best = rows.length; bestRank = hit.rank }
      rows.push({
        kind: entry.kind, page: page.id, icon: "",
        label: entry.kind === "section" ? titled(entry.label, forms) : entry.label,
        hint: hit.hint ? hit.hint : hit.twin && entry.section ? titled(entry.section, forms) : "",
        target: { kind: entry.kind, label: entry.label, section: entry.section }
      })
    }
  }
  return { rows: rows, best: best }
}

// A page's finds as a list shows them: a row once under its section (two
// Lines of one label shown in turn), a section left out where a row in it
// has its name (Night Light's switch, under NIGHT LIGHT), and twins (one
// label under two sections, Sound's Volume) marked so that each says which.
function tidy(hits) {
  const kept = []
  const seen = new Set()
  for (const hit of hits) {
    const entry = hit.entry
    const key = entry.kind + "\n" + folded(entry.label) + "\n" + entry.section
    if (seen.has(key)) continue
    if (entry.kind === "section" && hits.some(other => other.entry.kind === "row" && other.entry.section === entry.label && folded(other.entry.label) === folded(entry.label))) continue
    seen.add(key)
    kept.push(hit)
  }
  for (const hit of kept) {
    hit.twin = hit.entry.kind === "row" && kept.some(other => other !== hit && other.entry.kind === "row" && folded(other.entry.label) === folded(hit.entry.label))
  }
  return kept
}

// ---------------------------------------------------------------- on a page

// The item a result names on <page>, the page as it is drawn: a section by
// its title, a row by its label, among those shown; of several, the one
// under the section the result was read in (Sound's two Volumes; a section
// a command named in another case, Windows for WINDOWS, too), else the
// first. null when the page shows none (a row this computer has no use for).
function targetIn(page, target) {
  if (!page || !target) return null
  let first = null
  let under = null
  const walk = (item, section) => {
    for (const child of item.children || []) {
      if (!child || !child.visible) continue
      const title = typeof child.title === "string" ? child.title : ""
      const named = target.kind === "section" ? title : typeof child.label === "string" ? child.label : ""
      if (named === target.label) {
        if (!first) first = child
        if (!under && (folded(section) === folded(target.section) || target.kind === "section")) under = child
      }
      walk(child, title || section)
    }
  }
  walk(page, "")
  return under || first
}

// Lays out <item> and what is in it now, the innermost first, rather than
// at the next frame: a Column places its children once a frame, and a page
// just made has yet to be.
function layOut(item) {
  if (!item) return
  for (const child of item.children || []) layOut(child)
  if (typeof item.forceLayout === "function") item.forceLayout()
}
