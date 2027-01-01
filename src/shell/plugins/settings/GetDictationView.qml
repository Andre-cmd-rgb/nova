import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Dictation's page while its package is not installed: one line that offers
// it. The App Center's job (nova-apps-job) installs it, and goes on with
// Settings closed.
Section {
  id: root

  property var run: null

  // The job's last line; none of one that had ended as the page opened.
  property var job: ({})
  property int passed: -1
  readonly property string stage: job.state || ""
  readonly property bool busy: ["waiting", "running", "done"].indexOf(stage) >= 0

  // The shell takes it up as it starts anew, and Settings is back on its
  // page. With Settings closed meanwhile, nova-update-after sees to it.
  onStageChanged: {
    if (stage === "done" && Window.visibility !== Window.Hidden)
      Quickshell.execDetached(["sh", "-c", "nova-restart-shell && nova-settings dictation"])
  }

  Line {
    label: "Dictation"
    detail: root.stage === "done" ? "Starting it"
      : root.busy ? root.job.text + (root.job.progress > 0 ? " " + root.job.progress + "%" : "")
      : "Hold Super+D and speak: the words are written where the cursor is. Nothing you say leaves this computer."
    Button {
      text: root.busy ? "Installing…" : "Install…"
      bordered: true
      tabStop: true
      enabled: !root.busy
      onClicked: root.run(["nova-apps-job", "install", "nova-dictation", "Dictation", "repo", "nova-dictation"], null)
    }
  }
  footer: Failure { text: root.stage === "failed" ? root.job.error : "" }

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
      const own = text().split("\n").filter(line => line.startsWith('{"id":"nova-dictation",') && line.endsWith("}"))
      const last = own.length ? JSON.parse(own[own.length - 1]) : {}
      if (root.passed < 0) root.passed = last.state === "waiting" || last.state === "running" ? 0 : own.length
      else if (own.length < root.passed) root.passed = 0
      root.job = own.length > root.passed ? last : {}
    }
    onLoadFailed: if (root.passed < 0) root.passed = 0
  }
}
