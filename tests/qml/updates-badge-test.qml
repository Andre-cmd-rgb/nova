// stub: bin/nova-update-check nova-update-check
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/bar/widgets" as Widgets

// Settings → Updates and the bar's update badge give one answer: what the
// page's check hears, the badge's service (the real SystemUpdateCheck.qml)
// is told at once, rather than at its own next check, six hours on. An
// answer that says nothing leaves the badge as it was.
ShellRoot {
  id: test

  property Item stage: Item {}
  property Widgets.SystemUpdateCheck service: Widgets.SystemUpdateCheck {}
  property QtObject fakeShell: QtObject {
    function serviceFor(id) { return id === "nova.system-update" ? test.service : null }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  FileView {
    id: answer
    path: Quickshell.env("HOME") + "/update-answer"
    printErrors: false
  }

  Component {
    id: pageMaker
    Settings.UpdatesView { width: 600; shell: test.fakeShell }
  }

  property var page: null

  // Each answer the stub is given, once saved, is asked for by the page.
  readonly property var steps: [
    { answer: "available 2.0.0", then: () => test.check("a release the page finds, the badge shows, with no check of its own",
        [test.page.available, test.service.waiting, test.service.wanted], ["2.0.0", "Nova 2.0.0 is available", false]) },
    { answer: "current", then: () => test.check("found up to date, the badge goes", test.service.waiting, "") },
    { answer: "apps google-chrome", then: () => test.check("an app's update, the badge shows", test.service.waiting, "App updates are available") },
    { answer: "", then: () => test.check("no answer, the badge is left as it was", [test.page.check, test.service.waiting], ["error", "App updates are available"]) }
  ]
  property int step: 0

  Component.onCompleted: answer.setText(steps[0].answer + "\n")

  Connections {
    target: answer
    function onSaved() {
      if (!test.page) test.page = pageMaker.createObject(test.stage)
      else {
        // What the page last heard goes, so that only the new answer counts.
        test.page.check = ""
        test.page.act("check")
      }
      test.when(() => test.page.check !== "", "the page's check answered", test.answered)
    }
  }

  function answered() {
    steps[step].then()
    step++
    if (step === steps.length) finish()
    else answer.setText(steps[step].answer + "\n")
  }
}
