.pragma library

// nova-update-check's line, for the bar's update badge: what waits on Nova's
// side, "available <version>", "unfinished <version>" (an update that did not
// finish) or "repair" (one that needs no release), then the apps behind, "apps
// <package>..."; "current" when nothing waits.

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
