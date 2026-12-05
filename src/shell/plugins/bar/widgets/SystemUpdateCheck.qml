import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import qs.Ui
import "../../../Commons/Updates.js" as Updates

// What the update badge (SystemUpdate.qml) shows, and where a click on it
// goes, asked once for every screen's copy of it, while a copy holds it:
// nova-update-check every six hours, again once an update run says it is
// done, Nova's or the apps', and after a check that had no answer: once
// NetworkManager says the computer is online, or, online, once half an hour
// on. Its answers are said as a
// notification by the check itself (--notify), once. Settings → Software
// Update asks the same check, and hands its answer to heard() here too; the
// App Center hands what it finds of Chrome and VS Code to heardApps().
BarWidgetService {
  id: check

  // What waits, in the tooltip's words; "" while nothing does.
  property string waiting: ""
  // Where a click goes: "settings" while Nova has an update (Settings says
  // the apps' too), "store" for the apps' alone (the App Center's Updates).
  property string opens: "settings"
  // The last answer, as Commons/Updates.js reads it: Nova's part, and the
  // apps behind.
  property var said: null

  // Only while a copy holds it.
  function refresh() {
    if (!wanted || checker.running) return
    retry.stop()
    onlineAtStart = online
    checker.running = true
  }

  // NetworkManager's word on the connection, through Quickshell; a property,
  // so that tests/qml/system-update-test.qml can say it instead.
  property var networking: Networking
  readonly property bool online: networking.connectivity === NetworkConnectivity.Full
  // The last check had no answer: offline, as a session often still is when
  // its bar starts. It is asked again once NetworkManager says the computer
  // is online, not at the next of the six-hourly checks, and not on a timer:
  // asked every five minutes, an offline laptop ran the check (eighteen
  // programs) for nothing all day. One that began offline and ended online
  // (the network came up while it waited for its answer, as at login) is
  // asked again as it ends, once. One that fails online (the mirror or
  // GitHub not answering, a network online in name only) is asked once more
  // half an hour on; failing again, it waits for the six-hourly one, or for
  // the next time the computer comes online.
  property bool missed: false
  property bool onlineAtStart: false
  // The half-hour retry was asked since the last answer, or the last
  // six-hourly check.
  property bool retried: false
  // A property, so that the test can wait less.
  property int retryAfter: 30 * 60 * 1000

  function clear() {
    waiting = ""
  }

  // nova-update-check's answer, a line: Nova's part ("available <version>",
  // "unfinished <version>", "repair"), then the apps behind ("apps
  // <app>..."), or "current" (Commons/Updates.js). Another answer leaves the
  // badge as it is. A repair alone lights none: Settings offers it and every
  // update makes it, and one declined would keep the badge lit for good.
  function heard(answer) {
    const parsed = Updates.parse(answer)
    if (!parsed) return
    said = parsed
    show()
  }

  // What the App Center found of Chrome and VS Code: the packages behind.
  // Nova's part stays as the last answer had it.
  function heardApps(packages) {
    said = Object.assign({ nova: "current", version: "" }, said || {}, { apps: packages || [] })
    show()
  }

  function show() {
    const nova = said.nova
    const apps = said.apps.length > 0
    if (nova === "available") waiting = "Nova " + said.version + (apps ? " and app updates are available" : " is available")
    else if (nova === "unfinished") waiting = "The update to Nova " + said.version + " did not finish"
    else if (apps) waiting = "App updates are available"
    else waiting = ""
    opens = Updates.novaWaits(said) || !apps ? "settings" : "store"
  }

  // Kept as a property: tests/qml/system-update-test.qml sees it run and end.
  property Process checker: Process {
    command: ["nova-update-check", "--notify"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: check.heard(String(text).trim())
    }
    onExited: function(exitCode) {
      check.missed = exitCode !== 0
      if (!check.missed) {
        check.retried = false
        return
      }
      if (!check.online) return
      if (!check.onlineAtStart) {
        check.refresh()
        return
      }
      if (check.retried) return
      check.retried = true
      check.retry.restart()
    }
  }

  onOnlineChanged: if (missed && online) refresh()

  // Kept as a property: tests/qml/system-update-offline-test.qml sees it.
  property Timer retry: Timer {
    interval: check.retryAfter
    onTriggered: check.refresh()
  }

  Timer {
    interval: 6 * 60 * 60 * 1000
    running: check.wanted
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      check.retried = false
      check.refresh()
    }
  }

  // An update run keeps its state in $XDG_RUNTIME_DIR/nova/update/:
  // status.json for Nova's, apps.json for the apps'. Its directory is made
  // first, as a file can be watched only in a directory that is there.
  readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/update"
  property bool runDirMade: false

  onWantedChanged: {
    if (!wanted) {
      missed = false
      retried = false
      retry.stop()
    } else if (!runDirMade && !mkdir.running) mkdir.running = true
  }

  Process {
    id: mkdir
    command: ["mkdir", "-p", check.runDir]
    onExited: check.runDirMade = true
  }

  // Nova updated, or the apps, with or without an app that could not be.
  component RunFile: WatchedFile {
    property string name: ""
    path: check.wanted && check.runDirMade ? check.runDir + "/" + name + ".json" : ""
    onLoaded: {
      let state = ""
      try {
        state = JSON.parse(text()).state
      } catch (error) {
        return
      }
      if (state === "done" || state === "problems") check.refresh()
    }
  }

  RunFile { name: "status" }
  RunFile { name: "apps" }
}
