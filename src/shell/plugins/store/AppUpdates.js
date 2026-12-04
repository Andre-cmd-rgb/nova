// The App Center's Updates, apart from its window: the apps outside Nova's
// release that have a newer version, and how each stands in the run that
// updates them, from two things:
//
//   behind  nova-apps-behind: { apps: [{ kind: "nova", package, version,
//           newer } | { kind: "flathub", app, name, installation, version,
//           newer }], unreachable: ["aur" | "flathub"] }
//   run     the apps' run of nova update (--apps-only), as nova update
//           --status keeps it in apps.json: { state, text, progress, only,
//           at, held, apps, failed, reasons, error }. "flathub" in at, apps
//           and failed stands for all of Flathub's apps, which one run
//           updates together.
//
// An app is known by its key: Chrome's and VS Code's package
// (google-chrome, visual-studio-code-bin), a Flathub app's ID.

.pragma library

var names = { "google-chrome": "Chrome", "visual-studio-code-bin": "VS Code" }

function keyOf(entry) {
  return entry && entry.kind === "nova" ? String(entry.package || "") : String((entry && entry.app) || "")
}

// The catalog's app an entry is, for its name and icon, or null. A Flathub
// app the catalog has from elsewhere alone (Flathub's catalog not fetched
// yet, or the app gone from it), by its ID: an AppStream ID is the app's,
// wherever it comes from.
function catalogApp(catalog, entry) {
  var apps = (catalog && catalog.apps) || []
  var key = keyOf(entry)
  for (var i = 0; i < apps.length; i++) {
    var sources = apps[i].sources || []
    for (var j = 0; j < sources.length; j++) {
      var s = sources[j]
      if (s.kind !== entry.kind) continue
      if (entry.kind === "nova" ? s.package === key : s.app === key) return apps[i]
    }
  }
  if (entry.kind === "flathub" && catalog && catalog.byId && catalog.byId[key]) return catalog.byId[key]
  return null
}

// The page's rows, by name: { key, kind, name, app (the catalog's, or a
// stand-in with the name alone), version, newer, installation }.
function rows(behind, catalog) {
  var list = (behind && Array.isArray(behind.apps)) ? behind.apps : []
  var out = []
  for (var i = 0; i < list.length; i++) {
    var e = list[i]
    var key = keyOf(e)
    if (!key) continue
    var app = catalogApp(catalog, e)
    var name = app ? String(app.name || key) : String(e.name || names[key] || key)
    out.push({
      key: key, kind: e.kind, name: name, app: app || { id: key, name: name },
      version: String(e.version || ""), newer: String(e.newer || ""), installation: String(e.installation || "system")
    })
  }
  out.sort(function (a, b) {
    var an = a.name.toLowerCase(), bn = b.name.toLowerCase()
    return an < bn ? -1 : an > bn ? 1 : 0
  })
  return out
}

function count(behind) {
  return rows(behind, null).length
}

// Chrome's and VS Code's packages behind, as the bar's update badge counts
// them; null when the AUR did not answer, which says nothing of them.
function packages(behind) {
  if (!behind || (behind.unreachable || []).indexOf("aur") >= 0) return null
  return rows(behind, null).filter(function (r) { return r.kind === "nova" }).map(function (r) { return r.key })
}

// "141.0-1 → 142.0-1"; "Update available" where the versions say nothing:
// a Flathub app rebuilt at the same version, or one with none.
function versionText(row) {
  if (!row.newer || row.newer === row.version) return "Update available"
  return row.version ? row.version + " → " + row.newer : row.newer
}

// What could not be checked, a sentence each.
function unreachableText(behind) {
  var out = []
  var list = (behind && behind.unreachable) || []
  if (list.indexOf("aur") >= 0) out.push("Chrome and VS Code could not be checked: the AUR did not answer.")
  if (list.indexOf("flathub") >= 0) out.push("Flathub's apps could not be checked: Flathub did not answer.")
  return out.join(" ")
}

// A reason ended as a sentence, and begun as one with <capital>: "it could
// not be built" -> "It could not be built."
function sentence(text, capital) {
  var t = String(text || "").replace(/\s+$/, "")
  if (t === "") return ""
  if (capital) t = t.charAt(0).toUpperCase() + t.slice(1)
  return /[.!?…]$/.test(t) ? t : t + "."
}

function has(list, key) {
  return Array.isArray(list) && list.indexOf(key) >= 0
}

// Whether the run is about the row: all the apps, or this one alone.
function inRun(row, run) {
  if (!run || !run.state) return false
  var only = String(run.only || "")
  return only === "" || only === row.key
}

// The row as the run has it: at work on it, updated, or not updated, each
// also when it was all of Flathub's apps at once.
function said(list, row) {
  return has(list, row.key) || (row.kind === "flathub" && has(list, "flathub"))
}

// What the row says and offers: { action: "update" | "busy" | "review" |
// "done" | "", text, progress (0..1, or -1 while not known), error }.
// <running>: the apps' run is under way (UpdateRun.running); <novaBusy>:
// Nova's own run is, which has the one service the apps' needs too.
function rowState(row, run, running, novaBusy) {
  var out = { action: "update", text: "", progress: -1, error: "" }
  if (running) {
    if (said(run.at, row)) {
      out.action = "busy"
      out.text = String(run.text || "Updating") + "…"
      var p = Number(run.progress)
      out.progress = isFinite(p) && p >= 0 ? Math.min(1, p / 100) : -1
    } else if (said(run.apps, row)) {
      out.action = "done"
      out.text = "Updated"
    } else if (said(run.failed, row)) {
      out.action = ""
      out.error = failureText(row, run)
    } else if (inRun(row, run)) {
      out.action = "busy"
      out.text = "Waiting…"
    } else {
      out.action = ""
    }
    return out
  }
  if (has(run && run.held, row.key)) {
    out.action = "review"
    out.text = "The app's build instructions changed since you last reviewed them"
    return out
  }
  if (run && said(run.failed, row)) out.error = failureText(row, run)
  if (novaBusy) out.action = ""
  return out
}

// Why the last run did not update the row's app.
function failureText(row, run) {
  var reasons = (run && run.reasons) || {}
  if (reasons[row.key]) return sentence(reasons[row.key], true)
  if (row.kind === "flathub" && has(run.failed, "flathub")) return "Flathub could not update it."
  return "It could not be updated."
}

// What the page says over its rows: the run's end, when that was the whole
// run's and no row's, else nothing.
function runText(run, state) {
  if (state === "stopped") return "The update stopped before it finished."
  if (state === "failed" && run && run.error && !(run.failed || []).length) return "The update did not finish: " + sentence(run.error, false)
  return ""
}

// The run's arguments to nova-update-run (UpdateRun.start): every app, one
// alone, or a held one at the commit of its recipe that was read.
function allArgs() {
  return ["--apps-only"]
}

function oneArgs(key) {
  return ["--apps-only", "--only", key]
}

function approveArgs(pkg, commit) {
  return ["--apps-only", "--only", pkg, "--approve", pkg + "=" + commit]
}

// `nova apps install --review` prints "commit <hash>" first, then the change.
function reviewCommit(text) {
  var m = /^commit ([0-9a-f]{40,64})\n/.exec(String(text || ""))
  return m ? m[1] : ""
}

function reviewBody(text) {
  return String(text || "").replace(/^commit [0-9a-f]{40,64}\n/, "")
}
