// stub: bin/nova-toggle-nightlight record
// zone: Asia/Tokyo
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/services/nightlight" as NightLight

// The night light's schedule in the shell: set hours that hold now turn it
// on, once; a switch by hand stays until the next turn, also when the turn
// moves a few minutes, as a sunset does when its place is looked up again;
// new hours that do not hold now turn it off; the schedule switched off ends
// a night it turned on, leaves one turned on by hand, and forgets its last
// turn, so that switched on again it makes it again; and a shell started
// again in the same session makes no turn already made.
// nova-toggle-nightlight is a stub that notes each call. Each step waits for
// the switches it checks, and for none more coming: none runs, and none
// waits for the one running; and for the turn kept as it checks it, which
// Quickshell writes on a thread of its own, to a copy synced to disk and
// then renamed into place, so that on a slow disk it can come after the
// switch: a shell started again before it read the turn before (CI: "got
// 10, want 9").
// The hours are set from one reading of the clock, a turn 55 minutes from it
// at the nearest, in a zone with no summer time: a test that ends within the
// hour finds the same turns whenever it runs, across a minute, an hour or
// midnight, and none moved by a change of the clocks.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property real start: Date.now()
  readonly property int minute: new Date(start).getHours() * 60 + new Date(start).getMinutes()

  // From <fromNow> minutes from now to <toNow>, as shell.json has them.
  function hours(fromNow, toNow) {
    const time = minutes => {
      const at = (test.minute + minutes + 1440) % 1440
      return String(Math.floor(at / 60)).padStart(2, "0") + ":" + String(at % 60).padStart(2, "0")
    }
    return { nightlight: { schedule: "hours", from: time(fromNow), to: time(toNow) } }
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

  // The calls to the switch so far, "on" and "off".
  function made() {
    calls.reload()
    calls.waitForJob()
    return String(calls.text()).trim().split("\n").filter(line => line.startsWith("nova-toggle-nightlight")).map(line => line.split(" ")[1])
  }

  function kept() {
    turn.reload()
    turn.waitForJob()
    return String(turn.text()).trim()
  }

  FileView {
    id: calls
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  FileView {
    id: turn
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/nightlight-turn"
    blockAllReads: true
    printErrors: false
  }

  Component {
    id: service
    NightLight.Service {}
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

  // No switch runs, nor waits for the one running: none more comes until
  // something asks.
  function quiet(service) {
    return !service.switching.running && service.waiting === ""
  }

  // <then> once <count> switches have been made and none more is coming. A
  // step whose check is that nothing came asks for it a turn after the
  // hours were set: the service follows new hours a turn after they change
  // (Qt.callLater), and this is asked after it.
  // <keeps>, where given, is the turn kept that the step checks.
  function switched(count, what, then, keeps) {
    Qt.callLater(() => when(() => made().length >= count && quiet(first) && (keeps === undefined || kept() === keeps), what, then))
  }

  function step1() {
    when(() => made().length >= 1 && quiet(first) && kept() !== "", "hours that hold now: on", () => {
      check("hours that hold now: on", made(), ["on"])
      check("the turn made is kept for the session, by its day", /^on \d{4}-\d\d-\d\d$/.test(kept()), true)
      const ahead = (first.nextTurn - Date.now()) / 60000
      check("a timer waits for the next turn, the end of the hours in an hour", ahead > 58 && ahead <= 60, true)
      first.setNightlight(false)
      fakeShell.shellConfig = hours(moved, 60)
      switched(2, "off by hand, and the turn five minutes earlier: still off", () => {
        check("off by hand, and the turn five minutes earlier: still off", made(), ["on", "off"])
        fakeShell.shellConfig = hours(60, 120)
        switched(3, "hours that no longer hold now: off", () => {
          check("hours that no longer hold now: off", made(), ["on", "off", "off"])
          fakeShell.shellConfig = hours(-60, 60)
          switched(4, "and that hold again: on", step4)
        })
      })
    })
  }

  function step4() {
    check("and that hold again: on", made().slice(3), ["on"])
    fakeShell.shellConfig = { nightlight: { schedule: "off" } }
    switched(5, "the schedule off ends the night it turned on, and forgets the turn", () => {
      check("the schedule off ends the night it turned on, and forgets the turn", [made().slice(4), kept()], [["off"], ""])
      check("and waits for no turn", first.nextTurn, 0)
      fakeShell.shellConfig = hours(-60, 60)
      switched(6, "on again, the same hours turn it on again", () => {
        check("on again, the same hours turn it on again", made().slice(5), ["on"])
        first.setNightlight(false)
        first.setNightlight(true)
        switched(8, "off and on by hand", step7)
      })
    }, "")
  }

  function step7() {
    check("off and on by hand", made().slice(6), ["off", "on"])
    fakeShell.shellConfig = { nightlight: { schedule: "off" } }
    // Switched off, it decides at once (stop), and forgets its turn.
    switched(8, "the schedule off leaves a night turned on by hand", () => {
      check("the schedule off leaves a night turned on by hand", [made().length, kept()], [8, ""])
      fakeShell.shellConfig = hours(-60, 60)
      switched(9, "on again: its turn, though the night is on already", () => {
        check("on again: its turn, though the night is on already", made().slice(8), ["on"])
        // The turn kept before the shell goes, as it is when one is
        // started again.
        when(() => kept() === first.made, "  its turn kept", () => {
          first.destroy()
          // Gone at the end of the turn.
          Qt.callLater(restarted)
        })
      })
    }, "")
  }

  // Started again, it has read the turn kept once it aims its timer at the
  // next turn, which it does as it follows the schedule after the read.
  function restarted() {
    second = service.createObject(stage, { shell: fakeShell })
    when(() => second.nextTurn > 0 && quiet(second), "a shell started again reads the turn kept", () => {
      check("a shell started again makes no turn made already", made().length, 9)
      // Tromsø at midwinter: no sunrise in the days ahead.
      second.place = { latitude: 69.65, longitude: 18.96 }
      fakeShell.shellConfig = { nightlight: { schedule: "sunset" } }
      const polarNoon = new Date(2026, 11, 21, 12).getTime()
      check("by the sun with no turn in the days ahead (a polar night), it looks again a day on", second.lookAgainAfter(polarNoon), polarNoon + 86400000)
      fakeShell.shellConfig = { nightlight: { schedule: "off" } }
      check("and with no schedule, never", second.lookAgainAfter(polarNoon), null)
      finish()
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    first = service.createObject(stage, { shell: fakeShell })
    step1()
  })
}
