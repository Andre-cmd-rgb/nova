// platform: wayland
// stub: bin/nova-hyprland-focus-app record
// warns: Process failed to start
// warns: a file job could not start
import QtQuick
import Quickshell
import "plugins/notifications" as Notifications

// What a sender gives, however much of it, never jams the toasts' files.
// A body of 128 KiB is cut on arrival, so the toast's file is written, and
// the toast comes back from it when the shell restarts, and the one after it
// too. And a file job that cannot start at all (an argument longer than the
// kernel takes) is over all the same: the jobs after it run. Each
// notification is handed to the service as its server would, a stand-in with
// the same properties; the restart is the service made anew over the same
// folders. No bus.
ShellRoot {
  id: test

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({})
    function serviceFor(id) { return null }
  }
  property var service: null
  property Item stage: Item {}

  Component {
    id: maker
    Notifications.Service {}
  }

  Component {
    id: noteMaker
    QtObject {
      property int id: 0
      property bool tracked: false
      property string appName: "Mail"
      property string appIcon: ""
      property string summary: "Head"
      property string body: ""
      property string image: ""
      property int urgency: 1
      property real expireTimeout: -1
      property var hints: ({})
      property var actions: []
      signal closed(int reason)
      function expire() { closed(1) }
      function dismiss() { closed(2) }
    }
  }

  property int nextId: 1
  function arrive(summary, more) {
    const note = noteMaker.createObject(stage, Object.assign({ id: nextId++, summary: summary }, more || {}))
    service.arrive(note)
    return note
  }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  function row(summary) {
    const at = service.indexWhere(row => row.summary === summary)
    return at >= 0 ? service.toasts.get(at) : null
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
        test.check(false, what)
        console.log("DONE")
        Qt.quit()
      }
    }
  }

  // The toasts' file jobs all done (ToastFiles runs them one at a time).
  function filed() {
    return !service.files.busy && service.files.waiting.length === 0
  }

  function start(then) {
    service = maker.createObject(stage, { shell: fakeShell })
    when(filed, "the service reads its files", then)
  }

  function restart(then) {
    when(filed, "the files written before the restart", () => {
      service.destroy()
      when(() => stage.children.length === 0, "the service gone", () => start(then))
    })
  }

  readonly property string big: "B".repeat(128 << 10)

  function first() {
    arrive("Big", { body: big, appName: "A".repeat(128 << 10), appIcon: "/" + "i".repeat(5000) })
    arrive("After", { body: "small" })
    when(() => row("Big") && row("After") && filed(), "the two show, their files written", second)
  }

  function second() {
    const shown = row("Big")
    check(shown.body.length === 4096 && shown.body.slice(-1) === "…" && big.startsWith(shown.body.slice(0, -1)),
      "a body of 128 KiB is cut to 4096 characters on arrival: " + shown.body.length)
    check(shown.app.length === 256 && shown.appIcon === "", "and its sender's name too, and an icon's name too long is none")
    restart(third)
  }

  function third() {
    check(row("Big") && row("Big").body.length === 4096 && row("After") && row("After").body === "small",
      "both come back from their files after a restart: the queue went on")
    // A job that cannot start, and a read after it.
    var over = false
    service.files.add(["show", "x".repeat(200 << 10)], () => { over = true })
    service.files.readToasts(text => { test.read = text })
    when(() => over && test.read !== null && filed(), "a job that cannot start holds up the jobs after it", () => {
      check(test.read.indexOf("small") >= 0, "a job that cannot start is over, and the read after it runs")
      service.dismissAll()
      console.log("DONE")
      Qt.quit()
    })
  }
  property var read: null

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => start(first))
}
