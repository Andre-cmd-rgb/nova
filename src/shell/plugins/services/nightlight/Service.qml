import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Schedule.js" as Schedule
import "../../panels/weather/Model.js" as Places

// The night light, hyprsunset's warmer screen: the switch by hand, and the
// schedule that switches it by itself, from sunset to sunrise or at set hours
// (shell.json's nightlight). nova-toggle-nightlight does the switching, as it
// does for the keys and the menu, and then has this ask hyprsunset again.
Item {
  id: nightlight

  // Injected by the shell.
  property var shell: null

  readonly property var settings: shell && shell.shellConfig && shell.shellConfig.nightlight ? shell.shellConfig.nightlight : ({})
  // How warm the night is, in kelvin.
  readonly property int night: Schedule.warmth(settings.temperature)
  // "sunset", "hours" or "off".
  readonly property string schedule: settings.schedule === "sunset" || settings.schedule === "hours" ? settings.schedule : "off"
  readonly property int from: Util.minutesOf(settings.from, 22 * 60)
  readonly property int to: Util.minutesOf(settings.to, 7 * 60)

  // hyprsunset's colour temperature in kelvin, or what a switch is setting it
  // to; null while it is not running. Under 6000 K the screen counts as
  // warmed.
  property var kelvin: null
  readonly property bool enabled: kelvin != null && kelvin < 6000

  // The state asked for while a switch runs, "on" or "off": the last one.
  property string waiting: ""

  // The switch by hand, the bar's and Settings': shown at once.
  function setNightlight(on) {
    bySchedule = false
    switchTo(on)
  }

  function switchTo(on) {
    kelvin = on ? night : 6500
    var state = on ? "on" : "off"
    if (switching.running) waiting = state
    else switching.start(state)
  }

  function refresh() {
    if (!asking.running) asking.running = true
  }

  // The answer is a number among some words; a failure is no hyprsunset.
  Process {
    id: asking
    command: ["hyprctl", "hyprsunset", "temperature"]
    stdout: StdioCollector {
      onStreamFinished: {
        var number = String(text == null ? "" : text).match(/\d+/)
        nightlight.kelvin = number ? Number(number[0]) : null
        // Not as the last turn left it: switched by the keys or the menu.
        if (nightlight.kelvin != null && nightlight.made !== "" && nightlight.enabled !== nightlight.made.startsWith("on "))
          nightlight.bySchedule = false
      }
    }
    onExited: code => {
      if (code !== 0) nightlight.kelvin = null
    }
  }

  // One at a time, the last one asked for next. A property, for the tests.
  property Process switching: Process {

    function start(state) {
      command = ["nova-toggle-nightlight", state]
      running = true
    }

    onExited: {
      var next = nightlight.waiting
      nightlight.waiting = ""
      if (next) start(next)
      else nightlight.refresh()
    }
  }

  // ------------------------------------------------------------ schedule

  // Where the sun is reckoned for, as nova-nightlight-place says it: the
  // weather's place, else the time zone's city. Null for none (UTC).
  property var place: null

  // The schedule's last turn at <now>: { on, since }; null with no
  // schedule, or no sun to go by.
  function turnAt(now) {
    if (schedule === "hours") return Util.lastTurn(now, from, to)
    if (schedule === "sunset" && place) return Schedule.lastTurn(now, place.latitude, place.longitude)
    return null
  }

  // Sunrise and sunset on the day of <now> where the place is, for
  // Settings: { rise, set }, or null.
  function sun(now) {
    return place ? Schedule.sun(now, place.latitude, place.longitude) : null
  }

  // Each turn is made once, and a switch by hand lasts until the next. The
  // last one made (Util.turnName) is kept for the session: a shell started
  // again does not make it again, and a new session, which starts off, does.
  property string made: ""
  // Whether the night light is as the last turn left it, with no switch by
  // hand since: the schedule switched off ends a night it turned on.
  property bool bySchedule: false

  FileView {
    id: madeFile

    property bool read: false

    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/nightlight-turn"
    printErrors: false
    onLoaded: readOnce(text())
    onLoadFailed: readOnce("")

    function readOnce(content) {
      if (read) return
      nightlight.made = /^(on|off) \d{4}-\d\d-\d\d$/.test(String(content).trim()) ? String(content).trim() : ""
      nightlight.bySchedule = nightlight.made !== ""
      read = true
      // Not while the load is still ending: a write started in its
      // handler leaves the load dropped.
      Qt.callLater(nightlight.follow)
    }
  }

  function follow() {
    aim()
    if (!madeFile.read) return
    var turn = turnAt(Date.now())
    if (!turn || Util.turnName(turn) === made) return
    made = Util.turnName(turn)
    madeFile.setText(made + "\n")
    bySchedule = true
    switchTo(turn.on)
  }

  // The schedule's next turn (ms), which a timer waits for; 0 for none.
  property real nextTurn: 0

  function turnAfter(now) {
    if (schedule === "hours") return Util.nextTurn(now, from, to)
    if (schedule === "sunset" && place) return Schedule.nextTurn(now, place.latitude, place.longitude)
    return null
  }

  // When the timer looks again after <now> (ms), null for never: at the next
  // turn, or a day on through a polar day or night.
  function lookAgainAfter(now) {
    var next = turnAfter(now)
    if (next !== null) return next
    return schedule === "sunset" && place ? now + 86400000 : null
  }

  function aim() {
    var now = Date.now()
    var next = turnAfter(now)
    nextTurn = next === null ? 0 : next
    var look = lookAgainAfter(now)
    if (look === null) turnTimer.stop()
    else {
      turnTimer.interval = Util.intervalTo(look, now)
      turnTimer.restart()
    }
  }

  Timer {
    id: turnTimer
    onTriggered: nightlight.follow()
  }

  // Switched off, the schedule ends a night it turned on, and leaves one
  // turned on by hand; and it forgets its last turn, so that it makes it
  // again when it is switched back on.
  function stop() {
    if (!madeFile.read || made === "") return
    if (bySchedule && made.startsWith("on ")) switchTo(false)
    made = ""
    bySchedule = false
    madeFile.setText("")
  }

  // Looked up again whenever it may have moved.
  function locate() {
    if (schedule !== "sunset") return
    if (placing.running) placing.again = true
    else placing.running = true
  }

  Process {
    id: placing
    property bool again: false
    command: ["nova-nightlight-place"]
    stdout: StdioCollector {
      onStreamFinished: {
        const found = Places.readPlace(text)
        if (JSON.stringify(found) !== JSON.stringify(nightlight.place)) nightlight.place = found
      }
    }
    onExited: {
      if (!again) return
      again = false
      running = true
    }
  }

  // A turn later, once the schedule and its hours are all the new ones: a
  // change from off to set hours would otherwise see the hours from before.
  onScheduleChanged: {
    if (schedule === "off") stop()
    locate()
    Qt.callLater(follow)
  }
  onFromChanged: Qt.callLater(follow)
  onToChanged: Qt.callLater(follow)
  onPlaceChanged: follow()

  // A timer stands still through a sleep and follows no clock set.
  Connections {
    target: Wake
    function onWoke() {
      nightlight.locate()
      nightlight.follow()
    }
  }

  Component.onCompleted: {
    refresh()
    locate()
  }

  IpcHandler {
    target: "nightlight"

    function refresh(): void {
      nightlight.refresh()
    }
  }
}
