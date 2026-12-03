// stub: bin/nova-apps-install nova-apps-install
import QtQuick
import Quickshell
import "plugins/store" as Store

// Reading a held app's recipe in the App Center's Updates (RecipeReview.qml):
// the commit shown, and so the one Build approves, is the one read for the
// app that is open, also when another was asked for while the first was
// still being read. Each step waits for the recipe it checks, and every
// recipe the page showed is kept, so that one shown on the way is seen too.
ShellRoot {
  id: test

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

  // What the stub makes of a name: its first four bytes in hexadecimal, 32
  // zeros after.
  function commitOf(pkg) {
    let hex = ""
    for (let i = 0; i < 4; i++) hex += pkg.charCodeAt(i).toString(16)
    return hex + "0".repeat(32)
  }

  function showing(pkg) {
    return page.reviewText.indexOf("commit " + commitOf(pkg)) === 0
  }

  // Each recipe the page has shown, in turn.
  property var shown: []

  Store.RecipeReview {
    id: page
    onReviewTextChanged: if (reviewText !== "") test.shown = test.shown.concat([reviewText.split("\n")[0]])
  }

  Component.onCompleted: Qt.callLater(() => {
    page.review("alpha")
    page.review("beta")
    // Shown, and its read ended, so that the next is asked for while a read
    // of its own runs.
    when(() => showing("beta") && !page.reviewProc.running, "another app asked for while one is being read: its recipe is shown", () => {
      check("another app asked for while one is being read: its recipe is shown, not the first's",
        [page.reviewing, shown, page.commit, page.body], ["beta", ["commit " + commitOf("beta")], commitOf("beta"), "diff for beta\n"])
      page.review("alpha")
      check("  a read of the next runs as it is asked for", page.reviewProc.running, true)
      page.review("")
      page.review("alpha")
      when(() => showing("alpha"), "closed and asked for again while it was being read, the read stands", () => {
        check("closed and asked for again while it was being read, the read stands",
          [page.reviewing, shown.slice(1)], ["alpha", ["commit " + commitOf("alpha")]])
        finish()
      })
    })
  })
}
