// The App Center's logic, apart from its window: what its pages list, what an
// app's page says and offers, from what the helpers in src/apps/bin print.

.pragma library

var pages = [
  { id: "discover", label: "Discover", icon: "󰀻" },
  { id: "create", label: "Create", icon: "󰏘", group: true },
  { id: "work", label: "Work", icon: "󰈙" },
  { id: "play", label: "Play", icon: "󰊗" },
  { id: "develop", label: "Develop", icon: "󰅩" },
  { id: "internet", label: "Internet", icon: "󰖟" },
  { id: "media", label: "Music & video", icon: "󰝚" },
  { id: "learn", label: "Learn", icon: "󰑴" },
  { id: "utilities", label: "Utilities", icon: "󰒓" },
  { id: "installed", label: "Installed", icon: "󰄬", group: true },
  { id: "updates", label: "Updates", icon: "󰚰" }
]

var categories = pages.filter(function (p) { return ["discover", "installed", "updates"].indexOf(p.id) < 0 })

function pageLabel(id) {
  for (var i = 0; i < pages.length; i++)
    if (pages[i].id === id) return pages[i].label
  return ""
}

// ---- what the helpers print -------------------------------------------------

function object(text) {
  try {
    var read = JSON.parse(String(text || ""))
    return read && typeof read === "object" ? read : null
  } catch (e) {
    return null
  }
}

// nova-apps-catalog's list, with an index by ID; null when it is none.
function readCatalog(text) {
  var catalog = object(text)
  if (!catalog || !Array.isArray(catalog.apps)) return null
  catalog.byId = Object.create(null)
  catalog.apps.forEach(function (app) {
    catalog.byId[app.id] = app
  })
  return catalog
}

// An app's page file, or null when it is not <app>'s.
function readPage(text, app) {
  var page = object(text)
  return page && app && page.id === app.id && Array.isArray(page.sources) ? page : null
}

function setOf(list) {
  var set = Object.create(null)
  ;(list || []).forEach(function (name) { set[name] = true })
  return set
}

// nova-apps-installed's answer, its lists made sets; null when it is none.
function readInstalled(text) {
  var read = object(text)
  if (!read || !Array.isArray(read.flatpak)) return null
  var flatpak = Object.create(null)
  read.flatpak.forEach(function (f) { flatpak[f.app] = f })
  return {
    flatpak: flatpak,
    runtimes: setOf(read.runtimes),
    pacman: read.pacman || {},
    leaves: setOf(read.leaves),
    nova: setOf(read.nova),
    helper: read.helper || "",
    browser: read.browser !== false,
    missing: read.missing || []
  }
}

// nova-apps-job's lines: { lines, ended, jobs: { id: job } }, each job the
// last its ID has, with its line's number. What ended before line <since>
// (Infinity: all there is) is not news and is left out.
function readJobs(text, since) {
  var lines = String(text || "").split("\n").filter(function (line) { return line !== "" })
  if (since === Infinity) since = lines.length
  else if (lines.length < since) since = 0 // emptied meanwhile
  var read = { lines: lines.length, since: since, ended: 0, jobs: {} }
  lines.forEach(function (line, index) {
    var job = object(line)
    if (!job || !job.id) return
    var ended = job.state !== "waiting" && job.state !== "running"
    if (ended) read.ended++
    job.line = index
    if (ended && index < since) delete read.jobs[job.id]
    else read.jobs[job.id] = job
  })
  return read
}

// ---- lists ------------------------------------------------------------------

// The front page's picks under a key: "spotlight", "popular", "browser", or a
// category.
function picks(apps, key) {
  var place = ["spotlight", "popular", "browser"].indexOf(key) >= 0 ? key : "featured"
  return (apps || [])
    .filter(function (app) { return app[place] > 0 && (place !== "featured" || app.category === key) })
    .sort(function (a, b) { return a[place] - b[place] })
}

