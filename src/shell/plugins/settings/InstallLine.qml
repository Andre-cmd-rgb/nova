import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// A line for what needs a package Nova does without: what it is for, and a
// button that gets it. The App Center's job (nova-apps-job) installs it, and
// goes on with Settings closed.
ListRow {
  id: root

  // The package, and those that come along with it.
  property string pkg: ""
  property var extras: []
  // What the line says before, and once the package is there.
  property string offer: ""
  property string after: ""
  // Why it could not be installed.
  readonly property string failed: stage === "failed" ? job.error : ""

  // The job's last line; none of one that had ended as the page opened.
  property var job: ({})
  property int passed: -1
  readonly property string stage: job.state || ""
  readonly property bool busy: ["waiting", "running", "done"].indexOf(stage) >= 0

  detail: stage === "done" ? after
    : busy ? job.text + (job.progress > 0 ? " " + job.progress + "%" : "")
    : offer

  Button {
    text: root.busy ? "Installing…" : "Install…"
    bordered: true
    tabStop: true
    enabled: !root.busy
    onClicked: Quickshell.execDetached(["nova-apps-job", "install", root.pkg, root.label, "repo", root.pkg].concat(root.extras))
  }

  // A file is seen to appear only in a folder that was there.
  readonly property string folder: (Quickshell.env("XDG_RUNTIME_DIR") || "") + "/nova/apps"
  Process {
    command: ["mkdir", "-p", root.folder]
    running: true
    onExited: jobs.path = root.folder + "/jobs"
  }
  WatchedFile {
    id: jobs
    onLoaded: {
      const own = text().split("\n").filter(line => line.startsWith('{"id":"' + root.pkg + '",') && line.endsWith("}"))
      const last = own.length ? JSON.parse(own[own.length - 1]) : {}
      if (root.passed < 0) root.passed = last.state === "waiting" || last.state === "running" ? 0 : own.length
      else if (own.length < root.passed) root.passed = 0
      root.job = own.length > root.passed ? last : {}
    }
    onLoadFailed: if (root.passed < 0) root.passed = 0
  }
}
