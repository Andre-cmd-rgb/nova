// The emoji picker's search. emojis.json is a list of { e: an emoji, k: the
// words that find it }.

// Words as the search compares them. GitHub's names join words with "_"
// (heart_eyes) where Unicode's use "-" or a space: each finds the emoji.
function words(text) {
  return text.toLowerCase().replace(/(\w)-(?=\w)/g, "$1 ").replace(/_/g, " ")
}

// The list, its words made ready once rather than at every key.
function parse(text) {
  return JSON.parse(text).map(item => ({ e: item.e, k: words(item.k) }))
}

// Whether <needle> begins a word of <k>: "cat" does in "grinning cat", not in
// "intoxicated".
function startsWord(k, needle) {
  for (let at = k.indexOf(needle); at !== -1; at = k.indexOf(needle, at + 1)) {
    if (at === 0 || !/[a-z0-9\u00c0-\uffff]/.test(k.charAt(at - 1))) return true
  }
  return false
}

// The emoji that match <query>: those used last first, then those with a word
// it begins, then those with a word for each of its own, in any order, then
// those with them inside one, each in the list's order.
function search(emojis, query, used) {
  const needle = words(query.trim())
  const parts = needle.split(/\s+/)
  const starts = []
  const apart = []
  const inside = []
  for (const emoji of emojis) {
    if (startsWord(emoji.k, needle)) starts.push(emoji.e)
    else if (parts.every(part => startsWord(emoji.k, part))) apart.push(emoji.e)
    else if (parts.every(part => emoji.k.includes(part))) inside.push(emoji.e)
  }
  const found = starts.concat(apart, inside)
  // Not a Set of them: Qt searches one from its front for each it adds.
  const first = used.filter(emoji => found.includes(emoji))
  return first.concat(found.filter(emoji => !first.includes(emoji)))
}

// The emoji used last, newest first, in the file's <text>: 18, two rows.
function parseUsed(text) {
  try {
    const list = JSON.parse(text)
    return Array.isArray(list) ? list.filter(emoji => typeof emoji === "string").slice(0, 18) : []
  } catch (unreadable) {
    return []
  }
}

function usedNow(used, emoji) {
  return [emoji].concat(used.filter(old => old !== emoji)).slice(0, 18)
}