// The large cards: <count> of the spotlight's, others each day.
function spotlight(apps, day, count) {
  var all = picks(apps, "spotlight")
  var shown = []
  for (var i = 0; i < Math.min(count, all.length); i++) shown.push(all[(day * count + i) % all.length])
  return shown
}

// A category's picks, then the rest in the catalog's order.
function inCategory(apps, category) {
  return picks(apps, category).concat((apps || []).filter(function (app) {
    return app.category === category && !(app.featured > 0)
  }))
}

// A text's words as a search compares them, a space before each: no capitals,
// accents, apostrophes or signs ("KDE-Connect" is " kde connect"), but the
// ones of C++ and C#.
function plain(text) {
  var said = String(text || "").toLowerCase().replace(/['’]/g, "")
  if (/[^\x00-\x7f]/.test(said)) said = said.normalize("NFD").replace(/[\u0300-\u036f]/g, "")
  return (" " + said).replace(/[^a-z0-9+#\u0080-\uffff]+/g, " ").replace(/ $/, "")
}

// What a search looks at in an app, made the first time it is asked for.
function wordsOf(app) {
  if (!app.words) app.words = { name: plain(app.name), keywords: plain(app.keywords), rest: plain(app.summary) + plain(app.id) }
  return app.words
}

// How well an app matches one word: its name, the start of a word in it, a
// keyword, a part of its name, its summary or ID, a part of any.
function wordScore(app, word) {
  var words = wordsOf(app)
  var start = " " + word
  if (words.name === start) return 100
  if (words.name.indexOf(start) === 0) return 80
  if (words.name.indexOf(start) > 0) return 60
  if (words.keywords.indexOf(start) >= 0) return 40
  if (words.name.indexOf(word) >= 0) return 30
  if (words.rest.indexOf(start) >= 0) return 20
  return words.rest.indexOf(word) >= 0 || words.keywords.indexOf(word) >= 0 ? 10 : 0
}

// Whether <word> is <meant> with no more than <most> slips of the finger: a
// letter too many, too few, wrong, or two the wrong way round.
function slipped(word, meant, most) {
  if (word[0] !== meant[0] || Math.abs(word.length - meant.length) > most) return false
  var before = []
  var last = []
  for (var j = 0; j <= meant.length; j++) last.push(j)
  for (var i = 1; i <= word.length; i++) {
    var row = [i]
    for (j = 1; j <= meant.length; j++) {
      var least = Math.min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (word[i - 1] === meant[j - 1] ? 0 : 1))
      if (i > 1 && j > 1 && word[i - 1] === meant[j - 2] && word[i - 2] === meant[j - 1]) least = Math.min(least, before[j - 2] + 1)
      row.push(least)
    }
    before = last
    last = row
  }
  return last[meant.length] <= most
}

// As wordScore, for a word that may be mistyped; a short one is not guessed.
function closeScore(app, word) {
  var score = wordScore(app, word)
  if (score > 0 || word.length < 5) return score
  var near = function (text) {
    return text.split(" ").some(function (meant) { return slipped(word, meant, word.length < 8 ? 1 : 2) })
  }
  return near(wordsOf(app).name) ? 60 : near(wordsOf(app).keywords) ? 40 : 0
}

// { apps, close }: the apps every word matches, best first; when there are
// none, and then <close>, the ones it may have been mistyped for. An app's
// rank counts for less the worse it matches: one of the front page's comes
// before one with the word for a name, but not for a few letters in it.
function search(apps, query, limit) {
  var words = plain(query).split(" ").filter(Boolean)
  var whole = " " + words.join("")
  var by = function (score) {
    var found = []
    if (words.length > 0) (apps || []).forEach(function (app) {
      var scores = words.map(function (word) { return score(app, word) })
      var least = Math.min.apply(null, scores)
      if (least === 0) {
        // "libre office", "superproductivity"
        if ((" " + wordsOf(app).name.replace(/ /g, "")).indexOf(whole) !== 0) return
        scores = [least = 70]
      }
      var total = scores.reduce(function (sum, score) { return sum + score }, 0)
      found.push({ app: app, order: total + Math.min(Math.floor((app.rank || 0) / 4), 4 * least) })
    })
    found.sort(function (a, b) { return b.order - a.order || byName(a.app, b.app) })
    return found.slice(0, limit || 60).map(function (f) { return f.app })
  }
  var found = by(wordScore)
  return found.length > 0 ? { apps: found, close: false } : { apps: by(closeScore), close: true }
}

function byName(a, b) {
  var one = wordsOf(a).name
  var other = wordsOf(b).name
  return one < other ? -1 : one > other ? 1 : 0
}

// The app a word names: its ID or its desktop entry, with or without
// .desktop, or its name.
function find(catalog, word) {
  if (!catalog || !word) return null
  var bare = function (text) { return String(text || "").replace(/\.desktop$/, "").toLowerCase() }
  var wanted = bare(String(word).replace(/^appstream:(\/\/)?/, ""))
  var named = null
  for (var i = 0; i < catalog.apps.length; i++) {
    var app = catalog.apps[i]
    if (bare(app.id) === wanted || bare(app.desktop) === wanted) return app
    if (!named && String(app.name).toLowerCase() === wanted) named = app
  }
  return named
}

// ---- what is installed ------------------------------------------------------

// The source an app is installed from, with its version and whose it is, or
// null.
function installedFrom(app, installed) {
  if (!app || !installed) return null
  for (var i = 0; i < app.sources.length; i++) {
    var source = app.sources[i]
    var flatpak = source.kind === "flathub" ? installed.flatpak[source.app] : undefined
    if (flatpak) return Object.assign({}, source, { version: flatpak.version, scope: flatpak.scope })
    var version = source.package ? installed.pacman[source.package] : undefined
    if (version !== undefined) return Object.assign({}, source, { version: version })
  }
  return null
}

function installedApps(apps, installed) {
  return (apps || []).filter(function (app) { return installedFrom(app, installed) !== null }).sort(byName)
}

// Why an installed app stays; "" when it can be removed.
function kept(from, installed) {
  if (!from || from.kind === "flathub") return ""
  if (installed.nova[from.package]) return "Part of Nova"
  return installed.leaves[from.package] ? "" : "Another app needs it"
}

function installedText(app, installed) {
  var from = installedFrom(app, installed)
  if (!from) return ""
  return [sourceName(from.kind), from.version, kept(from, installed)].filter(Boolean).join(" · ")
}

// The other apps in an app's package: they come and go with it.
function alongside(apps, app, source) {
  if (!source || source.kind === "flathub") return []
  return (apps || []).filter(function (other) {
    return other.id !== app.id && other.sources.some(function (s) { return s.kind !== "flathub" && s.package === source.package })
  }).map(function (other) { return other.name })
}

// "Calc", "Calc and Draw", "Calc, Draw and 5 more"
function listText(names) {
  if (names.length < 2) return names.join("")
  return names.length === 2 ? names.join(" and ") : names.slice(0, 2).join(", ") + " and " + (names.length === 3 ? names[2] : names.length - 2 + " more")
}

// What a removal takes, said before it is done.
function removalText(apps, app, from) {
  if (from && from.kind === "flathub") return "Its data goes with it."
  var others = alongside(apps, app, from)
  return others.length === 0 ? "Your files for it stay."
    : listText(others) + (others.length === 1 ? " goes" : " go") + " with it. Your files stay."
}

// ---- an app's page ----------------------------------------------------------

function sourceName(kind) {
  return { repo: "CachyOS", flathub: "Flathub", aur: "AUR" }[kind] || ""
}

// The source an install takes: the one picked, else the catalog's first.
function offered(app, picked) {
  var sources = (app && app.sources) || []
  return sources.filter(function (s) { return s.kind === picked })[0] || sources[0] || null
}

// Where else it comes from, for the picker; none when there is one place.
function choices(app) {
  var sources = (app && app.sources) || []
  return sources.length < 2 ? [] : sources.map(function (s) { return { value: s.kind, label: sourceName(s.kind) } })
}

// What a button, the line under it and a progress line show: { action: get |
// open | busy | "" before it is known, progress: 0..1 or -1, text, error, update, kept }. <asked> is a
// job clicked for that has not written anything yet.
function status(app, installed, job, asked) {
  var from = installedFrom(app, installed)
  var st = { action: from ? "open" : installed ? "get" : "", progress: -1, text: "", error: "", update: false, kept: kept(from, installed), cancel: false }
  if (asked) {
    st.action = "busy"
    st.text = "Starting…"
  } else if (job && (job.state === "waiting" || job.state === "running")) {
    st.action = "busy"
    st.progress = job.progress >= 0 ? Math.min(1, job.progress / 100) : -1
    st.text = job.text + (st.progress >= 0 ? " " + job.progress + "%" : "…")
    // pacman is not to be stopped halfway.
    st.cancel = job.state === "waiting" || (job.kind === "flathub" && job.action !== "remove")
  } else if (job && job.state === "failed") {
    st.error = job.error
    st.update = job.update === true
  }
  return st
}

// 268600000 -> "269 MB", 1100000000 -> "1.1 GB".
function sizeText(bytes) {
  var n = Number(bytes || 0)
  if (!(n > 0)) return ""
  if (n >= 1e9) return (n / 1e9).toFixed(1).replace(/\.0$/, "") + " GB"
  if (n >= 1e6) return Math.round(n / 1e6) + " MB"
  return Math.max(1, Math.round(n / 1e3)) + " kB"
}

// What a source takes on the disk and to download: Flathub's with its
// runtime unless that is here; the others' is nova-apps-facts' answer.
function sizeOf(source, told, installed) {
  if (source.kind !== "flathub") return told || { download: 0, installed: 0 }
  var size = { download: source.download || 0, installed: source.installed || 0 }
  if (source.runtime && !(installed && installed.runtimes[source.runtime])) {
    size.download += source.runtimeDownload || 0
    size.installed += source.runtimeInstalled || 0
  }
  return size
}

function licence(text) {
  var said = String(text || "")
  if (said === "") return null
  if (/LicenseRef-proprietary/i.test(said)) return { value: "Proprietary", detail: "Its source is not public" }
  // Open source is what anybody may use for anything.
  if (said.split(/ AND | OR | WITH /i).every(function (one) { return /^LicenseRef-|-N[CD]\b/i.test(one) }))
    return { value: "Its own terms", detail: said.replace(/=[^ ]*/g, "").replace(/LicenseRef-/gi, "") }
  return {
    value: "Open source",
    detail: said.replace(/LicenseRef-[^ ]*/g, "Other").replace(/ AND /gi, " and ").replace(/ OR /gi, " or ").replace(/ WITH /gi, " with ")
  }
}

// The strip of facts that say what one lets in: [{ label, value, detail,
// warn }]. <told> is nova-apps-facts' answer, null while it is asked.
function facts(entry, from, source, told, installed) {
  if (!entry || !source) return []
  var size = sizeOf(source, told, installed)
  var list = []
  var add = function (label, value, detail, warn) {
    if (value) list.push({ label: label, value: value, detail: detail || "", warn: warn === true })
  }
  if (source.kind === "flathub")
    add("Source", "Flathub", source.verified === undefined ? "" : source.verified ? "Verified by its developer" : "Not checked by its developer")
  else if (source.kind === "aur")
    add("Source", "AUR", "Nobody checks it", true)
  else
    add("Source", "CachyOS", source.repo ? "From its " + source.repo + " repository" : "")
  if (size.installed > 0)
    add("Size", sizeText(size.installed), !from && size.download > 0 ? sizeText(size.download) + " to download" : "")
  else if (from || source.kind !== "aur")
    add("Size", told ? "Unknown" : "…")
  if (source.kind === "flathub")
    add("Access", "Sandboxed", {
      all: "Can use all your files",
      some: "Can use some of your folders",
      none: "Cannot see your files"
    }[told ? told.files : ""])
  else
    add("Access", "Not sandboxed", "Can use all your files")
  var terms = licence(entry.license)
  if (terms) add("License", terms.value, terms.detail)
  return list
}

// The rest: [{ label, value }]; <others> are the apps in its package.
function details(entry, from, source, others) {
  if (!entry || !source) return []
  return [
    { label: "Version", value: (from || source).version },
    { label: "Developer", value: entry.developer },
    { label: "Installed with it", value: (others || []).concat(from ? [] : source.with || []).join(", ") }
  ].filter(function (row) { return !!row.value })
}

// ---- updates ----------------------------------------------------------------

// `nova update check --json` as the Updates page shows it: { apps: Flathub's,
// each { app, item, text }, withSystem: the names of the repositories' apps,
// others: how many packages come with them, aur: the names of the AUR's,
// error }; null for no answer.
function readUpdates(text, catalog) {
  var read = object(text)
  if (!read || !Array.isArray(read.updates) || !catalog) return null
  var byPackage = Object.create(null)
  var byFlatpak = Object.create(null)
  catalog.apps.forEach(function (app) {
    app.sources.forEach(function (s) {
      if (s.app) byFlatpak[s.app] = app
      else byPackage[s.package] = app
    })
  })
  var out = { apps: [], withSystem: [], others: 0, aur: [], error: String(read.error || "") }
  var parts = 0
  read.updates.forEach(function (item) {
    var app = item.kind === "flatpak" ? byFlatpak[item.app] : byPackage[item.name]
    if (item.kind === "flatpak") {
      if (app) out.apps.push({ app: app, item: item, text: versionText(item) })
      else parts++
    } else if (item.kind === "aur") {
      out.aur.push(app ? app.name : item.name)
    } else if (app) {
      out.withSystem.push(app.name)
    } else {
      out.others++
    }
  })
  // What Flathub's apps stand on comes with them, or else with the system.
  if (out.apps.length === 0) out.others += parts
  return out
}

// Of a check's Flathub apps, those not updated since: by a job after line
// <checked>, or by what is installed now.
function updatable(updates, jobs, installed, checked) {
  return (updates ? updates.apps : []).filter(function (update) {
    var job = jobs[update.app.id]
    if (job && job.action === "update" && job.state === "done" && job.line >= checked) return false
    var from = installedFrom(update.app, installed)
    return !from || !update.item.new || update.item.old === update.item.new || from.version !== update.item.new
  })
}

function versionText(item) {
  var version = item.old && item.new && item.old !== item.new ? item.old + " → " + item.new : item.new || ""
  return [version, sizeText(item.size)].filter(Boolean).join(" · ")
}

// "Firefox, GIMP and Krita": every one of them.
function allText(names) {
  return names.length < 2 ? names.join("") : names.slice(0, -1).join(", ") + " and " + names[names.length - 1]
}

// "Firefox, GIMP, Krita, 2 more apps and 41 other packages"
function systemText(updates) {
  var names = updates.withSystem
  var parts = names.slice(0, 3)
  var more = names.length - parts.length
  if (more > 0) parts.push(more + (more === 1 ? " more app" : " more apps"))
  if (updates.others > 0) parts.push(updates.others + (names.length > 0 ? " other" : "") + (updates.others === 1 ? " package" : " packages"))
  return allText(parts)
}

// "3 days ago", "2 years ago", for the AUR's last change.
function agoText(seconds, now) {
  var days = Math.max(0, Math.floor((now - seconds) / 86400))
  var text = function (n, unit) { return n + " " + unit + (n === 1 ? "" : "s") + " ago" }
  if (days === 0) return "today"
  if (days < 60) return text(days, "day")
  if (days < 730) return text(Math.round(days / 30.4), "month")
  return text(Math.floor(days / 365), "year")
}

function aurText(item, now) {
  return [
    item.version,
    item.votes + (item.votes === 1 ? " vote" : " votes"),
    "changed " + agoText(item.updated, now),
    item.outdated ? "marked out of date" : "",
    item.orphaned ? "looked after by nobody" : ""
  ].filter(Boolean).join(" · ")
}
