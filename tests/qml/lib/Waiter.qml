import QtQuick

// A test's wait for what it checks, not for a time
// (tests/unit/shell/qml-test-waits.bats): when(ready, what, then) looks
// every 50 ms and goes on to <then> the moment <ready> holds. <seconds>
// without it (3 by default) is a failure: it prints "FAIL <what>", with the
// error <ready> last threw if it threw one, and ends the test.
//
// stays(holds, what, then) is a check that nothing changes: it looks every
// 50 ms for a beat (<beatLooks> looks, 300 ms by default), says "ok <what>"
// and goes on to <then> if <holds> held at every look, and fails as above
// the first time it does not, so that a change that comes a turn or a
// timer later is seen.
//
// A test makes one, `Waiter { id: waiter }` after `import "lib"`, and the
// runner (tests/qml/run) puts this folder beside it.
Timer {
  id: waiter

  property real seconds: 3
  property int beatLooks: 6
  property var ready: null
  property var then: null
  property string what: ""
  property string failure: ""
  property int left: 0
  // Whether it looks that <ready> stays, rather than comes.
  property bool staying: false

  function when(ready, what, then) {
    waiter.start_(ready, what, then, false, Math.ceil(seconds * 1000 / interval))
  }

  function stays(holds, what, then) {
    waiter.start_(holds, what, then, true, beatLooks)
  }

  function start_(ready, what, then, staying, looks) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.staying = staying
    waiter.failure = ""
    waiter.left = looks
    waiter.restart()
  }

  function fail() {
    stop()
    console.log("FAIL " + what + (failure ? " (" + failure + ")" : ""))
    console.log("DONE")
    Qt.quit()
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
    if (staying) {
      if (!done) fail()
      else if (--left <= 0) {
        stop()
        console.log("ok   " + what)
        then()
      }
    } else if (done) {
      stop()
      then()
    } else if (--left <= 0) {
      fail()
    }
  }
}
