// What the Updates page says, from nova update --check's line ("available
// <version>", "unfinished <version>", "apps <name>...", "repair", "current",
// or "" while it is asked, "error" when it could not be) and the run's
// status.json ({state, text, progress, version, error, restart, held, apps,
// failed}), and the button beside it.
// A run's state is "running", then "done", "problems" (Nova updated, an app
// not: those in failed), "failed" or "cancelled".

// "flathub" stands for the apps from Flathub, which nova update brings up to
// date together after the rest.
var names = { "google-chrome": "Chrome", "visual-studio-code-bin": "VS Code", "flathub": "Flathub's apps" }

function appName(pkg) {
  return names[pkg] || String(pkg)
}

// ["google-chrome", "visual-studio-code-bin"] -> "Chrome and VS Code"
function appList(packages) {
  var out = (packages || []).filter(function (p) { return String(p).length > 0 }).map(appName)
  return out.length > 1 ? out.slice(0, -1).join(", ") + " and " + out[out.length - 1] : out.join("")
}

// The nova package's version as its release is named: 1.0.0rc.5 -> 1.0.0-rc.5,
// the form the check's line and the release notes have.
function versionText(pkgver) {
  return String(pkgver || "").replace(/^v/, "").replace(/(\d)([a-z])/, "$1-$2")
}

// "running" only while the service is: one stopped from outside (killed)
// left its last word behind.
function state(status, alive) {
  var s = status && status.state ? String(status.state) : ""
  return s === "running" && !alive ? "stopped" : s
}

// A message ended as a sentence: with its own full stop, which most of the
// root half's already have, or with one added.
function sentence(text) {
  var t = String(text || "").replace(/\s+$/, "")
  return /[.!?…]$/.test(t) ? t : t + "."
}

// {detail, action}: action is "update", "repair", "check", "restart", "retry"
// or "". A repair is made by the same run as an update.
function summary(status, check, alive) {
  var s = state(status, alive)
  if (s === "running") return { detail: (status.text || "Updating") + "…", action: "" }
  if (s === "failed") return { detail: "The update did not finish: " + sentence(status.error || "it failed"), action: "retry" }
  if (s === "stopped") return { detail: "The update stopped before it finished.", action: "retry" }
  if (s === "problems") {
    var apps = appList(status.failed) || "An app"
    var left = apps + " could not be updated."
    if (status.restart === true) return { detail: "Restart to finish the update. " + left, action: "restart" }
    return { detail: left, action: "retry" }
  }
  if (s === "done" && status.restart === true) return { detail: "Restart to finish the update.", action: "restart" }

  var line = String(check || "")
  if (line === "") return { detail: "Checking for updates…", action: "" }
  if (line.indexOf("available ") === 0) return { detail: "Nova " + line.slice(10) + " is available.", action: "update" }
  if (line.indexOf("unfinished ") === 0) return { detail: "The update to Nova " + line.slice(11) + " did not finish.", action: "update" }
  if (line.indexOf("apps ") === 0) return { detail: "Updates for " + appList(line.slice(5).split(" ")) + " are available.", action: "update" }
  if (line === "repair") return { detail: "Nova is up to date, and this computer's drivers need a repair.", action: "repair" }
  if (line === "current") return { detail: "Nova and its apps are up to date.", action: "check" }
  return { detail: "Could not check for updates.", action: "check" }
}

// The bar's fill, 0 to 1, or -1 while how far is not known.
function fraction(status) {
  var p = Number(status && status.progress)
  return isFinite(p) && p >= 0 ? Math.min(1, p / 100) : -1
}

// What a failed run left undone besides: apps that did not build or go in.
// One with problems says them in its summary.
function leftOver(status, alive) {
  if (state(status, alive) !== "failed") return ""
  var failed = status.failed || []
  return failed.length > 0 ? appList(failed) + (failed.length > 1 ? " were" : " was") + " not updated." : ""
}

// The release a check found, for its notes.
function availableVersion(check) {
  var line = String(check || "")
  return line.indexOf("available ") === 0 ? line.slice(10) : ""
}

// `nova apps install --review` prints "commit <hash>" first, then the change.
function reviewCommit(text) {
  var m = /^commit ([0-9a-f]{40,64})\n/.exec(String(text || ""))
  return m ? m[1] : ""
}

function reviewBody(text) {
  return String(text || "").replace(/^commit [0-9a-f]{40,64}\n/, "")
}

// The run a reviewed recipe gets: that app alone, at that commit. Its
// arguments to nova-update-run, which UpdateRun.start puts the command before.
function approveArgs(pkg, commit) {
  return ["--apps-only", "--only", pkg, "--approve", pkg + "=" + commit]
}

// The last lines of the log, which is all a glance needs.
function tail(text, lines) {
  var all = String(text || "").replace(/\n$/, "").split("\n")
  return all.slice(Math.max(0, all.length - lines)).join("\n")
}
