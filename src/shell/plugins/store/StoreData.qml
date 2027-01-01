import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "StoreModel.js" as Model

// What the App Center knows and does, apart from its window (Panel.qml): the
// helpers of src/apps/bin, asked and told. Nothing here runs while the window
// is shut but a job somebody started, which is a service of its own.
Item {
  id: store

  property var shell: null

  // Whether the window is open, and the jobs file's lines as it opened: what
  // ended before that is not news.
  property bool following: false
  property int since: -1

  property var catalog: null
  property bool catalogFailed: false
  property bool flathubFailed: false
  property var installed: null
  property var jobs: ({ lines: 0, since: 0, ended: 0, jobs: {} })
  // Jobs clicked for that have not written anything: { id: lines there were }.
  property var asked: ({})
  // What `nova update check` said (Model.readUpdates), null until it did.
  property var updates: null
  // How many lines of jobs there were as it was asked anew.
  property int checkedAt: 0
  readonly property var updatable: Model.updatable(updates, jobs.jobs, installed, checkedAt)
  property bool checking: false
  property bool autoUpdate: false
  property string failure: ""

  readonly property var apps: catalog ? catalog.apps : []
  readonly property var missing: installed ? installed.missing : []
  readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/apps"

  // ---- what the pages ask -----------------------------------------------------

  function isAsked(id) {
    var line = asked[id]
    if (line === undefined) return false
    var job = jobs.jobs[id]
    return !(job && job.line >= line) && jobs.lines >= line
  }

  function statusOf(app) {
    return Model.status(app, installed, jobs.jobs[app.id] || null, isAsked(app.id))
  }

  function install(app, source) {
    if (source.kind === "aur") build(source.package)
    else ask("install", app, source)
  }

  function update(app) {
    var from = Model.installedFrom(app, installed)
    if (from) ask("update", app, from)
  }

  function remove(app) {
    var from = Model.installedFrom(app, installed)
    var listed = Model.offered(app, from.kind)
    ask("remove", app, Object.assign({}, from, { with: listed.with }))
  }

  function ask(action, app, source) {
    var kind = source.kind === "flathub" ? "flathub" : "repo"
    wait(app.id)
    run(["nova-apps-job", action, app.id, app.name, kind, source.app || source.package].concat(kind === "repo" ? source.with || [] : []))
  }

  function cancel(id) {
    run(["nova-apps-job", "cancel", id])
  }

  function setUp() {
    wait("setup")
    run(["nova-apps-job", "setup"])
  }

  // An AUR package is built in a terminal, by the user's own helper; paru,
  // from CachyOS, when there is none.
  function build(name) {
    run(["nova-apps-aur", "install", name])
  }

  function installHelper() {
    ask("install", { id: "paru", name: "paru" }, { kind: "repo", package: "paru", with: ["base-devel"] })
  }

  function launch(app) {
    var from = Model.installedFrom(app, installed)
    if (from) Quickshell.execDetached(["nova-apps-open", from.kind === "flathub" ? "flathub" : "repo", from.app || from.package].concat(from.desktop ? [from.desktop] : []))
  }

  function openSoftwareUpdate() {
    if (shell && typeof shell.summon === "function") shell.summon("nova.settings", JSON.stringify({ page: "updates" }))
  }

  function setAutoUpdate(on) {
    autoUpdate = on
    run(["nova-apps-autoupdate", on ? "on" : "off"])
  }

  function wait(id) {
    var next = Object.assign({}, asked)
    next[id] = jobs.lines
    asked = next
  }

  // One command at a time, in order; one that fails says why at the foot of
  // the window.
  property var queue: []
  function run(argv) {
    failure = ""
    queue = queue.concat([argv])
    if (!action.running) next()
  }
  function next() {
    if (queue.length === 0) return
    action.command = queue[0]
    queue = queue.slice(1)
    action.running = true
  }

  // ---- asking ---------------------------------------------------------------

  function readAll() {
    if (!catalogProc.running) catalogProc.running = true
    if (!refresh.running) refresh.running = true
    if (!auto.running) auto.running = true
    readInstalled()
    checkUpdates()
  }

  // Asked again while it reads, it reads once more: a job can end meanwhile.
  property bool stale: false
  function readInstalled() {
    stale = installedProc.running
    installedProc.running = true
  }

  function checkUpdates(anew) {
    if (checkProc.running) return
    checking = true
    checkProc.at = anew ? jobs.lines : checkedAt
    checkProc.command = ["nova", "update", "check", "--json"].concat(anew ? ["--refresh"] : [])
    checkProc.running = true
  }

  Process {
    id: catalogProc
    command: ["nova-apps-catalog"]
    stdout: StdioCollector {
      onStreamFinished: {
        var path = text.trim()
        if (path !== "" && path !== list.path) list.path = path
      }
    }
    onExited: exitCode => { if (exitCode !== 0 && !store.catalog) store.catalogFailed = true }
  }

  // Made anew, it is read again: nova-apps-refresh does it with Flathub's.
  WatchedFile {
    id: list
    onLoaded: {
      var read = Model.readCatalog(text())
      if (read) store.catalog = read
      store.catalogFailed = !store.catalog
    }
  }

  Process {
    id: refresh
    command: ["nova-apps-refresh"]
    onExited: exitCode => { store.flathubFailed = exitCode !== 0 }
  }

  Process {
    id: installedProc
    command: ["nova-apps-installed"]
    stdout: StdioCollector {
      onStreamFinished: {
        var read = Model.readInstalled(text)
        if (read) store.installed = read
      }
    }
    onExited: if (store.stale) store.readInstalled()
  }

  Process {
    id: checkProc
    property string said: ""
    property int at: 0
    stdout: StdioCollector { onStreamFinished: checkProc.said = text }
    onExited: {
      store.checking = false
      store.checkedAt = at
      store.updates = Model.readUpdates(said, store.catalog)
    }
  }
  onCatalogChanged: if (!checking) updates = Model.readUpdates(checkProc.said, catalog)

  Process {
    id: auto
    command: ["nova-apps-autoupdate"]
    stdout: StdioCollector { onStreamFinished: store.autoUpdate = text.trim() === "on" }
  }

  Process {
    id: action
    stderr: StdioCollector { id: errors }
    onExited: exitCode => {
      if (exitCode !== 0) {
        store.failure = Util.failureText(errors.text, "That did not work. Try again.")
        store.asked = ({})
      }
      store.next()
    }
  }

  // ---- the jobs ---------------------------------------------------------------

  // A file is seen to appear only in a folder that was there.
  Process {
    command: ["mkdir", "-p", store.runDir]
    running: true
    onExited: jobsFile.path = store.runDir + "/jobs"
  }

  function readJobs(from) {
    jobs = Model.readJobs(jobsFile.text(), from)
    since = jobs.since
  }

  onFollowingChanged: if (following && jobsFile.loaded) readJobs(Infinity)

  WatchedFile {
    id: jobsFile
    onLoaded: {
      var ended = store.jobs.ended
      store.readJobs(store.since < 0 ? Infinity : store.since)
      if (store.following && store.jobs.ended !== ended) store.readInstalled()
    }
    onLoadFailed: if (store.since < 0) store.since = 0
  }
}
