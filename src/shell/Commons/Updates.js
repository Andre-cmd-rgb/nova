.pragma library

// What nova update tells the windows, as the bar's update badge, Settings →
// Software Update and the App Center's Updates read it.
//
// The check's line (nova-update-check): what waits on Nova's side,
// "available <version>", "unfinished <version>" (an update that did not
// finish) or "repair" (one that needs no release), then the apps behind,
// "apps <package>...": "available 1.2.0 apps google-chrome", "apps
// visual-studio-code-bin"; "current" when nothing waits.
//
// A run's status (nova update --status, UpdateRun.qml): { state, text,
// progress, ... }, its state "running", then "done", "problems", "failed" or
// "cancelled".

// { nova: "available" | "unfinished" | "repair" | "current", version, apps },
// or null for a line that is none of these (no answer, an error).
function parse(line) {
  var words = String(line || "").trim().split(/\s+/).filter(function (w) { return w !== "" })
  if (words.length === 0) return null
  var out = { nova: "current", version: "", apps: [] }
  var i = 0
  if (words[0] === "available" || words[0] === "unfinished") {
    if (words.length < 2 || words[1] === "apps") return null
    out.nova = words[0]
    out.version = words[1]
    i = 2
  } else if (words[0] === "repair" || words[0] === "current") {
    out.nova = words[0]
    i = 1
  }
  if (i < words.length) {
    if (words[i] !== "apps" || (out.nova === "current" && i > 0)) return null
    out.apps = words.slice(i + 1)
    if (out.apps.length === 0) return null
  }
  return out
}

// Whether Nova itself has an update to install: a release, or one to finish.
function novaWaits(parsed) {
  return !!parsed && (parsed.nova === "available" || parsed.nova === "unfinished")
}

// A run's state, "running" only while the service is: one stopped from
// outside (killed) left its last word behind, and is "stopped".
function runState(status, alive) {
  var s = status && status.state ? String(status.state) : ""
  return s === "running" && !alive ? "stopped" : s
}

// How far a run is, 0 to 1, or -1 while that is not known.
function fraction(status) {
  var p = Number(status && status.progress)
  return isFinite(p) && p >= 0 ? Math.min(1, p / 100) : -1
}
