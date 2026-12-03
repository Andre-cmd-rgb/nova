.pragma library
// Finding a choice in a long list as it is typed (PickSheet): a time zone,
// a language, a region. A choice is { value, name, detail }.

// <text> as a search sees it: in lower case, without accents, and _ as a
// space: "São_Paulo" is "sao paulo".
function fold(text) {
  return String(text || "").normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/_/g, " ").toLowerCase()
}

// The choices with every word of <query> in their name, detail or value; the
// ones whose name begins with it first, each kept in its order.
function matching(choices, query) {
  const words = fold(query).split(/\s+/).filter(Boolean)
  const list = choices || []
  if (words.length === 0) return list
  const start = words.join(" ")
  const first = [], rest = []
  for (let i = 0; i < list.length; i++) {
    const choice = list[i]
    const name = fold(choice.name)
    const all = name + " " + fold(choice.detail) + " " + fold(choice.value)
    if (!words.every(function (word) { return all.indexOf(word) >= 0 })) continue
    if (name.indexOf(start) === 0) first.push(choice)
    else rest.push(choice)
  }
  return first.concat(rest)
}

// Where <value> is among <choices>; 0 where it is not, the first.
function indexOf(choices, value) {
  const list = choices || []
  for (let i = 0; i < list.length; i++) if (list[i].value === value) return i
  return 0
}
