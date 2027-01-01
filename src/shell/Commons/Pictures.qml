pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "Pictures.js" as Plan

// The one way the shell loads a picture another program names: a player's
// cover, a tray icon, a copied file, a preview, a thumbnail. Such a file may be
// a pipe, which would stop the thread that opens it, or an SVG that names one;
// so it is drawn from a copy picture-copy.sh makes of it.
//
//   safe(source, version, options)
//       What may be loaded of <source>, a path or a URL: a file's copy, ""
//       until it is made and where there can be none; an icon's name and pixels
//       Quickshell holds as they are. Called from a binding, as the answer
//       changes. <version> tells two pictures under one name apart. <options>:
//       { web: true } takes an https address too; { room: <px> } is the most
//       pixels a side it is shown at, and { thumb: <px> } the same for a
//       file of any size: a larger one is drawn smaller.
//   waiting(source, version, options)
//       Whether that copy is still being made.
//   icon(name)
//       The icon theme's icon, or "".
//
// Copies are in $XDG_RUNTIME_DIR/nova/pictures, which the shell's first run
// empties. They are made in three lanes, so that a slow server or a folder of
// photos holds up no icon. As each run starts every binding on safe() asks
// again: what none asks for any more is not waited for, and once more than
// <keep> are made the oldest that none shows go.
QtObject {
  id: pictures

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  readonly property string mark: Date.now().toString(36) + Math.floor(Math.random() * 1679616).toString(36)
  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("picture-copy.sh")).replace(/^file:\/\//, ""))
  readonly property int keep: 32
  readonly property int batch: 16
  readonly property int thumbBatch: 4
  // How long a failed fetch is kept; and what runs the script.
  property int retryAfter: 120000
  property string program: "bash"

  // What each picture asked for has become, by its key (Pictures.js): its
  // copy's URL, or "". A new object each time, so that bindings are told; what
  // follows is changed in place, so that asking changes nothing they read.
  property var made: ({})
  // Asked for and not copied yet.
  property var asked: ({})
  // Each key's copy, the keys from the oldest, and the copies to remove.
  property var files: ({})
  property var order: []
  property var dropped: []
  // When each key was last asked for, in answers given: one asked for since
  // the last is on screen. And when a fetch failed.
  property var seen: ({ now: 0 })
  property var asks: ({})
  property var failed: ({})
  property int count: 0
  // The folder's emptying, asked of a run, and done: no other run starts
  // between the two.
  property bool cleared: false
  property bool emptied: false

  function icon(name) {
    return Plan.isIconName(name) ? Quickshell.iconPath(name, true) : ""
  }

  // The key <source>'s copy is kept by, or "" for what is loaded as it is
  // (then in <out>), or not at all.
  function keyOf(source, version, options, out) {
    const plan = Plan.plan(source, options)
    if (plan.kind === "as-is") out.url = themed(plan.url)
    if (plan.kind === "as-is" || plan.kind === "none") return ""
    // The theme's icon first: the app's folder holds those it lacks.
    if (plan.kind === "icon") {
      const themed = icon(plan.name)
      if (themed !== "") {
        out.url = themed
        return ""
      }
    }
    out.plan = plan
    return Plan.key(plan, version)
  }

  // "" for an icon the theme lacks, for which Quickshell would draw a purple
  // square; any other URL as it is.
  function themed(url) {
    const named = /^image:\/\/icon\/([^?]+)(?:\?fallback=(.+))?$/.exec(url)
    if (!named || icon(named[1]) !== "" || (named[2] !== undefined && icon(named[2]) !== "")) return url
    return ""
  }

  function stale(key, url) {
    return url === "" && failed[key] !== undefined && Date.now() - failed[key] > retryAfter
  }

  function safe(source, version, options) {
    const out = { url: "" }
    const key = keyOf(source, version, options, out)
    if (key === "") return out.url
    asks[key] = seen.now
    const url = made[key]
    if (url !== undefined && !stale(key, url)) return url
    if (!asked[key]) {
      asked[key] = out.plan
      Qt.callLater(pictures.copyAsked)
    }
    return ""
  }

  function waiting(source, version, options) {
    const key = keyOf(source, version, options, {})
    return key !== "" && (made[key] === undefined || asked[key] !== undefined)
  }

  function copyAsked() {
    rollCall()
    const keys = Object.keys(asked)
    start(copier, keys.filter(key => asked[key].kind !== "web" && asked[key].kind !== "thumb").slice(0, batch))
    start(thumbnailer, keys.filter(key => asked[key].kind === "thumb").slice(0, thumbBatch))
    // The newest address alone: a player skipped through leaves the covers
    // before it.
    const web = keys.filter(key => asked[key].kind === "web")
    if (fetcher.running || web.length === 0) return
    for (const key of web.slice(0, -1)) delete asked[key]
    start(fetcher, web.slice(-1))
  }

  function rollCall() {
    seen.now++
    made = Object.assign({}, made)
    for (const key of Object.keys(asked)) if (asks[key] !== seen.now) delete asked[key]
  }

  function start(lane, keys) {
    if (lane.running || keys.length === 0 || (cleared && !emptied)) return
    const args = []
    lane.clearing = !cleared
    if (!cleared) {
      args.push("clear", folder)
      cleared = true
    }
    for (const file of dropped) args.push("drop", file)
    lane.drops = dropped
    dropped = []
    lane.jobs = keys.map(key => {
      const plan = asked[key]
      const to = folder + mark + "-" + ++count
      if (plan.px !== undefined && plan.kind !== "thumb") args.push("room", String(plan.px))
      if (plan.kind === "icon") args.push("icon", plan.dirs.join(":"), plan.name, to)
      else if (plan.kind === "web") args.push("web", plan.url, to)
      else if (plan.kind === "thumb") args.push("thumb", String(plan.px), plan.path, to)
      else args.push("file", plan.path, to)
      return { key: key, to: to, web: plan.kind === "web" }
    })
    lane.heard = false
    lane.command = [program, script].concat(args)
    lane.running = true
  }

  // Each job's answer, in order; one not given is a no. A run that could not
  // start emptied and removed nothing: the next one does.
  function copied(lane, lines, started) {
    const now = Object.assign({}, made)
    let kept = order.slice()
    const gone = started ? dropped.slice() : lane.drops.concat(dropped)
    if (lane.clearing && started) emptied = true
    else if (lane.clearing) cleared = false
    lane.jobs.forEach((job, i) => {
      const ok = lines[i] === "ok"
      if (files[job.key]) gone.push(files[job.key])
      delete asked[job.key]
      delete files[job.key]
      delete failed[job.key]
      now[job.key] = ok ? Util.fileUrl(job.to) : ""
      if (ok) files[job.key] = job.to
      else if (job.web) failed[job.key] = Date.now()
      kept = kept.filter(key => key !== job.key)
      kept.push(job.key)
    })
    lane.jobs = []
    lane.drops = []
    // Past <keep>, the oldest that no picture on screen shows go, and every
    // thumbnail that none shows.
    let over = kept.length - keep
    kept = kept.filter(key => {
      if (asks[key] === seen.now || (over <= 0 && key.indexOf("thumb\n") !== 0)) return true
      over--
      if (files[key]) gone.push(files[key])
      delete files[key]
      delete now[key]
      delete asks[key]
      delete failed[key]
      return false
    })
    order = kept
    dropped = gone
    seen.now++
    made = now
    Qt.callLater(pictures.copyAsked)
  }

  // One that cannot start is never heard to exit, only to stop.
  component Lane: Process {
    id: lane
    property var jobs: []
    property var drops: []
    property bool heard: false
    property bool clearing: false
    signal answered(var lines, bool started)
    stdout: StdioCollector {
      id: answers
      waitForEnd: true
    }
    onExited: {
      heard = true
      lane.answered(String(answers.text || "").split("\n"), true)
    }
    onRunningChanged: if (!running && !heard && jobs.length > 0) lane.answered([], false)
  }

  property Lane copier: Lane {
    onAnswered: (lines, started) => pictures.copied(pictures.copier, lines, started)
  }
  property Lane fetcher: Lane {
    onAnswered: (lines, started) => pictures.copied(pictures.fetcher, lines, started)
  }
  property Lane thumbnailer: Lane {
    onAnswered: (lines, started) => pictures.copied(pictures.thumbnailer, lines, started)
  }
}
