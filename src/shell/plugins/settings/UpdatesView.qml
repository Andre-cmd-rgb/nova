import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "UpdatesModel.js" as Model

// Software Update, in Settings: Nova's version, whether a newer one is out,
// and the update itself with no terminal (nova-update-run --system-only): a
// bar for how far it is, its output under Details, and a restart where one
// finishes it. Nova alone: the apps outside its release (Chrome, VS Code,
// Flathub's) are the App Center's Updates, which this only points to when
// some have an update, as macOS's Software Update leaves apps to the App
// Store.
//
// UpdateRun follows the run: closed and opened again, the page finds it where
// it is. The apps' run is followed too, as both are one service: while it
// runs, Nova's waits. The bar's update badge asks nova-update-check the same
// question, every six hours: what this page hears, the badge is told at
// once, so that the two never disagree in between.
//
// It is a Section of Settings: Nova's row, then the run's line and output
// joined under it, then a row that points to the App Center while apps have
// updates, then what Settings adds (whether it takes release candidates).
Section {
  id: root

  // Set by Settings, for the badge's service.
  property var shell: null
  property string version: ""
  // A run ended: Settings reads its state again.
  signal finished()
  // Check was pressed: Settings looks for firmware too.
  signal checking()

  readonly property string releases: "https://github.com/Andre-cmd-rgb/nova/releases/tag/v"
  property string check: ""
  property bool details: false
  property string logText: ""
  property string lastState: ""

  UpdateRun { id: run }
  UpdateRun {
    id: appsRun
    name: "apps"
    // An apps' run that ended may have left apps the check found.
    onRunningChanged: if (!running && !checkProc.running) checkProc.running = true
  }
  readonly property var status: run.status
  readonly property bool alive: run.alive
  // Not `state`, which is Item's own.
  readonly property string runState: run.state
  readonly property bool running: run.running
  readonly property bool ended: runState === "failed" || runState === "stopped"
  readonly property var summary: Model.summary(status, check, alive, appsRun.running)
  readonly property real fraction: run.fraction
  readonly property string available: running ? "" : Model.availableVersion(check)
  // Whether the run's output shows.
  readonly property bool logShown: details && (running || ended)

  spacing: Style.space(8)

  Component.onCompleted: checkProc.running = true

  onRunStateChanged: {
    if (lastState === "running" && (runState === "done" || runState === "problems" || runState === "failed")) {
      if (!checkProc.running) checkProc.running = true
      root.finished()
    }
    lastState = runState
  }

  function start(args) {
    details = false
    run.start(args)
  }

  function act(action) {
    if (action === "update" || action === "repair" || action === "retry") start(["--system-only"])
    else if (action === "restart") Util.execArgv(["nova-system-reboot"])
    else if (action === "check") {
      if (!checkProc.running) checkProc.running = true
      root.checking()
    }
  }

  FileView {
    id: logFile
    path: root.details ? run.dir + "/status.log" : ""
    watchChanges: true
    printErrors: false
    onLoaded: root.logText = Model.tail(text(), 200)
    // pacman writes a line at a time: twice a second is enough to read.
    onFileChanged: if (!logTimer.running) logTimer.start()
  }

  Timer {
    id: logTimer
    interval: 500
    onTriggered: logFile.reload()
  }

  // The badge's service (SystemUpdateCheck.qml) takes the answer as if it
  // had asked: one that says nothing it knows (an error) leaves it as it is.
  function tellBadge(answer) {
    var badge = shell && typeof shell.serviceFor === "function" ? shell.serviceFor("nova.system-update") : null
    if (badge && typeof badge.heard === "function") badge.heard(answer)
  }

  Process {
    id: checkProc
    command: ["nova-update-check"]
    onStarted: root.check = ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.check = String(text || "").trim() || "error"
        root.tellBadge(root.check)
      }
    }
  }

  Line {
    label: root.version ? "Nova " + Model.versionText(root.version) : "Nova"
    detail: root.summary.detail
    Row {
      spacing: Style.space(8)
      Button {
        visible: root.available !== ""
        text: "Release Notes"
        bordered: true
        onClicked: Util.execArgv(["nova-launch-browser", root.releases + root.available])
      }
      Button {
        visible: root.running || root.ended
        text: root.details ? "Hide Details" : "Details"
        bordered: true
        onClicked: root.details = !root.details
      }
      Button {
        visible: root.summary.action !== ""
        text: ({ update: "Update Now", repair: "Repair", check: "Check", restart: "Restart", retry: "Try Again" })[root.summary.action] || ""
        bordered: true
        onClicked: root.act(root.summary.action)
      }
    }
  }

  // The run, joined under Nova's row: how far it is, a piece sweeping along
  // the line while that is not known (the password asked for), and its
  // output under Details. The block's visible is bound to what its parts'
  // are, not to theirs: a part reads as hidden while the block is
  // (tools/lint-patterns, visible).
  Block {
    joined: true
    visible: root.running || root.logShown

    ProgressLine {
      id: line
      visible: root.running
      width: parent.width
      fraction: root.fraction
    }

    Output {
      id: log
      visible: root.logShown
      text: root.logText
      follow: true
    }
  }

  // The apps' updates are the App Center's: said here only when there are
  // some, with the way there.
  Line {
    visible: Model.appsWaiting(root.check)
    label: "Apps"
    detail: "App updates are in the App Center."
    Button {
      text: "Open App Center"
      bordered: true
      onClicked: if (root.shell && typeof root.shell.summon === "function") root.shell.summon("nova.store", JSON.stringify({ page: "updates" }))
    }
  }

  // A box of command output, scrolled to its end when it follows.
  component Output: Item {
    id: output
    property alias text: outputText.text
    property bool follow: false
    width: parent ? parent.width : 0
    height: Style.space(200)
    Rectangle {
      anchors.fill: parent
      radius: Style.cornerRadius
      color: Commons.Color.foreground
      opacity: 0.05
    }
    Flickable {
      id: flick
      anchors.fill: parent
      anchors.margins: Style.space(10)
      clip: true
      contentWidth: width
      contentHeight: outputText.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      onContentHeightChanged: if (output.follow) contentY = Math.max(0, contentHeight - height)
      Caption {
        id: outputText
        width: flick.width
        wrapMode: Text.WrapAnywhere
      }
    }
  }
}
