// A question for the card (PromptCard.qml), and the lines a duty of
// nova-sessiond and the card send each other
// (src/session/daemon/src/prompt.rs), one of JSON at a time:
//
//   duty   {"type":"ask", …}   {"type":"wrong","text":…}   {"type":"done"}
//   card   {"type":"answer","values":{"<id>":"…"}}   {"type":"cancel"}
//
// An ask has, all optional: a "glyph" by name, a "title", a "text", "from"
// (the app that asks), a "code" to compare, "fields" ({id, label, secret,
// value}), "choices" ({id, label, detail, glyph, section, window}, the last a
// window's address in Hyprland, for its picture) and the "chosen" one's id,
// "toggles" ({id, label, value}), and its answers' words, "accept" and
// "cancel"; without "accept" it only waits, with Cancel. <grants> says that
// the answer gives an app something: no choice is chosen then until the person
// picks it. In the answer's values a choice is "choice", and a toggle "true"
// or "false".

.pragma library

var glyphs = {
  drive: "\u{F02CA}",
  bluetooth: "\u{F00AF}",
  network: "\u{F05A9}",
  printer: "\u{F042A}",
  keyring: "\u{F0306}",
  key: "\u{F030B}",
  share: "\u{F1483}",
  picture: "\u{F02E9}",
  app: "\u{F03D3}",
  monitor: "\u{F0379}",
  window: "\u{F05B2}",
  region: "\u{F0489}"
}
var padlock = "\u{F023}"

// A device, a file and an app name themselves, and their names are in these
// words: no mark in one turns the letters round.
function text(value, longest) {
  return typeof value === "string" ? value.replace(/[\u202a-\u202e\u2066-\u2069]/g, "").slice(0, longest) : ""
}

// The same on one line: no name makes a line of its own ("Asked by Nova").
function oneLine(value, longest) {
  return text(value, longest).replace(/[\s\x00-\x1f\x7f-\x9f]+/g, " ").trim()
}

// <make> of each item of <list> that has an id no other before it has, <most>
// at the most.
function items(list, most, make) {
  const found = []
  for (const item of Array.isArray(list) ? list : []) {
    if (found.length === most || typeof item?.id !== "string" || item.id === "") continue
    if (!found.some(other => other.id === item.id)) found.push(Object.assign({ id: item.id }, make(item)))
  }
  return found
}

// <raw> with only what the card knows, and every part of it there. A question
// that gives an app something has no fields: what is typed in one does not
// hold it longer.
function question(raw) {
  const grants = raw.grants === true
  const fields = grants ? [] : items(raw.fields, 3, field => ({
    label: oneLine(field.label, 80), secret: field.secret === true, value: text(field.value, 300)
  }))
  const choices = items(raw.choices, 64, choice => ({
    label: oneLine(choice.label, 120), detail: oneLine(choice.detail, 120),
    glyph: glyphs[choice.glyph] || "", section: oneLine(choice.section, 40),
    window: /^[0-9a-f]+$/.test(choice.window) ? choice.window : ""
  }))
  const from = oneLine(raw.from, 200)
  return {
    glyph: glyphs[raw.glyph] || padlock,
    title: oneLine(raw.title, 200),
    text: text(raw.text, 600),
    from: from ? "Asked by " + from : "",
    code: oneLine(raw.code, 20),
    fields: fields,
    choices: choices,
    chosen: grants ? "" : (choices.find(choice => choice.id === raw.chosen) || choices[0])?.id ?? "",
    toggles: items(raw.toggles, 2, toggle => ({ label: oneLine(toggle.label, 120), value: toggle.value === true })),
    accept: oneLine(raw.accept, 40) || (fields.length > 0 ? "OK" : ""),
    cancel: oneLine(raw.cancel, 40) || "Cancel",
    grants: grants
  }
}

// A duty's line: its type, and an ask's question or what was wrong; null for
// one the card does not know.
function parse(line) {
  let said
  try {
    said = JSON.parse(line)
  } catch (e) {
    return null
  }
  switch (said?.type) {
  case "ask": return { type: "ask", question: question(said) }
  case "wrong": return { type: "wrong", text: oneLine(said.text, 300) || "Wrong" }
  case "done": return { type: "done" }
  }
  return null
}

// What answers <question>: each field's text, the choice, and how each
// switch is.
function answerLine(question, texts, choice, states) {
  const values = {}
  question.fields.forEach((field, i) => { values[field.id] = texts[i] })
  if (choice) values.choice = choice
  question.toggles.forEach((toggle, i) => { values[toggle.id] = String(states[i]) })
  return JSON.stringify({ type: "answer", values: values }) + "\n"
}

var cancelLine = '{"type":"cancel"}\n'
