// stub: bin/nova-doctor answers
// stub: bin/nova-report answers
// stub: bin/nova-fix answers
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings

// Software Update's problems: nova doctor's, each with its one command, and
// the report for a bug.
ShellRoot {
  id: root

  PageTest { id: test }

  FileView { id: found; path: Quickshell.env("HOME") + "/nova-doctor"; blockWrites: true; printErrors: false }
  FileView { id: fixed; path: Quickshell.env("HOME") + "/nova-fix"; blockWrites: true; printErrors: false }
  FileView { id: status; path: Quickshell.env("HOME") + "/nova-fix.status"; blockWrites: true; printErrors: false }
  FileView { id: refused; path: Quickshell.env("HOME") + "/nova-report.status"; blockWrites: true; printErrors: false }
  FileView { id: written; path: Quickshell.env("HOME") + "/nova-report"; blockWrites: true; printErrors: false }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 600
    Loader {
      id: page
      width: 560
      active: false
      sourceComponent: Settings.DoctorView {}
    }
  }

  Component.onCompleted: Qt.callLater(() => {
    found.setText(JSON.stringify({ problems: [
      { id: "restart", title: "The computer needs a restart", detail: "", fix: ["nova-fix", "restart"] },
      { id: "theme", title: "The theme is incomplete", detail: "foot.ini is missing.", fix: ["nova-fix", "theme"] },
      { id: "graphics", title: "The graphics card is not used", detail: "Its driver is missing.", fix: null }] }))
    fixed.setText("Half way\nIt would not go\n")
    status.setText("1")
    page.active = true
    test.when(() => test.labels(page).length === 3, "the problems are found", fix)
  })

  function fix() {
    test.same([test.labels(page), test.buttons(page)], [["The theme is incomplete", "The graphics card is not used", "Report for a bug"], ["Fix", "Save"]], "each, and a button where there is a command; the restart is the page's first row's")
    test.button(page, "Fix").clicked()
    test.same(test.buttons(page)[0], "Fixing…", "it is being fixed")
    test.when(() => test.button(page, "Fix") !== null, "the command ended", () => {
      test.same(alarm(), ["It would not go"], "one that did not go says why")
      status.setText("0")
      found.setText('{"problems":[]}')
      test.button(page, "Fix").clicked()
      test.when(() => test.labels(page).length === 1, "put right, they are gone", report)
    })
  }

  // What is said as a failure.
  function alarm() {
    return test.all(page, item => item.Accessible.role === Accessible.AlertMessage).map(item => item.text)
  }

  function report() {
    refused.setText("1")
    test.button(page, "Save").clicked()
    test.when(() => alarm().length === 1, "a report that could not be written says so", () => {
      refused.setText("0")
      save()
    })
  }

  function save() {
    written.setText("/home/sam/Downloads/nova-report-2026-12-03-2240.txt\n")
    test.button(page, "Save").clicked()
    test.when(() => test.button(page, "Show") !== null, "the report is written", () => {
      test.same(test.row(page, "Report for a bug").detail, "Saved as nova-report-2026-12-03-2240.txt", "and where it is")
      test.same(alarm(), [], "the failure is gone")
      test.done()
    })
  }
}
