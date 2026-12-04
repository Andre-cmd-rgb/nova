import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "UpdatesModel.js" as Model

// Updates' place in Settings: Nova's version, whether a newer one is out, and
// the update itself with no terminal (nova-update-run): a bar for how far it
// is, its output under Details, and one authentication for the release and the
// apps together. An app whose AUR recipe changed beyond a new version waits
// here, to be read before it is built.
//
// UpdateRun follows the run: closed and opened again, the page finds it where
// it is. The bar's update badge asks nova-update-check the same question,
// every six hours: what this page hears, the badge is told at once, so that
// the two never disagree in between.
//
// It is a Section of Settings: Nova's row, then the run's line, words and
// output joined under it, then a row for each app waiting to be read, then
// what Settings adds (whether it takes release candidates).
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
  property string reviewing: ""
  property string reviewText: ""
  property string lastState: ""

  UpdateRun { id: run }
  readonly property var status: run.status
  readonly property bool alive: run.alive
  // Not `state`, which is Item's own.
  readonly property string runState: run.state
  readonly property bool running: run.running
  readonly property bool ended: runState === "failed" || runState === "stopped" || runState === "problems"
  readonly property var summary: Model.summary(status, check, alive)
  readonly property real fraction: run.fraction
  readonly property string available: running ? "" : Model.availableVersion(check)
  // What a failed run left undone, and whether its output shows.
  readonly property string leftOver: Model.leftOver(status, alive)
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
    reviewing = ""
    run.start(args)
  }

  function act(action) {
    if (action === "update" || action === "repair" || action === "retry") start([])
    else if (action === "restart") Util.execArgv(["nova-system-reboot"])
    else if (action === "check") {
      if (!checkProc.running) checkProc.running = true
      root.checking()
    }
  }

  function review(pkg) {
    reviewing = pkg
    reviewText = ""
    // A read still going is for the app before: its end starts this one's.
    if (pkg === "" || reviewProc.running) return
    reviewProc.pkg = pkg
    reviewProc.running = true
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

  // What reads a recipe; tests/qml/updates-review-test.qml sees it end.
  property Process reviewProc: Process {
    property string pkg: ""
    command: ["nova-apps-install", "--review", pkg]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (reviewProc.pkg === root.reviewing) root.reviewText = String(text || "")
    }
    onExited: {
      if (root.reviewing === "" || root.reviewing === pkg) return
      pkg = root.reviewing
      running = true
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
  // the line while that is not known (an app building, the password asked
  // for); what a failed run left undone; and its output under Details. The
  // block's visible is bound to what its parts' are, not to theirs: a part
  // reads as hidden while the block is (tools/lint-patterns, visible).
  Block {
    joined: true
    visible: root.running || root.leftOver !== "" || root.logShown

    ProgressLine {
      id: line
      visible: root.running
      width: parent.width
      fraction: root.fraction
    }

    Caption {
      id: leftOverWords
      width: parent.width
      text: root.leftOver
      visible: root.leftOver !== ""
    }

    Output {
      id: log
      visible: root.logShown
      text: root.logText
      follow: true
    }
  }

  // Apps whose recipe changed more than its version: read, then built at
  // the commit that was read, or left for later.
  Repeater {
    model: root.running ? [] : (root.status.held || [])
    delegate: Block {
      id: held
      required property var modelData
      readonly property bool open: root.reviewing === modelData
      readonly property string commit: open ? Model.reviewCommit(root.reviewText) : ""
      spacing: Style.space(8)
      Line {
        label: Model.appName(held.modelData)
        detail: "Build recipe changed"
        Row {
          spacing: Style.space(8)
          Button {
            visible: held.commit !== ""
            text: "Build"
            bordered: true
            onClicked: root.start(Model.approveArgs(held.modelData, held.commit))
          }
          Button {
            text: held.open ? "Not Now" : "Review…"
            bordered: true
            onClicked: root.review(held.open ? "" : held.modelData)
          }
        }
      }
      Caption {
        visible: held.open && held.commit === ""
        width: parent.width
        text: reviewProc.running ? "Reading the recipe…" : "Could not read the recipe."
      }
      Output {
        visible: held.commit !== ""
        text: Model.reviewBody(root.reviewText)
        follow: false
      }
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
