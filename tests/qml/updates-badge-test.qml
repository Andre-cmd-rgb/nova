// stub: bin/nova-update-check nova-update-check
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "plugins/bar/widgets" as Widgets

// Settings → Software Update and the bar's update badge give one answer:
// what the page's check hears, the badge's service (the real
// SystemUpdateCheck.qml) is told at once, rather than at its own next check,
// six hours on, and so is where a click on it goes: Settings while Nova has
// an update, the App Center's Updates for the apps' alone. The page says
// Nova's update alone, and that the apps' are in the App Center, with the
// way there. An answer that says nothing leaves the badge as it was.
ShellRoot {
  id: test

  property Item stage: Item {}
  property Widgets.SystemUpdateCheck service: Widgets.SystemUpdateCheck {}
  property var summoned: []
  property QtObject fakeShell: QtObject {
    function serviceFor(id) { return id === "nova.system-update" ? test.service : null }
    function summon(id, payload) { test.summoned = [id, payload] }
  }

  // The page's shown button with these words, or null.
  function button(text) {
    let found = null
    function walk(item) {
      if (!item || found || !item.visible) return
      if (item.text === text && item.clicked !== undefined) found = item
      for (let i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(test.page)
    return found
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
    { answer: "available 2.0.0", then: () => test.check("a release the page finds, the badge shows, with no check of its own, and a click opens Settings",
        [test.page.available, test.service.waiting, test.service.wanted, test.service.opens, test.button("Open App Center")], ["2.0.0", "Nova 2.0.0 is available", false, "settings", null]) },
    { answer: "available 2.0.0 apps google-chrome", then: () => {
        test.check("a release and an app's: the badge says both, and a click opens Settings, which says Nova's",
          [test.service.waiting, test.service.opens, test.page.summary.detail], ["Nova 2.0.0 and app updates are available", "settings", "Nova 2.0.0 is available."])
        test.button("Open App Center").clicked()
        test.check("  and points to the App Center for the app", test.summoned, ["nova.store", '{"page":"updates"}'])
      } },
    { answer: "current", then: () => test.check("found up to date, the badge goes", [test.service.waiting, test.button("Open App Center")], ["", null]) },
    { answer: "apps google-chrome", then: () => test.check("an app's update alone: the badge shows, and a click opens the App Center",
        [test.service.waiting, test.service.opens, test.page.summary.detail], ["App updates are available", "store", "Nova is up to date."]) },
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
