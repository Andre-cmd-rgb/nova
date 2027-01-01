.pragma library

// Settings' search. index() reads what each page says from the QML of its
// views, so nobody keeps a list: a `title` written as plain text is a
// section, a `label` a row, with its `detail` and the labels of the options
// it offers as words of its own. What is worked out as the page runs (a
// device's name) is not read; a view whose rows all come that way names a
// command that lists them (searchCommand). What else people call a section or
// a row is pages.json's `also`. find() lists what a search finds, and
// targetIn() is the row a result names on the page as it is drawn.

// ---- reading

// A QML file's words, strings and signs, without its comments; `fresh` for
// one that is the first on its line.
function tokens(text) {
  const next = /\/\/[^\n]*|\/\*[\s\S]*?\*\/|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\[\s\S])*`|[\w$]+(?:\.[\w$]+)*|\n|\S/g
  const regex = /\/(?:[^\/\\\[\n]|\\.|\[(?:[^\]\\\n]|\\.)*\])+\/\w*/y
  const out = []
  let fresh = true
  let m
  while ((m = next.exec(text)) !== null) {
    let said = m[0]
    if (said === "\n") fresh = true
    if (said === "\n" || said.startsWith("//") || said.startsWith("/*")) continue
    // A slash after a sign that opens a value starts a regular expression.
    if (said === "/" && out.length && /^(?:[(,=:\[!&|?{};>]|return)$/.test(out[out.length - 1].text)) {
      regex.lastIndex = m.index
      if (regex.test(text)) {
        next.lastIndex = regex.lastIndex
        said = "/./"
      }
    }
    out.push({ text: said, fresh: fresh })
    fresh = false
  }
  return out
}

// A QML file's first object, with those in it: {type, props (its plain
// text), options (the labels it offers), conditional (it says when it
// shows), children, parts (the file's inline components)}; null for no QML.
function outline(text) {
  const words = tokens(String(text || ""))
  let at = 0
  let root = null
  const borrowed = []
  const lists = {}

  const word = ahead => at + (ahead || 0) < words.length ? words[at + (ahead || 0)].text : ""
  const quoted = said => /^["'].*["']$/.test(said)
  const plain = said => said.slice(1, -1).replace(/\\u\{?([0-9a-fA-F]+)\}?/g, (all, hex) => String.fromCodePoint(parseInt(hex, 16))).replace(/\\(.)/g, "$1")
  const opens = said => said === "{" || said === "(" || said === "["
  const closes = said => said === "}" || said === ")" || said === "]"
  const isObject = () => /^(?:\w+\.)*[A-Z]\w*$/.test(word()) && (word(1) === "{" || (word(1) === "on" && word(3) === "{"))

  // Past the bracket that opens here, and all it holds.
  const past = () => {
    let depth = 0
    do {
      if (opens(word())) depth++
      else if (closes(word())) depth--
      at++
    } while (depth > 0 && at < words.length)
  }

  // Whether a value ends before the word here: at a line's end, unless
  // either side of it says that it goes on.
  const ended = () => {
    const said = word()
    if (said === "" || said === "}" || said === ";") return true
    return words[at].fresh && !/^[-+*\/%=<>&|?:,.!]$/.test(word(-1)) && !/^[-+*\/%=<>&|?:,.]$/.test(said)
  }

  function object() {
    const made = { type: word().split(".").pop(), props: {}, options: [], conditional: false, children: [], root: null }
    if (!root) {
      root = made
      root.parts = {}
    }
    made.root = root
    at += word(1) === "on" ? 4 : 2
    while (at < words.length && word() !== "}") statement(made)
    at++
    return made
  }

  function statement(owner) {
    if (isObject()) return owner.children.push(object())
    if (word() === "component") {
      const name = word(1)
      at += 3
      root.parts[name] = object()
      return
    }
    if (word() === "function") {
      while (at < words.length && word() !== "{") at++
      return past()
    }
    while (/^(?:readonly|required|default)$/.test(word())) at++
    if (word() === "property") {
      at += 2
      if (word() === "<") at += 3
    }
    const name = word()
    at++
    if (opens(word())) return past()
    if (word() !== ":") return
    at++
    if (isObject()) return owner.children.push(object())
    const from = at
    while (!ended()) {
      if (opens(word())) past()
      else at++
    }
    value(owner, name, words.slice(from, at).map(one => one.text))
  }

  function value(owner, name, said) {
    if (/(?:^|\.)on[A-Z]/.test(name)) return
    if (name === "visible") owner.conditional = said.join("") !== "true"
    else if (name === "searchCommand") owner.props[name] = said.filter(quoted).map(plain)
    else if (said.length === 1 && quoted(said[0])) owner.props[name] = plain(said[0])
    else if (said.length === 1 && name === "options") borrowed.push({ owner: owner, name: said[0].split(".").pop() })
    const labels = []
    for (let i = 0; i + 2 < said.length; i++) {
      if (said[i] === "label" && said[i + 1] === ":" && quoted(said[i + 2]) && /^[,}]$/.test(said[i + 3])) labels.push(plain(said[i + 2]))
    }
    if (labels.length) lists[name] = labels
    if (labels.length && name === "options") owner.options = labels
  }

  while (at < words.length && !isObject()) at++
  if (at === words.length) return null
  object()
  for (const one of borrowed) one.owner.options = lists[one.name] || []
  return root
}

// What the search looks through: each page's entries, by its id, and the
// commands its views name. <pages> is pages.json; <read> gives the text of
// the QML file of a type of Settings' own, "" for any other.
function index(pages, read) {
  const files = {}
  const file = type => {
    if (files[type] === undefined) files[type] = outline(read(type))
    return files[type]
  }

  // <object> with what its type, a file or an inline component, has.
  const whole = (object, depth) => {
    const base = depth > 8 ? null : (object.root && object.root.parts[object.type]) || file(object.type)
    if (!base || base === object) return Object.assign({ types: [object.type] }, object)
    const under = whole(base, depth + 1)
    return {
      types: [object.type].concat(under.types),
      props: Object.assign({}, under.props, object.props),
      options: under.options.concat(object.options),
      conditional: under.conditional || object.conditional,
      children: under.children.concat(object.children)
    }
  }

  const visit = (object, found, above, depth) => {
    const it = whole(object, 0)
    // A sheet is a question over the page, and so is a row that asks one or
    // says that there is nothing.
    if (depth > 20 || it.types.indexOf("SettingsSheet") >= 0) return
    const here = { section: above.section, holder: above.holder, conditional: above.conditional || it.conditional }
    const add = (kind, label) => {
      here.holder = { kind: kind, label: label, section: kind === "row" ? here.section : "", words: [], conditional: here.conditional }
      found.entries.push(here.holder)
    }
    if (it.props.searchCommand) found.commands.push(it.props.searchCommand)
    if (it.props.title) {
      add("section", it.props.title)
      here.section = it.props.title
    }
    if (it.props.label) {
      if (/\?$|^Not? /.test(it.props.label)) return
      add("row", it.props.label)
      if (it.props.detail) here.holder.words.push(it.props.detail)
    }
    if (here.holder) here.holder.words.push(...it.options)
    for (const child of it.children) visit(child, found, here, depth + 1)
  }

  const out = { pages: {}, commands: {} }
  for (const page of pages) {
    const found = { entries: [], commands: [] }
    for (const type of page.views) visit({ type: type, props: {}, options: [], conditional: false, children: [] }, found, { section: "", holder: null, conditional: false }, 0)
    for (const label in page.also || {}) {
      for (const entry of found.entries) if (folded(entry.label) === folded(label)) entry.also = page.also[label]
    }
    out.pages[page.id] = found.entries
    if (found.commands.length) out.commands[page.id] = found.commands
  }
  return out
}

// The rows in a page's command's answer: JSON, where each object with a
// label or a description is one, under its `section`.
function rowsOf(answer) {
  const rows = []
  const walk = value => {
    if (!value || typeof value !== "object") return
    const label = String(value.label || value.description || "").trim()
    const section = String(value.section || "")
    if (label && !rows.some(row => row.label === label && row.section === section)) {
      rows.push({ kind: "row", label: label, section: section, words: [], conditional: false })
    }
    for (const key in value) walk(value[key])
  }
  try {
    walk(JSON.parse(answer))
  } catch (notJson) {}
  return rows
}

// ---- finding

function folded(text) {
  return String(text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/['’]/g, "")
}

// The words of <text>, and a hyphened one without its hyphen: wi, fi, wifi.
function wordsOf(text) {
  const joined = folded(text).match(/[a-z0-9]+(?:-[a-z0-9]+)+/g) || []
  return folded(text).split(/[^a-z0-9]+/).filter(Boolean).concat(joined.map(word => word.replace(/-/g, "")))
}

function compact(text) {
  return folded(text).replace(/[^a-z0-9]+/g, "")
}

// Whether one of <words> starts with <term>, or with its stem: "scaling"
// finds Scale, "fonts" Font.
function has(words, term) {
  const stem = term.length >= 5 ? term.replace(/(?:ing|ed|es|e|s)$/, "") : term
  return words.some(word => word.startsWith(term) || (stem.length >= 4 && word.startsWith(stem)))
}

// A section's title as the list has it: NIGHT LIGHT as Night light, and a
// word that <forms> has in capitals of its own (DNS) as that.
function titled(title, forms) {
  if (/[a-z]/.test(title)) return title
  const said = title.split(" ").map(word => forms[word.toLowerCase()] || word.toLowerCase()).join(" ")
  return said.charAt(0).toUpperCase() + said.slice(1)
}

// The words <texts> write with a capital past the first letter, by their
// small letters: {dns: "DNS", "wi-fi": "Wi-Fi"}.
function capitalised(texts) {
  const forms = {}
  for (const text of texts) {
    if (!/[a-z]/.test(text)) continue
    for (const word of text.split(/[\s,.;:()]+/)) if (/^.+[A-Z]/.test(word) && !/[a-z]{2}[A-Z]/.test(word)) forms[word.toLowerCase()] = word
  }
  return forms
}

// Words around the thing looked for: "change the wallpaper".
const AROUND = /^(?:a|an|the|my|to|how|of|for|in|on|off|turn|change|set|choose|settings?)$/

// What a search for <query> finds on <pages>, as the sidebar lists it: for
// each page with something, a row for the page and one for each thing on it,
// {kind, page, icon, label, hint, target}; the pages with the best first.
// `best` is the row Return opens, -1 for none.
function find(read, pages, query) {
  const wanted = compact(query)
  const terms = folded(query).split(/[^a-z0-9]+/).filter(Boolean)
  const core = terms.filter(term => !AROUND.test(term))
  const holds = words => terms.every(term => has(words, term))
  if (!terms.length) return { rows: [], best: -1 }

  const groups = []
  for (const page of pages) {
    const name = wordsOf(page.label)
    const context = name.concat(...page.words.map(wordsOf))
    const rank = compact(page.label) === wanted ? 0
      : holds(name) ? (compact(page.label).startsWith(wanted) ? 1 : 2)
      : page.words.some(other => compact(other) === wanted) ? 2
      : holds(context) ? 3 : 99
    const hits = []
    for (const entry of read.pages[page.id] || []) {
      const own = wordsOf(entry.label)
      const also = entry.also || []
      const names = also.map(compact)
      const said = own.concat(...entry.words.concat(also).map(wordsOf))
      if (!terms.some(term => has(said, term)) || !holds(said.concat(context, wordsOf(entry.section)))) continue
      const label = compact(entry.label)
      // Another name is given to the one people mean by it: it comes before a
      // label elsewhere, also where the row may not show now.
      const hit = { entry: entry, hint: "", rank: names.indexOf(wanted) >= 0 ? 0.4 : label === wanted ? 1 : label.startsWith(wanted) ? 2
        : names.some(name => name.startsWith(wanted)) ? 2.4 : holds(own) ? 3 : holds(said) ? 4 : 6 }
      // The name, the option or the detail with a word that the label has not.
      if (!holds(own)) hit.hint = also.concat(entry.words).find(word => terms.some(term => !has(own, term) && has(wordsOf(word), term))) || ""
      // What may not show now comes after what always does.
      if (entry.conditional) hit.rank += 0.5
      hits.push(hit)
    }
    const shown = tidy(hits)
    if (rank < 99 || shown.length) groups.push({ page: page, rank: rank, hits: shown, best: Math.min(rank, ...shown.map(hit => hit.rank)) })
  }
  // Pages as good stay in the sidebar's order: QML's sort does not keep it.
  groups.forEach((group, i) => { group.at = i })
  groups.sort((a, b) => a.best - b.best || a.at - b.at)

  const rows = []
  let best = -1
  let bestRank = 99
  const list = (rank, row) => {
    if (rank < bestRank) {
      best = rows.length
      bestRank = rank
    }
    rows.push(row)
  }
  for (const group of groups) {
    list(group.rank, { kind: "page", page: group.page.id, icon: group.page.icon, label: group.page.label, hint: "", target: null })
    for (const hit of group.hits) {
      const entry = hit.entry
      list(hit.rank, {
        kind: entry.kind, page: group.page.id, icon: "",
        label: entry.kind === "section" ? titled(entry.label, read.forms) : entry.label,
        hint: hit.twin ? titled(entry.section, read.forms) : hit.hint,
        target: { kind: entry.kind, label: entry.label, section: entry.section }
      })
    }
  }
  if (!rows.length && core.length && core.length < terms.length) return find(read, pages, core.join(" "))
  return { rows: rows, best: best }
}

// A page's finds with each once: a row that two Lines show in turn, and a
// section with a row of its own name in it, which the row stands for. Twins,
// one label under two sections (Sound's Volume), say which is which.
function tidy(hits) {
  const row = (hit, label) => hit.entry.kind === "row" && folded(hit.entry.label) === folded(label)
  const kept = hits.filter((hit, i) => {
    const entry = hit.entry
    if (entry.kind === "section") return !hits.some(other => row(other, entry.label) && other.entry.section === entry.label)
    return !hits.slice(0, i).some(other => row(other, entry.label) && other.entry.section === entry.section)
  })
  for (const hit of kept) hit.twin = kept.some(other => other !== hit && row(hit, other.entry.label) && row(other, hit.entry.label))
  return kept
}

// ---- on a page

// The item that <target>, a result's, names on <page>, of those that show:
// a section by its title or a row by its label, in the section it was read
// in, else the first; null for none.
function targetIn(page, target) {
  let first = null
  let right = null
  const walk = (item, section) => {
    for (const child of item.children) {
      if (!child.visible) continue
      const title = typeof child.title === "string" ? child.title : ""
      if ((target.kind === "section" ? title : child.label) === target.label) {
        first = first || child
        if (target.kind === "section" || folded(section) === folded(target.section)) right = right || child
      }
      walk(child, title || section)
    }
  }
  walk(page, "")
  return right || first
}

// Puts what <item> holds in its place now, the innermost first: a Column
// does it once a frame, and a page just made has yet to be.
function layOut(item) {
  for (const child of item.children) layOut(child)
  if (typeof item.forceLayout === "function") item.forceLayout()
}
