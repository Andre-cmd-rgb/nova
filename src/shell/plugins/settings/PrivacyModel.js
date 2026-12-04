.pragma library

// Settings → Privacy's rows, from what `nova-privacy --json` says, apart from
// Qt: { store, apps: [{ id, flatpak, direct, permissions }], location:
// { service, weather, nightlight } }. <nameOf> names an app by its id (its
// desktop entry's Name).

// The permissions the store keeps, as the page names them in its sections.
var PERMISSIONS = ["camera", "microphone", "location", "screenshot", "background", "notifications", "wallpaper"]

var TITLES = {
  camera: "CAMERA", microphone: "MICROPHONE", location: "LOCATION",
  screenshot: "SCREENSHOTS", background: "RUNNING IN THE BACKGROUND",
  notifications: "NOTIFICATIONS", wallpaper: "WALLPAPER"
}

function title(permission) {
  return TITLES[permission] || ""
}

function apps(listing) {
  return listing && Array.isArray(listing.apps) ? listing.apps.filter(function (a) { return a && typeof a.id === "string" && a.id !== "" }) : []
}

function byName(rows) {
  return rows.sort(function (a, b) { return a.name.localeCompare(b.name) || a.id.localeCompare(b.id) })
}

// The apps the store has an answer of for <permission>, by name: { id,
// name, answer }, <answer> "yes", "no" or "ask".
function answered(listing, permission, nameOf) {
  return byName(apps(listing).filter(function (app) {
    return app.permissions && typeof app.permissions[permission] === "string"
  }).map(function (app) {
    return { id: app.id, name: String(nameOf(app.id) || app.id), answer: app.permissions[permission] }
  }))
}

// What a switch says under its app: nothing for an answer the switch shows,
// "Asks first" for an app that has not been answered for good.
function answerText(answer) {
  return answer === "ask" ? "Asks first" : ""
}

// "the camera and the microphone", for a Flatpak's direct permissions.
function directText(direct) {
  var words = (direct || []).map(function (d) { return ({ camera: "the camera", microphone: "the microphone" })[d] || "" })
    .filter(function (w) { return w !== "" })
  if (words.length === 0) return ""
  return "Uses " + (words.length === 1 ? words[0] : words.slice(0, -1).join(", ") + " and " + words[words.length - 1]) + " without asking"
}

// The sandboxed apps, by name, each with what it may do: { id, name,
// detail, answers }, <answers> how many answers the store keeps for it (and
// so whether Reset has anything to forget).
function sandboxed(listing, nameOf) {
  return byName(apps(listing).map(function (app) {
    var answers = Object.keys(app.permissions || {}).length
    var direct = directText(app.direct)
    var parts = []
    if (direct !== "") parts.push(direct)
    if (answers === 0) parts.push("Has asked for nothing")
    if (!app.flatpak) parts.push("Not installed as a Flatpak")
    return { id: app.id, name: String(nameOf(app.id) || app.id), detail: parts.join(". "), answers: answers }
  }))
}

// <listing> with <app>'s answer for <permission> set to <answer>, or, with
// <answer> null, all its answers forgotten: what the page shows at once,
// before nova-privacy is read again.
function changed(listing, app, permission, answer) {
  var copy = JSON.parse(JSON.stringify(listing || {}))
  apps(copy).forEach(function (a) {
    if (a.id !== app) return
    if (answer === null) a.permissions = {}
    else a.permissions[permission] = answer
  })
  return copy
}

// What the location's lines say: what Nova controls, and no more. A browser
// finds where you are from the networks around it, whatever Nova has.
function serviceText(location) {
  return location && location.service
    ? "Installed: apps can ask it where you are; sandboxed apps ask you first. A website asks your browser, which asks you first."
    : "Nova has no location service. A website can still ask your browser where you are; the browser asks you first."
}

function weatherText(location) {
  var place = location && location.weather ? String(location.weather) : ""
  return place !== "" ? "Uses the place you set: " + place
    : "Finds your town from your network address, through wttr.in"
}

function nightlightText(location) {
  var place = location && location.nightlight ? String(location.nightlight) : ""
  return place !== "" ? "Follows sunset and sunrise in " + place + ", the weather's place or the time zone's city"
    : "Knows no place yet. Set the weather's place, or a time zone named after a city"
}
