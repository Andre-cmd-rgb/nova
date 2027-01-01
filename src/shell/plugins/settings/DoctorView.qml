import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// What `nova doctor` finds wrong, each with the one command that puts it
// right, and the file to send with a report of a bug.
Column {
  id: root
  spacing: Style.space(22)

  property var problems: []
  // The id of the problem being fixed, its command's last words, and why it
  // did not go.
  property string fixing: ""
  property string said: ""
  property string failure: ""
  // The report's path, once it is written.
  property string report: ""
  property string reportFailure: ""
  property bool again: false

  // Much is put right elsewhere: a mistake in a file, in its editor.
  readonly property bool front: Window.active
  onFrontChanged: if (front && fixing === "") look()
  Component.onCompleted: look()

  function look() {
    again = doctor.running
    doctor.running = true
  }

  function take(text) {
    try {
      const found = JSON.parse(text).problems
      // A restart that is due is the page's first row's to say.
      if (Array.isArray(found)) problems = found.filter(problem => problem.id !== "restart")
    } catch (none) {}
  }

  function fix(problem) {
    if (fixing !== "") return
    fixing = problem.id
    said = ""
    failure = ""
    fixer.command = problem.fix
    fixer.running = true
  }

  function fixed(why) {
    if (fixing === "") return
    fixing = ""
    failure = why
    look()
  }

  function show() {
    Util.execArgv(["xdg-open", report.slice(0, report.lastIndexOf("/")) || "/"])
  }

  Process {
    id: doctor
    command: ["nova-doctor", "--json"]
    stdout: StdioCollector { onStreamFinished: root.take(text) }
    onRunningChanged: if (!running && root.again) Qt.callLater(root.look)
  }
  Process {
    id: fixer
    stdout: SplitParser { onRead: line => { if (line.trim() !== "") root.said = line.trim() } }
    stderr: StdioCollector { id: complaint }
    onExited: code => root.fixed(code === 0 ? "" : Util.failureText(complaint.text, root.said || "That did not work. Try again."))
    // A command that cannot start is never heard to exit.
    onRunningChanged: if (!running) root.fixed("Could not run " + command[0] + ".")
  }
  Process {
    id: reporter
    command: ["nova-report"]
    stdout: StdioCollector { id: written }
    stderr: StdioCollector { id: reportComplaint }
    onExited: code => {
      if (code === 0) root.report = written.text.trim()
      else root.reportFailure = Util.failureText(reportComplaint.text, "The report could not be written. Try again.")
    }
    onRunningChanged: if (!running && root.report === "" && root.reportFailure === "") root.reportFailure = "The report could not be written. Try again."
  }

  Section {
    title: "PROBLEMS"
    visible: root.problems.length > 0
    Repeater {
      model: ScriptModel {
        values: root.problems
        objectProp: "id"
      }
      ListRow {
        id: row
        required property var modelData
        readonly property bool busy: root.fixing === modelData.id
        label: modelData.title
        detail: busy && root.said !== "" ? root.said : modelData.detail
        Button {
          visible: !!row.modelData.fix
          text: row.busy ? "Fixing…" : "Fix"
          enabled: root.fixing === ""
          opacity: enabled ? 1 : 0.5
          bordered: true
          tabStop: true
          onClicked: root.fix(row.modelData)
        }
      }
    }
    footer: Failure { text: root.failure }
  }

  Section {
    ListRow {
      label: "Report for a bug"
      detail: reporter.running ? "Writing it…"
        : root.report !== "" ? "Saved as " + root.report.slice(root.report.lastIndexOf("/") + 1)
        : "Versions, settings and logs, without your name or your networks"
      Button {
        text: root.report !== "" ? "Show" : "Save"
        enabled: !reporter.running
        opacity: enabled ? 1 : 0.5
        bordered: true
        tabStop: true
        onClicked: {
          if (root.report !== "") return root.show()
          root.reportFailure = ""
          reporter.running = true
        }
      }
    }
    footer: Failure { text: root.reportFailure }
  }
}
