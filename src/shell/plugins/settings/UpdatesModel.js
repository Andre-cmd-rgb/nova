.pragma library
.import "../../Commons/ClockFormat.js" as ClockFormat
.import "Ago.js" as Ago

// What Software update says: of the updates found (`nova update check
// --json`) and of an update as it runs (the lines of `nova update run
// --json-progress`).

// A line of either as an object; null for anything else.
function read(text) {
  try {
    const value = JSON.parse(text)
    return value && typeof value === "object" && !Array.isArray(value) ? value : null
  } catch (notJson) {
    return null
  }
}

function found(text) {
  const value = read(text)
  return value && Array.isArray(value.updates) ? value : null
}

const ENDS = ["done", "failed", "cancelled"]

function ended(line) {
  return !!line && ENDS.indexOf(line.phase) >= 0
}

function size(bytes) {
  if (bytes >= 1e9) return (bytes / 1e9).toFixed(1) + " GB"
  return bytes >= 1e6 ? Math.round(bytes / 1e6) + " MB" : Math.ceil(bytes / 1e3) + " kB"
}

// A package's version as its maker numbers it: "1:130.0.1-2" is "130.0.1".
function version(text) {
  return String(text || "").replace(/^\d+:/, "").replace(/-[\d.]+$/, "")
}

// "2.0.0 → 2.0.1", or the one version where the package was only built anew.
function change(update) {
  const from = version(update.old)
  const to = version(update.new)
  return from === "" || from === to ? to : from + " → " + to
}

// What the update command installs: the AUR's are not among them.
function waiting(list) {
  return (list ? list.updates : []).filter(update => update.kind !== "aur")
}

// "linux, mesa and 36 more"
function names(updates, most) {
  const all = updates.map(update => update.name)
  return all.length > most + 1 ? all.slice(0, most).join(", ") + " and " + (all.length - most) + " more" : all.join(", ")
}

const KINDS = [["nova", "Nova"], ["app", "Apps"], ["flatpak", "Apps from Flathub"], ["system", "System"], ["aur", "From the AUR"]]

// A row for each kind of update there is: {kind, label, detail, size, all}.
// <all> is every one with its versions, a line each, for who asks.
function groups(list) {
  return KINDS.map(([kind, label]) => {
    const updates = (list ? list.updates : []).filter(update => update.kind === kind)
    const bytes = updates.reduce((sum, update) => sum + (update.size || 0), 0)
    const widest = Math.min(28, Math.max(0, ...updates.map(update => update.name.length)))
    return {
      kind: kind,
      label: updates.length > 1 && kind !== "nova" ? label + " (" + updates.length + ")" : label,
      detail: kind === "nova" && updates.length ? change(updates.find(update => update.name === "nova") || updates[0]) : names(updates, 4),
      size: bytes > 0 ? size(bytes) : "",
      all: updates.map(update => update.name.padEnd(widest) + "  " + change(update)).join("\n")
    }
  }).filter(group => group.all !== "")
}

// The page's first row: {label, detail, action, button}; <action> is
// "update", "check", "restart" or "". <run> is an update's last line, null
// for none; <began>, whether it got past the password; <nova>, the version
// that runs; <now>, in seconds.
function summary(list, run, began, looking, nova, now) {
  if (run && run.phase === "password") return { label: "Waiting for your password", detail: "", action: "" }
  if (run && !ended(run)) return { label: "Updating", detail: run.text, action: "" }
  if (run && run.phase === "failed")
    return { label: began ? "The update did not finish" : "The update did not start", detail: run.text, action: "update", button: "Try again" }
  if (run && run.phase === "done")
    return { label: "Updated", detail: run.text, action: run.restart ? "restart" : "", button: "Restart now" }
  const count = waiting(list).length
  if (count > 0) {
    const steps = [list.download > 0 ? size(list.download) + " to download" : "", list.restart ? "a restart at the end" : ""]
    return { label: count + (count === 1 ? " update" : " updates"), detail: steps.filter(Boolean).join(", "), action: "update", button: "Update now" }
  }
  if (list && list.restart) return { label: "Restart to finish the last update", detail: "", action: "restart", button: "Restart now" }
  // An answer without a time is a count of no servers' answer.
  const unknown = !list || !!list.error || !list.checked
  if (looking && unknown) return { label: "Looking for updates…", detail: "", action: "" }
  if (unknown) return { label: "Could not look for updates", detail: list && list.error || "", action: "check", button: "Try again" }
  const looked = looking ? "Looking for updates…" : "Looked for updates " + Ago.ago(list.checked, now)
  return { label: "Up to date", detail: (nova ? "Nova " + version(nova) + ". " : "") + looked, action: "check", button: "Check now" }
}

// "2026-12-30" as "30 December 2026"
function day(text) {
  const [year, month, date] = String(text).split("-").map(Number)
  return ClockFormat.dayOf(new Date(year, month - 1, date), "d MMMM yyyy")
}

// Arch's announcements since the last update: a page on the web alone.
function news(list) {
  return (list && Array.isArray(list.news) ? list.news : []).filter(one => /^https:\/\//.test(one.url))
}
