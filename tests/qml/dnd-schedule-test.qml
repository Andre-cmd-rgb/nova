// platform: wayland
// zone: Asia/Tokyo
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/notifications" as Notifications

// Do Not Disturb at set hours, in the notifications' service: hours that
// hold now turn it on, once; a switch by hand stays until the next turn,
// also when the hours move a few minutes; new hours that do not hold now
// turn it off; the schedule switched off ends a Do Not Disturb it turned
// on, leaves one turned on by hand, and forgets its last turn; and the turn
// made is kept in notifications.json with Do Not Disturb, so that a shell
// started again, as after a reboot, keeps a switch by hand. No bus: the
// service's server has no one to serve. The hours are set from one reading
// of the clock, a turn 55 minutes from it at the nearest, in a zone with no
// summer time: a test that ends within the hour finds the same turns
// whenever it runs, across a minute, an hour or midnight, and none moved by
// a change of the clocks.
ShellRoot {
  id: test

  readonly property string state: Quickshell.env("HOME") + "/.local/state/nova/notifications.json"
  readonly property real start: Date.now()
  readonly property int minute: new Date(start).getHours() * 60 + new Date(start).getMinutes()

  // From <fromNow> minutes from now to <toNow>, as shell.json has them.
  function hours(fromNow, toNow) {
    const time = minutes => {
      const at = (test.minute + minutes + 1440) % 1440
      return String(Math.floor(at / 60)).padStart(2, "0") + ":" + String(at % 60).padStart(2, "0")
    }
    return { doNotDisturb: { schedule: "hours", from: time(fromNow), to: time(toNow) } }
  }

  // An hour ago, moved five minutes the way that keeps it on the same day.
  readonly property int moved: new Date(start - 55 * 60000).getDate() === new Date(start - 60 * 60000).getDate() ? -55 : -65

  property QtObject fakeShell: QtObject {
    property var shellConfig: test.hours(-60, 60)
    function serviceFor(id) { return null }
  }

  property var first: null
  property var second: null
  property Item stage: Item {}

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // notifications.json as the service last wrote it.
  function kept() {
    file.reload()
    file.waitForJob()
    try {
      return JSON.parse(String(file.text()))
    } catch (e) {
      return {}
    }
  }

  FileView {
    id: file
    path: test.state
    blockAllReads: true
    printErrors: false
  }

  Component {
    id: service
    Notifications.Service {}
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

  // <then> once the service has looked at hours just set: it does a turn
  // after they change (Qt.callLater), and this is asked after it.
  function looked(then) {
    Qt.callLater(then)
  }

  // Each step waits for what it checks: the switch, or the file the service
  // writes 200 ms after a change. A step that checks nothing changed looks
  // once the service has looked at the hours set.
  function step1() {
    when(() => first.doNotDisturb && kept().dnd === true, "hours that hold now: on", () => {
      check("hours that hold now: on", first.doNotDisturb, true)
      const ahead = (first.dndNext - Date.now()) / 60000
      check("a timer waits for the next turn, the end of the hours in an hour", ahead > 58 && ahead <= 60, true)
      const saved = kept()
      check("kept with the turn made, by its day", [saved.dnd, /^on \d{4}-\d\d-\d\d$/.test(saved.turn), saved.bySchedule], [true, true, true])
      first.setDoNotDisturb(false)
      fakeShell.shellConfig = hours(moved, 60)
      looked(step2)
    })
  }

  function step2() {
    check("off by hand, and the hours five minutes earlier: still off", first.doNotDisturb, false)
    when(() => kept().dnd === false, "  and kept", () => {
      first.setDoNotDisturb(true)
      fakeShell.shellConfig = hours(60, 120)
      when(() => !first.doNotDisturb, "on by hand, then hours that do not hold now: off", () => {
        check("on by hand, then hours that do not hold now: off", first.doNotDisturb, false)
        fakeShell.shellConfig = hours(-60, 60)
        when(() => first.doNotDisturb, "and that hold again: on", step5)
      })
    })
  }

  function step5() {
    check("and that hold again: on", first.doNotDisturb, true)
    when(() => kept().turn !== "", "  its turn kept", () => {
      fakeShell.shellConfig = { doNotDisturb: { schedule: "off" } }
      when(() => kept().turn === "", "the schedule off ends the Do Not Disturb it turned on, and forgets the turn", () => {
        const saved = kept()
        check("the schedule off ends the Do Not Disturb it turned on, and forgets the turn", [first.doNotDisturb, saved.dnd, saved.turn], [false, false, ""])
        check("and waits for no turn", first.dndNext, 0)
        fakeShell.shellConfig = hours(-60, 60)
        when(() => first.doNotDisturb && kept().turn !== "", "on again, the same hours turn it on again", step6)
      })
    })
  }

  function step6() {
    check("on again, the same hours turn it on again", first.doNotDisturb, true)
    first.setDoNotDisturb(false)
    first.setDoNotDisturb(true)
    fakeShell.shellConfig = { doNotDisturb: { schedule: "off" } }
    when(() => kept().turn === "", "the schedule off leaves one turned on by hand", () => {
      check("the schedule off leaves one turned on by hand", [first.doNotDisturb, kept().dnd], [true, true])
      fakeShell.shellConfig = hours(-60, 60)
      when(() => kept().turn !== "", "on again: its turn made, though Do Not Disturb is on already", () => {
        check("on again: its turn made, though Do Not Disturb is on already", kept().turn !== "", true)
        first.setDoNotDisturb(false)
        when(() => kept().dnd === false, "then off by hand, and kept", () => {
          check("then off by hand, and kept", [first.doNotDisturb, kept().dnd], [false, false])
          first.destroy()
          // Gone at the end of the turn.
          Qt.callLater(restarted)
        })
      })
    })
  }

  // Started again, it has read its file once it aims its timer at the next
  // turn, which it does as it follows the schedule after the read.
  function restarted() {
    second = service.createObject(stage, { shell: fakeShell })
    when(() => second.dndNext > 0, "a shell started again reads its file", () => {
      check("a shell started again keeps the switch by hand", second.doNotDisturb, false)
      finish()
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  // The file in place before the service reads it.
  Component.onCompleted: Qt.callLater(() => file.setText(JSON.stringify({ version: 3, dnd: false }) + "\n"))
  Connections {
    target: file
    function onSaved() {
      if (test.first) return
      test.first = service.createObject(test.stage, { shell: test.fakeShell })
      test.step1()
    }
  }
}
