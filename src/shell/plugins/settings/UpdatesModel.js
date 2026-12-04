.import "../../Commons/Updates.js" as Updates

// What Software Update says of Nova, from nova update --check's line (read
// by Updates.parse: Nova's part, then the apps behind; "" while it is asked,
// "error" when it could not be) and the status.json of Nova's own run
// ({state, text, progress, version, error, restart, scope}), and the button
// beside it. The apps are the App Center's: here only whether it has
// updates for them.
// A run's state is "running", then "done", "problems" (Nova updated, an app
// not, from a run that had both), "failed" or "cancelled".

// "flathub" stands for the apps from Flathub, which nova update brings up to
// date together after the rest. The welcome names its apps by these.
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

// A message ended as a sentence: with its own full stop, which most of the
// root half's already have, or with one added.
function sentence(text) {
  var t = String(text || "").replace(/\s+$/, "")
  return /[.!?…]$/.test(t) ? t : t + "."
}

// {detail, action}: action is "update", "repair", "check", "restart", "retry"
// or "". A repair is made by the same run as an update. <appsBusy>: the App
// Center's run of the apps is under way, and Nova's waits for it.
function summary(status, check, alive, appsBusy) {
  var s = Updates.runState(status, alive)
  // A run that had the apps too: Nova is in, and the apps are the App
  // Center's to say.
  if (s === "problems") s = "done"
  if (s === "running") return { detail: (status.text || "Updating") + "…", action: "" }
  if (appsBusy) return { detail: "The App Center is updating apps. Nova can be updated once that is done, or stopped there.", action: "" }
  if (s === "failed") return { detail: "The update did not finish: " + sentence(status.error || "it failed"), action: "retry" }
  if (s === "stopped") return { detail: "The update stopped before it finished.", action: "retry" }
  if (s === "done" && status.restart === true) return { detail: "Restart to finish the update.", action: "restart" }

  if (String(check || "") === "") return { detail: "Checking for updates…", action: "" }
  var said = Updates.parse(check)
  if (!said) return { detail: "Could not check for updates.", action: "check" }
  if (said.nova === "available") return { detail: "Nova " + said.version + " is available.", action: "update" }
  if (said.nova === "unfinished") return { detail: "The update to Nova " + said.version + " did not finish.", action: "update" }
  if (said.nova === "repair") return { detail: "Nova is up to date, and this computer's drivers need a repair.", action: "repair" }
  return { detail: "Nova is up to date.", action: "check" }
}

// Whether the check found apps behind, which the App Center updates.
function appsWaiting(check) {
  var said = Updates.parse(check)
  return !!said && said.apps.length > 0
}

// The release a check found, for its notes.
function availableVersion(check) {
  var said = Updates.parse(check)
  return said && said.nova === "available" ? said.version : ""
}

// The last lines of the log, which is all a glance needs.
function tail(text, lines) {
  var all = String(text || "").replace(/\n$/, "").split("\n")
  return all.slice(Math.max(0, all.length - lines)).join("\n")
}
