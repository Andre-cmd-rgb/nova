// stub: bin/nova-update-check nova-update-check
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "plugins/bar/widgets" as Widgets

// The update badge's service, the real SystemUpdateCheck.qml, offline, with
// nova-update-check a stub that fails while $HOME/update-fail says
// "offline", and NetworkManager's connectivity a stand-in. A check with no
// answer is asked again when the computer comes online, at once, and at no
// other change; answered, coming online asks nothing. One that began offline
// and ended online, as at login, is asked again as it ends, once. One that
// fails online is asked once more half an hour on (a fifth of a second
// here), and not again. Each "nothing" is read as the change is made: the
// service asks at once or never, but for that retry, whose timer is read.
// No update run's file is written here, so no other ask comes between.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  QtObject {
    id: network
    property int connectivity: NetworkConnectivity.Limited
  }

  property Widgets.SystemUpdateCheck service: Widgets.SystemUpdateCheck { networking: network }

  // A copy of the badge, as the service sees one.
  property QtObject holder: QtObject {
    property bool opened: false
    function setting(name, fallback) { return fallback }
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

  // The checks the stub ran, a line each.
  function calls() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(line => line !== "").length
  }

  FileView {
    id: callsFile
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  FileView {
    id: answer
    path: test.home + "/update-answer"
    printErrors: false
  }

  // "offline" while the stub fails, as offline; "" once it answers. What
  // comes next once it is written.
  property var next: null
  FileView {
    id: offline
    path: test.home + "/update-fail"
    printErrors: false
    onSaved: test.next()
  }

  Component.onCompleted: {
    next = begin
    answer.setText("current\n")
  }

  Connections {
    target: answer
    function onSaved() { offline.setText("offline") }
  }

  function begin() {
    service.hold(holder)
    when(() => calls() === 1 && !service.checker.running && service.missed, "held, offline: the first check has no answer", missedOnce)
  }

  function missedOnce() {
    network.connectivity = NetworkConnectivity.Portal
    network.connectivity = NetworkConnectivity.None
    check("not online: nothing more is asked", [service.checker.running, calls()], [false, 1])
    network.connectivity = NetworkConnectivity.Full
    check("online: the check is asked again at once", service.checker.running, true)
    when(() => calls() === 2 && !service.checker.running, "the check asked again ends", stillOffline)
  }

  function stillOffline() {
    check("still no answer: missed again", service.missed, true)
    next = answers
    offline.setText("")
  }

  function answers() {
    network.connectivity = NetworkConnectivity.Limited
    network.connectivity = NetworkConnectivity.Full
    check("online once more: asked again", service.checker.running, true)
    when(() => calls() === 3 && !service.checker.running, "the check ends with an answer", answered)
  }

  function answered() {
    check("answered: nothing is missed", service.missed, false)
    network.connectivity = NetworkConnectivity.Limited
    network.connectivity = NetworkConnectivity.Full
    check("online with nothing missed: nothing is asked", [service.checker.running, calls()], [false, 3])
    network.connectivity = NetworkConnectivity.Limited
    next = beganOffline
    offline.setText("offline")
  }

  // The six-hourly check, or the login's, offline; the network comes up
  // while it waits for its answer, too early for it.
  function beganOffline() {
    service.refresh()
    check("offline, a check begins", service.checker.running, true)
    network.connectivity = NetworkConnectivity.Full
    check("online meanwhile: none asked beside it", calls() <= 4, true)
    // Asked again as it ends, which begins online; that one, failing too,
    // is not: it would ask for ever.
    when(() => calls() === 5 && !service.checker.running, "began offline, ended online: asked again once", endedOnline)
  }

  function endedOnline() {
    check("began online, no answer: missed, not asked again at once, but half an hour on",
      [service.missed, calls(), service.retry?.running, service.retry?.interval], [true, 5, true, 30 * 60 * 1000])
    service.retryAfter = 200
    when(() => calls() === 6 && !service.checker.running, "failed online: asked once more", retried)
  }

  function retried() {
    check("failing again: missed, and no more retries", [service.missed, service.retry.running], [true, false])
    service.release(holder)
    check("let go, the service rests", [service.wanted, service.missed], [false, false])
    finish()
  }
}
