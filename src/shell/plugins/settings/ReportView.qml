import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui

// The file to send with a report of a bug (`nova-report`).
Section {
  id: root

  // Its path, once it is written.
  property string report: ""
  property string trouble: ""

  function show() {
    Util.execArgv(["xdg-open", report.slice(0, report.lastIndexOf("/")) || "/"])
  }

  Process {
    id: reporter
    command: ["nova-report"]
    stdout: StdioCollector { id: written }
    stderr: StdioCollector { id: complaint }
    onExited: code => {
      if (code === 0) root.report = written.text.trim()
      else root.trouble = Util.failureText(complaint.text, "The report could not be written. Try again.")
    }
    onRunningChanged: if (!running && root.report === "" && root.trouble === "") root.trouble = "The report could not be written. Try again."
  }

  ListRow {
    label: "Report for a bug"
    detail: reporter.running ? "Writing it…"
      : root.report !== "" ? "Saved as " + root.report.slice(root.report.lastIndexOf("/") + 1)
      : "Versions, settings and logs, without your name or your networks"
    Button {
      text: root.report !== "" ? "Show" : "Save"
      enabled: !reporter.running
      bordered: true
      tabStop: true
      onClicked: {
        if (root.report !== "") return root.show()
        root.trouble = ""
        reporter.running = true
      }
    }
  }
  footer: Failure { text: root.trouble }
}
