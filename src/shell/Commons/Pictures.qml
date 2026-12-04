pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "Pictures.js" as Plan

// The one way the shell loads a picture another program names: an MPRIS
// player's cover, a tray icon and its menu's icons, a picture file copied to
// the clipboard; and an icon by a name another program gives. The program
// may name a file that is a pipe or a device, and Qt, opening it, blocks the
// shell's picture loading (an Image's own file) or its whole main thread (a
// file through Quickshell's icon provider) for good, and with it the
// shell's quit; an icon's name can climb out of the theme to such a file
// (Pictures.js). So:
//
//   safe(source, version)  what may be loaded of <source> (a path, a file://
//                          URL, an image:// URL as Quickshell hands a tray
//                          icon over): a file only from a copy
//                          picture-copy.sh made of it, once made ("" until
//                          then, and for one that cannot be copied); an
//                          icon by a plain name and pixels Quickshell holds
//                          as they are; nothing from the network.
//                          <version> tells two pictures under one name
//                          apart (a player's covers, track by track).
//   icon(name)             the icon theme's icon <name>, checked
//                          (Quickshell.iconPath(name, true)); "" for none,
//                          and for a name that is more than a name.
//
// A copy is kept while it is one of the newest <keep>, in
// $XDG_RUNTIME_DIR/nova/pictures/, which the shell's first copy empties.
// tests/unit/shell/picture-paths.bats finds a picture loaded, or an icon
// looked up, another way.
QtObject {
  id: pictures

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  // Beside this file, decoded: resolvedUrl percent-encodes.
  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("picture-copy.sh")).replace(/^file:\/\//, ""))
  readonly property int keep: 32

  // What each picture asked for has become, by its key (Pictures.js): the
  // copy's URL, or "" for none. A new object each time, so that every
  // binding on safe() reads it again.
  property var made: ({})
  // Asked for and not copied yet, by key; changed in place, so that asking
  // from a binding changes nothing a binding reads.
  property var asked: ({})
  // The copy's file of each key made, the keys made, oldest first, and the
  // copies to remove at the next run.
  property var files: ({})
  property var order: []
  property var dropped: []
  property int count: 0
  property bool cleared: false

  function icon(name) {
    return Plan.isIconName(name) ? Quickshell.iconPath(name, true) : ""
  }

  function safe(source, version) {
    const plan = Plan.plan(source)
    if (plan.kind === "as-is") return plan.url
    if (plan.kind === "none") return ""
    // The theme's icon first, as Quickshell looks: the app's folder holds
    // the ones the theme lacks.
    if (plan.kind === "icon") {
      const themed = icon(plan.name)
      if (themed !== "") return themed
    }
    const key = Plan.key(plan, version)
    const url = made[key]
    if (url !== undefined) return url
    if (!asked[key]) {
      asked[key] = plan
      Qt.callLater(pictures.copyAsked)
    }
    return ""
  }

  // The pictures asked for, copied in one run of picture-copy.sh, once the
  // run before has ended.
  function copyAsked() {
    if (copier.running) return
    const keys = Object.keys(asked)
    if (keys.length === 0) return
    const args = []
    if (!cleared) {
      args.push("clear", folder)
      cleared = true
    }
    for (const file of dropped) args.push("drop", file)
    dropped = []
    const jobs = []
    for (const key of keys) {
      const plan = asked[key]
      const to = folder + (++count)
      if (plan.kind === "icon") args.push("icon", plan.dirs.join(":"), plan.name, to)
      else args.push("file", plan.path, to)
      jobs.push({ key: key, to: to })
    }
    copier.jobs = jobs
    copier.heard = false
    copier.command = ["bash", script].concat(args)
    copier.running = true
  }

  // Each job's answer, in order; one not given (a run cut short, or one
  // that could not start) is a no.
  function copied(lines) {
    const jobs = copier.jobs
    copier.jobs = []
    const now = Object.assign({}, made)
    const kept = order.slice()
    const gone = dropped.slice()
    jobs.forEach((job, i) => {
      delete asked[job.key]
      const ok = lines[i] === "ok"
      now[job.key] = ok ? Util.fileUrl(job.to) : ""
      if (ok) files[job.key] = job.to
      kept.push(job.key)
    })
    // The oldest past <keep> go; one asked for again is copied again.
    while (kept.length > keep) {
      const old = kept.shift()
      if (files[old]) gone.push(files[old])
      delete files[old]
      delete now[old]
    }
    order = kept
    dropped = gone
    made = now
    Qt.callLater(pictures.copyAsked)
  }

  // A run that cannot start is never heard to exit, only to stop
  // (docs/ARCHITECTURE.md): its jobs are noes all the same.
  property Process copier: Process {
    property var jobs: []
    property bool heard: false
    // At the end of each run, or the run before's words stay when one says
    // none.
    stdout: StdioCollector {
      id: answers
      waitForEnd: true
    }
    onExited: {
      heard = true
      pictures.copied(String(answers.text || "").split("\n"))
    }
    onRunningChanged: if (!running && !heard && jobs.length > 0) pictures.copied([])
  }
}
