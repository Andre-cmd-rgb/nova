import QtQuick

// A test's wait for what it checks, not for a time
// (tests/unit/shell/qml-test-waits.bats): when(ready, what, then) looks
// every 50 ms and goes on to <then> the moment <ready> holds. <seconds>
// without it (3 by default) is a failure: it prints "FAIL <what>", with the
// error <ready> last threw if it threw one, and ends the test. A test makes
// one, `Waiter { id: waiter }` after `import "lib"`, and the runner
// (tests/qml/run) puts this folder beside it.
Timer {
  id: waiter

  property real seconds: 3
  property var ready: null
  property var then: null
  property string what: ""
  property string failure: ""
  property int left: 0

  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.failure = ""
    waiter.left = Math.ceil(seconds * 1000 / interval)
    waiter.restart()
  }

  interval: 50
  repeat: true
  onTriggered: {
    let done = false
    try {
      done = ready()
    } catch (e) {
      failure = String(e)
    }
    if (done) {
      stop()
      then()
    } else if (--left <= 0) {
      stop()
      console.log("FAIL " + what + (failure ? " (" + failure + ")" : ""))
      console.log("DONE")
      Qt.quit()
    }
  }
}
