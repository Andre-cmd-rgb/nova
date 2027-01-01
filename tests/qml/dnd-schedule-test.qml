// zone: Asia/Tokyo
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications

// Do Not Disturb at set hours: each turn is made once, a switch by hand
// lasts until the next, and both are kept for a shell started again. The
// hours are set from one reading of the clock, a turn 55 minutes from it at
// the nearest, in a zone with no summer time: the test finds the same turns
// whenever it runs.
ShellRoot {
  id: test

  readonly property string path: Quickshell.env("HOME") + "/.local/state/nova/notifications.json"
  readonly property real start: Date.now()
  // An hour ago, moved five minutes the way that keeps it on the same day.
  readonly property int moved: new Date(start - 55 * 60000).getDate() === new Date(start - 60 * 60000).getDate() ? -55 : -65

  property var settings: hours(-60, 60)
  property var dnd: null
  property Item stage: Item {}

  // From <from> minutes from now to <to>, as shell.json has them.
  function hours(from, to) {
    const time = minutes => Qt.formatTime(new Date(start + minutes * 60000), "HH:mm")
    return { schedule: "hours", from: time(from), to: time(to) }
  }

  // notifications.json as last written.
  function kept() {
    file.reload()
    try {
      return JSON.parse(file.text())
    } catch (e) {
      return {}
    }
  }

  FileView {
    id: file
    path: test.path
    blockAllReads: true
    printErrors: false
  }

  Component {
    id: maker
    Notifications.Dnd {
      settings: test.settings
      path: test.path
    }
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  property var steps: [
    ["hours that hold now turn it on, kept with the turn made, by its day", () => { dnd = maker.createObject(stage) },
      () => dnd.on && kept().dnd === true && kept().bySchedule === true && /^on \d{4}-\d\d-\d\d$/.test(kept().turn)],
    ["a timer waits for the next turn, in an hour", () => {}, () => {
      const ahead = (dnd.next - Date.now()) / 60000
      return ahead > 58 && ahead <= 60
    }],
    ["off by hand, it is off", () => dnd.set(false), () => !dnd.on && kept().dnd === false],
    ["  and stays so when the hours move five minutes", () => { settings = hours(moved, 60) }, () => !dnd.on, true],
    ["on by hand, hours that do not hold now turn it off", () => {
      dnd.set(true)
      settings = hours(60, 120)
    }, () => !dnd.on],
    ["hours that hold again turn it on", () => { settings = hours(-60, 60) }, () => dnd.on && kept().turn !== ""],
    ["no hours end what they turned on, and forget the turn", () => { settings = { schedule: "off" } },
      () => !dnd.on && dnd.next === 0 && kept().dnd === false && kept().turn === ""],
    ["the same hours then turn it on again", () => { settings = hours(-60, 60) }, () => dnd.on && kept().turn !== ""],
    ["no hours leave what was turned on by hand", () => {
      dnd.set(false)
      dnd.set(true)
      settings = { schedule: "off" }
    }, () => dnd.on && kept().dnd === true && kept().turn === ""],
    ["a turn is made though it is on already", () => { settings = hours(-60, 60) }, () => dnd.on && kept().turn !== ""],
    ["off by hand", () => dnd.set(false), () => kept().dnd === false],
    ["a shell started again reads its file", () => {
      dnd.destroy()
      dnd = maker.createObject(stage)
    }, () => dnd.loaded && dnd.next > 0],
    ["  and keeps the switch by hand", () => {}, () => !dnd.on, true]
  ]
  function next() {
    const step = steps.shift()
    if (!step) {
      console.log("DONE")
      return Qt.quit()
    }
    step[1]()
    if (step[3]) return waiter.stays(step[2], step[0], next)
    waiter.when(step[2], step[0], () => {
      console.log("ok   " + step[0])
      next()
    })
  }
  Component.onCompleted: Qt.callLater(next)
}
