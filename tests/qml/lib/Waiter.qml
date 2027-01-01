import QtQuick

// A test's wait for what it checks, not for a time. `Waiter { id: waiter }` after
// `import "lib"`:
//
//   when(ready, what, then)   goes on to <then> the moment <ready> holds;
//                             <seconds> without it is a failure, with the error
//                             <ready> last threw, and ends the test
//   stays(holds, what, then)  goes on if <holds> held for a beat (<beatLooks>
//                             looks, 300 ms), and fails the first time it does
//                             not
Timer {
  id: waiter

  property real seconds: 3
  property int beatLooks: 6
  property var ready: null
  property var then: null
  property string what: ""
  property string failure: ""
  property int left: 0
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
