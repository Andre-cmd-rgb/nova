.pragma library
.import "Ago.js" as Ago

// What Privacy shows, from what is in use (Commons/Privacy.qml) and from
// `nova privacy --json`: {store, apps: [{id, flatpak, direct, permissions}],
// location}. A permission's answer is "yes", "no" or "ask"; what an app has
// without asking (<direct>) is true or false.

const KINDS = { camera: "camera", microphone: "microphone", screen: "screen" }

// What a sandboxed app can have: its name, its switch's label, and its word in
// a sentence where that is another.
const ASKED = [
  ["camera", "Camera"], ["microphone", "Microphone"], ["location", "Location"], ["screenshot", "Screenshots"],
  ["notifications", "Notifications"], ["background", "Running in the background"], ["wallpaper", "Changing the wallpaper"]
]
const DIRECT = [
  ["network", "Internet"], ["files", "All your files"], ["devices", "Camera and other devices", "camera"], ["sound", "Microphone and sound", "microphone"]
]

// "Camera, microphone and screen"
function sentence(words) {
  const text = words.length > 1 ? words.slice(0, -1).join(", ") + " and " + words[words.length - 1] : words.join("")
  return text.charAt(0).toUpperCase() + text.slice(1)
}

// A row for each app that uses the camera, the microphone or the screen, and
// then for each that did: {key, name, icon, now, detail, when}. <using> is
// Privacy's rows by kind; <recent>, [{kind, key, name, icon, until}].
function uses(using, recent, now) {
  const rows = []
  const row = one => {
    let found = rows.find(other => other.key === one.key)
    if (!found) {
      found = { key: one.key, name: one.name, icon: one.icon, now: false, kinds: [], until: 0 }
      rows.push(found)
    }
    return found
  }
  for (const kind in KINDS) {
    for (const one of (using || {})[kind] || []) {
      const app = row(one)
      app.now = true
      app.kinds.push(KINDS[kind] + (one.muted ? " (muted)" : ""))
    }
  }
  for (const one of recent || []) {
    const app = row(one)
    if (app.now || app.kinds.indexOf(KINDS[one.kind]) >= 0) continue
    app.kinds.push(KINDS[one.kind])
    app.until = Math.max(app.until, one.until)
  }
  return rows.map(app => ({ key: app.key, name: app.name, icon: app.icon, now: app.now, detail: sentence(app.kinds), when: app.now ? "In use" : Ago.ago(app.until, now) }))
}

function apps(listing) {
  return listing && Array.isArray(listing.apps) ? listing.apps : []
}

// The apps by name, each with what it may use in a few words. One of the
// system's asks for some of it too: it is <here> by its desktop entry.
function rows(listing, nameOf, here) {
  const gone = app => !app.flatpak && !here(app.id)
  return apps(listing).map(app => ({ id: app.id, name: nameOf(app.id), gone: gone(app), detail: gone(app) ? "No longer installed" : may(app) }))
    .sort((a, b) => a.gone - b.gone || a.name.localeCompare(b.name) || a.id.localeCompare(b.id))
}

function may(app) {
  const words = asked(app).concat(direct(app)).filter(one => one.on).map(one => one.word || one.label.charAt(0).toLowerCase() + one.label.slice(1))
  return words.length ? sentence(words.filter((word, at) => words.indexOf(word) === at)) : "Nothing so far"
}

// An app's switches, for what it asked for and what it has without asking:
// [{name, label, on, detail}].
function asked(app) {
  const answers = (app || {}).permissions || {}
  return ASKED.filter(([name]) => answers[name] !== undefined)
    .map(([name, label]) => ({ name: name, label: label, on: answers[name] === "yes", detail: answers[name] === "ask" ? "Asks each time" : "" }))
}

function direct(app) {
  const has = (app || {}).direct || {}
  return DIRECT.filter(([name]) => has[name] !== undefined).map(([name, label, word]) => ({ name: name, label: label, word: word, on: has[name] === true, detail: "" }))
}

// <listing> as it is once <app> may, or may not, use <name>.
function changed(listing, id, name, on) {
  return Object.assign({}, listing, {
    apps: apps(listing).map(app => {
      if (app.id !== id) return app
      return DIRECT.some(one => one[0] === name)
        ? Object.assign({}, app, { direct: Object.assign({}, app.direct, { [name]: on }) })
        : Object.assign({}, app, { permissions: Object.assign({}, app.permissions, { [name]: on ? "yes" : "no" }) })
    })
  })
}
