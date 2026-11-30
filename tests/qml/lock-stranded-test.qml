// platform: wayland
// stub: bin/nova-hyprland-session-lock-stranded stranded
// stub: bin/nova-automount record
// stub: bin/fprintd-list record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "plugins/lock" as Lock

// The lock service started again, as after a shell's crash: the session is
// not open (sessionOpen, which the polkit agent and the drives' mounting go
// by) while the stranded-lock helper cannot tell whether a lock was left
// behind, which it says while any process named like a locker runs; and it
// keeps asking past its quick tries, so the session opens once the helper
// can tell. The helper is a stub answering what the test writes; the boot's
// first unlock is marked done, so nothing locks. The tries keep the
// service's own time (20, 500 ms apart, then one every 5 s): the test waits
// for their count to run out, and for the session to open, with deadlines
// that time gives.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}

  Component {
    id: maker
    Lock.Service {}
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called(prefix) {
    calls.reload()
    return String(calls.text() || "").split("\n").filter(line => line.startsWith(prefix))
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after
  // <seconds>, or 5.
  function when(ready, what, then, seconds) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = (seconds || 5) * 20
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
        test.check(false, what)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function asked() { return called("nova-hyprland-session-lock-stranded ").length }

  // The helper's answer from now on.
  Process {
    id: answer
    property var after: null
    function say(code, then) {
      after = then
      command = ["sh", "-c", "echo " + code + " >\"$HOME/stranded\""]
      running = true
    }
    onExited: after()
  }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$XDG_RUNTIME_DIR/nova\" && echo 1 >\"$XDG_RUNTIME_DIR/nova/unlocked-once\" && echo 2 >\"$HOME/stranded\""]
    onExited: {
      test.check(!Commons.BootLock.unlocked, "an autologin shell starts with the boot's first unlock to come")
      test.check(Commons.BootLock.first, "and with the boot's lock to go first")
      test.service = maker.createObject(test.stage)
      test.when(() => Commons.BootLock.unlocked && !Commons.BootLock.first && test.asked() >= 1 && !test.service.strandedCheck.running
        && test.called("nova-automount ").length >= 1 && !test.service.automount.running, "the service started again settles", test.first)
    }
  }

  function first() {
    check(Commons.BootLock.unlocked, "the first unlock read back from the runtime folder: the keyring's readers go on (Commons/BootLock.qml)")
    check(!Commons.BootLock.first, "and no boot lock is waited for: the rest of the shell is made")
    check(!service.sessionOpen && !service.locked, "while the helper cannot tell, the session is not open, though nothing is locked")
    check(called("nova-automount ").length >= 1 && called("nova-automount on").length === 0, "and drives do not mount")
    // The 20 quick tries, 500 ms apart, the last one's answer heard.
    when(() => service.strandedRetry.left === 0 && !service.strandedCheck.running, "the quick tries are spent", second, 15)
  }

  property int quick: 0
  function second() {
    quick = asked()
    check(quick >= 20 && !service.sessionOpen, "the quick tries are spent, the session still not open")
    // The process named like a locker has gone: the helper can tell, asked
    // within 5 s.
    answer.say(1, () => test.when(() => test.service.sessionOpen, "the session opens once the helper can tell", test.third, 8))
  }

  function third() {
    check(asked() > quick, "the question is asked on past them, and the session opens once the helper can tell")
    when(() => called("nova-automount on").length >= 1 && !service.automount.running, "drives mount", () => {
      check(called("nova-automount on").length === 1, "and drives mount, once")
      finish()
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })
}
