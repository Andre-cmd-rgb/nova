.pragma library

// Keyboard & Mouse's rules, apart from its QML.

// xkb's layouts and their variants, from its list of them (evdev.lst), each
// { value, name }: "de" or "de:nodeadkeys", and "German (no dead keys)", by
// name. The list has a section a kind, headed "! layout", "! variant" and so
// on, and a line an entry: a layout's code and its name, or a variant's code,
// its layout's and its name ("  nodeadkeys      de: German (no dead keys)").
function layouts(listing) {
  const found = []
  let section = ""
  for (const line of String(listing || "").split("\n")) {
    const heading = /^! (\S+)/.exec(line)
    if (heading) {
      section = heading[1]
      continue
    }
    const entry = section === "layout" ? /^\s+(\S+)\s+(.*\S)/.exec(line)
      : section === "variant" ? /^\s+(\S+)\s+(\S+):\s+(.*\S)/.exec(line)
      : null
    // "custom" is a place for one made by hand, which draws and types nothing.
    if (!entry || entry[1] === "custom") continue
    if (section === "layout") found.push({ value: entry[1], name: entry[2] })
    else found.push({ value: entry[2] + ":" + entry[1], name: entry[3] })
  }
  return found.sort((a, b) => a.name.localeCompare(b.name))
}

// <value>'s name among <known>, or the value itself where xkb has none.
function nameOf(known, value) {
  const entry = (known || []).find(k => k.value === value)
  return entry ? entry.name : String(value || "")
}

// The layouts of <known> that <typed> finds, by a word of their name or by
// their code, but those <chosen> already; every one for nothing typed. The
// one whose code it is comes first, then its variants and those whose name
// starts with it: "fr" is Breton's too, and "de" is in "no dead keys".
function matching(known, typed, chosen) {
  const words = String(typed || "").toLowerCase().split(/\s+/).filter(w => w !== "")
  const rank = k => {
    const code = k.value.toLowerCase()
    if (words.length === 0 || code === words[0]) return 0
    return code.startsWith(words[0] + ":") || k.name.toLowerCase().startsWith(words.join(" ")) ? 1 : 2
  }
  const found = (known || []).filter(k => {
    if ((chosen || []).indexOf(k.value) >= 0) return false
    const name = k.name.toLowerCase()
    const code = k.value.toLowerCase()
    return words.every(w => name.indexOf(w) >= 0 || code === w || code.startsWith(w + ":"))
  })
  return [0, 1, 2].reduce((all, at) => all.concat(found.filter(k => rank(k) === at)), [])
}

// <list> with its entry at <index> moved <step> places, or taken out with a
// step of 0; the list as it was where the entry cannot go.
function moved(list, index, step) {
  const next = (list || []).slice()
  if (index < 0 || index >= next.length) return next
  const entry = next.splice(index, 1)[0]
  if (step === 0) return next
  const to = index + step
  if (to < 0 || to > next.length) return list.slice()
  next.splice(to, 0, entry)
  return next
}

// Whether <value> has no Latin letters, <nonLatin> being keyboard.lua's words
// for it: "ru", "us:rus", and "-rs:latin" for one that has them.
function withoutLatin(value, nonLatin) {
  const named = name => (nonLatin || []).indexOf(name) >= 0
  return (named(value.split(":")[0]) || named(value)) && !named("-" + value)
}

// <list> as Hyprland takes it (keyboard.lua's chosen): with a layout of
// <nonLatin> first, the US among them moved ahead of it, else a US put
// there; so that the page shows at once what it will have.
function ahead(list, nonLatin) {
  const next = (list || []).slice()
  if (next.length === 0 || !withoutLatin(next[0], nonLatin)) return next
  const us = next.findIndex(value => value.split(":")[0] === "us" && !withoutLatin(value, nonLatin))
  const first = us < 0 ? "us" : next.splice(us, 1)[0]
  return [first].concat(next)
}

// <list> with its entry at <index> moved or taken out, as moved() has it and
// Hyprland takes it; null where that leaves it as it is, as for the US ahead
// of a layout with no Latin letters.
function after(list, index, step, nonLatin) {
  const next = ahead(moved(list, index, step), nonLatin)
  return next.length === 0 || JSON.stringify(next) === JSON.stringify(list) ? null : next
}

// How many more layouts <list> takes, as ahead() has it: xkb takes four.
function room(list, nonLatin) {
  return 4 - ahead(list, nonLatin).length
}

// A choice among <offered>, and Custom for one set by hand in input.lua that
// is none of them.
function withCustom(offered, current) {
  return current === "other" ? offered.concat([{ value: "other", label: "Custom" }]) : offered
}

// The keys that go to the next layout.
function switches(current) {
  return withCustom([
    { value: "alts", label: "Left Alt + Right Alt" },
    { value: "alt-shift", label: "Alt + Shift" },
    { value: "ctrl-shift", label: "Ctrl + Shift" },
    { value: "none", label: "None" }
  ], current)
}

// What Caps Lock does.
function caps(current) {
  return withCustom([
    { value: "caps-lock", label: "Caps Lock" },
    { value: "ctrl", label: "Ctrl" },
    { value: "escape", label: "Escape" },
    { value: "compose", label: "Compose" },
    { value: "none", label: "Nothing" }
  ], current)
}

// The pointer's speed, -1 to 1, in words.
function speedText(speed) {
  const value = Math.round(Number(speed) * 10) / 10
  if (!value) return "Normal"
  return value < 0 ? "Slower" : "Faster"
}
