pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "Pictures.js" as Plan

// The one way the shell loads a picture another program names: an MPRIS
// player's cover, a tray icon and its menu's icons, a picture file copied to
// the clipboard, a file Quick Look shows, a file a picker shows a thumbnail
// of; and an icon by a name another program gives. The program
// may name a file that is a pipe or a device, and Qt, opening it, blocks the
// shell's picture loading (an Image's own file) or its whole main thread (a
// file through Quickshell's icon provider) for good, and with it the
// shell's quit; an SVG may name such a file in turn, and an icon's name can
// climb out of the theme to one (Pictures.js). So:
//
//   safe(source, version, options)
//                          what may be loaded of <source> (a path, a file://
//                          URL, an image:// URL as Quickshell hands a tray
//                          icon over): a file only from a copy
//                          nova-picture-copy made of it, once made ("" until
//                          then, and for one that cannot be copied); an
//                          icon by a plain name and pixels Quickshell holds
//                          as they are, but "" for a name the icon theme
//                          lacks (and its fallback), for which Quickshell
//                          would draw a placeholder, purple and black,
//                          where a tray icon shows its app's initial.
//                          Nothing from the network, but with
//                          <options> { web: true } (a player's cover) a
//                          picture at an https address, which
//                          nova-picture-copy fetches into a copy too: Qt
//                          never loads an address itself. <version> tells
//                          two pictures under one name apart (a player's
//                          covers, track by track); an address is one
//                          picture whatever it is. With { thumb: <px> }, a
//                          file's picture for a room <px> a side (a
//                          thumbnail in the file picker or the image
//                          picker, Quick Look's picture): a file up to 64
//                          MiB, kept as it is when its header says it is
//                          twice the room a side at most (4 times <px>
//                          squared pixels), else drawn no larger than
//                          <px> a side, by vips in Nova's sandbox (an
//                          AVIF and a HEIC too), or librsvg for an SVG;
//                          one past 16384 by 16384 pixels is refused.
//                          With { room: <px> } (the most pixels a side
//                          the picture is shown at: a tray icon's, a
//                          cover's), a file's, an app's icon's or an
//                          address's copy is kept so too, by its pixels
//                          for that room, as a thumbnail is, and read as
//                          one without a room is (5 MiB at most within 1
//                          s, an address's 1 MiB).
//   waiting(source, version, options)
//                          whether safe()'s copy of <source> is still being
//                          made: "" now, and maybe a picture soon.
//   icon(name)             the icon theme's icon <name>, checked
//                          (Quickshell.iconPath(name, true)); "" for none,
//                          and for a name that is more than a name.
//
// The copies are in $XDG_RUNTIME_DIR/nova/pictures/, which the shell's first
// copy empties, each named for this shell (<mark>), so that a shell started
// while another still runs writes over none of its copies. That first run
// does empty the other shell's copies too: the other keeps showing the
// pictures it has decoded, and none it had yet to load (two shells run at
// once only while one takes the other's place). A copy goes once more than
// <keep> are made, oldest first, but never one a picture on screen still
// shows (a tray icon's); a thumbnail goes as soon as none does. Files are
// copied in one run of nova-picture-copy (src/shell/pictures) at a time
// (copier), <batch> at most, addresses fetched in another (fetcher), the
// newest asked for alone, and thumbnails drawn in a third (thumbnailer),
// <thumbBatch> at a time, so that a slow server or a folder of photos holds
// up no icon's copy. safe() is called from a binding, the picture's source
// (from a script, as Qt.binding(() => Pictures.safe(...)): an answer set
// once is never copied), which reads its picture's own note (notes, a
// QtObject a key): a change to one picture has the bindings on it alone ask
// again, not every binding on safe() (a folder of a thousand thumbnails,
// each asking again at every run). As each run starts, the bindings on the
// pictures asked for ask again (a roll call), and what none asks for any
// more is no longer waited on, so that an app whose tray icon changes a
// hundred times a second holds up no other's copy with the pictures it no
// longer shows; as each run ends, the bindings on the pictures it may let go
// do (every thumbnail, and past <keep> every copy). A fetch that failed is
// tried again when asked for 2 minutes later (the next track's cover, at the
// same address, or a roll call). A run's command line is kept to
// <runBytes>, the rest waiting for the next run, and the jobs of one that
// could not start (a command line the kernel refuses, E2BIG) are each tried
// again in a run of their own, so that one job cannot take another's copy
// down with it; one that cannot start alone is tried again a second later,
// three times.
// tests/unit/shell/picture-paths.bats finds a picture loaded, or an icon
// looked up, another way.
QtObject {
  id: pictures

  readonly property string folder: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  readonly property string mark: Date.now().toString(36) + Math.floor(Math.random() * 1679616).toString(36)
  readonly property int keep: 32
  readonly property int batch: 16
  readonly property int thumbBatch: 4
  // A run's command line, at most, but for a job alone: well under what
  // the kernel takes (ARG_MAX, a quarter of the stack's limit, 2 MiB at
  // 8 MiB).
  readonly property int runBytes: 262144
  // Set apart for the tests: how long a failed fetch is kept, and the
  // copier, found on PATH (/usr/lib/nova/bin; one that is not there cannot
  // start).
  property int retryAfter: 120000
  property string program: "nova-picture-copy"

  // What each picture asked for has become, by its key (Pictures.js): the
  // copy's URL, or "" for none. Changed in place, as are the rest, so that
  // asking from a binding changes nothing a binding reads: a binding hears
  // of its own picture by its note.
  property var made: ({})
  // Asked for and not copied yet, by key.
  property var asked: ({})
  // The copy's file of each key made, the keys made, oldest first, and the
  // copies to remove at the next run.
  property var files: ({})
  property var order: []
  property var dropped: []
  // When each key was last asked for, by <seen.now>: the count of the
  // answers given, as each new answer has every binding on safe() ask
  // again, the ones of a picture on screen. A key asked for at the last
  // answer is on screen.
  property var seen: ({ now: 0 })
  property var asks: ({})
  // Each key's note, made as a binding first reads it: its tick, which
  // every binding on safe() or waiting() for that key reads, goes up when
  // its picture is made, or as a roll call asks those bindings again.
  // It goes with the key, once no binding asks for it.
  property var notes: ({})
  property Component note: Component {
    QtObject {
      property int tick: 0
    }
  }
  // When a fetch failed, by key, how many runs a key's job could not start
  // in alone, the keys to try alone after a run of several could not, and
  // the keys waiting a second to be asked again after one.
  property var failed: ({})
  property var tries: ({})
  property var alone: ({})
  property var resting: ({})
  property int count: 0
  // The folder's emptying asked of a run, and that run over: until it is,
  // no other run starts, as it would empty the other's copies.
  property bool cleared: false
  property bool emptied: false

  function icon(name) {
    return Plan.isIconName(name) ? Quickshell.iconPath(name, true) : ""
  }

  // The key safe() keeps <source>'s copy by, or "" for a source loaded as
  // it is, or not at all (and the URL it is then, in <out>).
  function keyOf(source, version, options, out) {
    const plan = Plan.plan(source, options)
    if (plan.kind === "as-is") out.url = themed(plan.url)
    if (plan.kind === "as-is" || plan.kind === "none") return ""
    // The theme's icon first, as Quickshell looks: the app's folder holds
    // the ones the theme lacks.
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

  // An icon by a plain name (image://icon/<name>[?fallback=<name>]) as it
  // is, or "" when the theme has neither; any other URL as it is.
  function themed(url) {
    const named = /^image:\/\/icon\/([^?]+)(?:\?fallback=(.+))?$/.exec(url)
    if (!named || icon(named[1]) !== "" || (named[2] !== undefined && icon(named[2]) !== "")) return url
    return ""
  }

  // A fetch that failed long enough ago to try again.
  function stale(key, url) {
    return url === "" && failed[key] !== undefined && Date.now() - failed[key] > retryAfter
  }

  // The note of <key>, its tick read, so that the binding reading it asks
  // again when it goes up.
  function heard(key) {
    let note = notes[key]
    if (note === undefined) note = notes[key] = pictures.note.createObject(pictures)
    return note.tick
  }

  // The bindings on <keys> asked again, now: a roll call of them.
  function call(keys) {
    for (const key of keys) {
      const note = notes[key]
      if (note !== undefined) note.tick++
    }
  }

  // <key>'s note gone, when no binding asks for it any more.
  function forget(key) {
    const note = notes[key]
    if (note === undefined) return
    delete notes[key]
    note.destroy()
  }

  function safe(source, version, options) {
    const out = { url: "" }
    const key = keyOf(source, version, options, out)
    if (key === "") return out.url
    heard(key)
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
    if (key === "") return false
    heard(key)
    return made[key] === undefined || asked[key] !== undefined
  }

  // The pictures asked for, copied in one run of nova-picture-copy a lane
  // (the files', the thumbnails', the addresses'), each once its run before
  // has ended.
  function copyAsked() {
    seen.now++
    // An address that failed is asked for again once its failure is old
    // enough: the bindings on those ask again.
    call(Object.keys(failed))
    // Each lane's keys, sorted before any roll call lets one go.
    const files = [], thumbs = [], web = []
    for (const key of Object.keys(asked)) {
      if (resting[key]) continue
      const kind = asked[key].kind
      if (kind === "web") web.push(key)
      else if (kind === "thumb") thumbs.push(key)
      else files.push(key)
    }
    if (free(copier)) start(copier, some(files, batch))
    if (free(thumbnailer)) start(thumbnailer, some(thumbs, thumbBatch))
    // The newest address asked for alone: a player skipped through leaves
    // the covers before it unfetched, until asked for again.
    if (fetcher.running || web.length === 0) return
    const newest = web.slice().reverse().find(key => present(key))
    for (const key of web) if (key !== newest && asked[key] !== undefined) delete asked[key]
    if (newest !== undefined) start(fetcher, [newest])
  }

  // Whether <lane> may start a run now.
  function free(lane) {
    return !lane.running && !(cleared && !emptied)
  }

  // Whether a binding still asks for <key>, each binding on it asked again
  // (a roll call of that picture alone, once a turn): one none asks for any
  // more is let go.
  function present(key) {
    if (asks[key] !== seen.now) call([key])
    if (asks[key] === seen.now) return true
    delete asked[key]
    delete tries[key]
    delete alone[key]
    delete resting[key]
    if (made[key] === undefined) forget(key)
    return false
  }

  // The first <most> of <keys> a binding still asks for, oldest first, or
  // the first such to be tried alone, alone: a roll call of those, and of
  // the ones before them none asks for any more, let go (present).
  function some(keys, most) {
    const lone = keys.find(key => alone[key] && present(key))
    if (lone !== undefined) return [lone]
    const live = []
    for (const key of keys) {
      if (live.length === most) break
      if (present(key)) live.push(key)
    }
    return live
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
    const jobs = []
    let size = args.reduce((sum, word) => sum + Plan.bytes(word) + 1, 0)
    for (const key of keys) {
      const plan = asked[key]
      const to = folder + mark + "-" + (count + 1)
      // A picture for a room says so first (room <px>), but a thumbnail,
      // whose job has its own.
      const room = plan.px !== undefined && plan.kind !== "thumb" ? ["room", String(plan.px)] : []
      const job = room.concat(plan.kind === "icon" ? ["icon", plan.dirs.join(":"), plan.name, to]
        : plan.kind === "web" ? ["web", plan.url, to]
        : plan.kind === "thumb" ? ["thumb", String(plan.px), plan.path, to]
        : ["file", plan.path, to])
      const cost = job.reduce((sum, word) => sum + Plan.bytes(word) + 1, 0)
      if (jobs.length > 0 && size + cost > runBytes) break
      size += cost
      count++
      args.push(...job)
      jobs.push({ key: key, to: to, web: plan.kind === "web" })
    }
    lane.jobs = jobs
    lane.heard = false
    lane.command = [program].concat(args)
    lane.running = true
  }

  // Each job's answer, in order; one not given (a run cut short) is a no.
  // The jobs of a run that could not start are asked again, each alone, and
  // one that could not start alone a second later, three times.
  function copied(lane, lines, started) {
    const jobs = lane.jobs
    lane.jobs = []
    // A run that could not start emptied nothing: the next one does.
    if (lane.clearing && started) emptied = true
    else if (lane.clearing) cleared = false
    const answered = []
    let kept = order.slice()
    // A run that could not start removed nothing: the next one does.
    const gone = started ? dropped.slice() : lane.drops.concat(dropped)
    lane.drops = []
    let again = false
    jobs.forEach((job, i) => {
      if (!started && jobs.length > 1) {
        alone[job.key] = true
        return
      }
      if (!started && (tries[job.key] = (tries[job.key] || 0) + 1) < 3) {
        resting[job.key] = true
        again = true
        return
      }
      delete asked[job.key]
      delete tries[job.key]
      delete alone[job.key]
      const ok = lines[i] === "ok"
      if (files[job.key]) gone.push(files[job.key])
      delete files[job.key]
      made[job.key] = ok ? Util.fileUrl(job.to) : ""
      answered.push(job.key)
      if (ok) files[job.key] = job.to
      if (!ok && job.web) failed[job.key] = Date.now()
      else delete failed[job.key]
      kept = kept.filter(key => key !== job.key)
      kept.push(job.key)
    })
    // Past <keep>, the oldest go that no picture on screen shows, and every
    // thumbnail none shows; one asked for again is copied again. The
    // bindings on the pictures answered ask again, so showing them, and on
    // the addresses that failed; then those on each that may go, saying
    // whether it is on screen: a roll call of them alone.
    let over = kept.length - keep
    seen.now++
    call(answered.concat(Object.keys(failed)))
    kept = kept.filter(key => {
      if (over <= 0 && key.indexOf("thumb\n") !== 0) return true
      if (asks[key] !== seen.now) call([key])
      if (asks[key] === seen.now) return true
      over--
      if (files[key]) gone.push(files[key])
      delete files[key]
      delete made[key]
      delete asks[key]
      delete failed[key]
      if (asked[key] === undefined) forget(key)
      return false
    })
    order = kept
    dropped = gone
    if (again) retry.restart()
    Qt.callLater(pictures.copyAsked)
  }

  property Timer retry: Timer {
    interval: 1000
    onTriggered: {
      for (const key of Object.keys(pictures.resting)) delete pictures.resting[key]
      pictures.copyAsked()
    }
  }

  // A run of nova-picture-copy. One that cannot start is never heard to
  // exit, only to stop (docs/ARCHITECTURE.md).
  component Lane: Process {
    id: lane
    property var jobs: []
    // The copies it was to remove.
    property var drops: []
    property bool heard: false
    property bool clearing: false
    signal answered(var lines, bool started)
    // At the end of each run, or the run before's words stay when one says
    // none.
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
