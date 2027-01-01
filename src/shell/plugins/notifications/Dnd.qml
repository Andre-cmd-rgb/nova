import QtQuick
import Quickshell.Io
import qs.Commons

// Do Not Disturb: the switch, and the hours it holds by itself every day
// (shell.json's doNotDisturb, which nova-notification-schedule sets). Each
// turn of the hours is made once, and a switch by hand lasts until the next,
// as on a Mac. The last turn made is kept with the switch, in <path>, so that
// neither a restart nor a reboot makes it again, and one missed while the
// computer was off is made as the shell starts.
Item {
  id: dnd

  // shell.json's doNotDisturb.
  property var settings: ({})
  property string path: ""

  property bool on: false
  // The schedule's last turn made (Util.turnName), and whether the switch is
  // as it left it.
  property string turn: ""
  property bool bySchedule: false
  property bool loaded: false

  readonly property bool scheduled: settings.schedule === "hours"
  readonly property int from: Util.minutesOf(settings.from, 22 * 60)
  readonly property int to: Util.minutesOf(settings.to, 7 * 60)
  // When the next turn is, in ms; 0 without a schedule.
  property real next: 0

  function set(value) {
    bySchedule = false
    on = value
    save.restart()
  }

  // Makes the last turn, if it has not been made, and waits for the next.
  function follow() {
    const now = Date.now()
    const coming = scheduled ? Util.nextTurn(now, from, to) : null
    next = coming === null ? 0 : coming
    if (next === 0) timer.stop()
    else {
      timer.interval = Util.intervalTo(next, now)
      timer.restart()
    }
    if (!loaded || !scheduled) return
    const last = Util.lastTurn(now, from, to)
    if (!last || Util.turnName(last) === turn) return
    turn = Util.turnName(last)
    bySchedule = true
    on = last.on
    save.restart()
  }

  // Switched off, the schedule ends a Do Not Disturb it turned on, and
  // forgets its last turn, to make it again when it is back on.
  function stop() {
    follow()
    if (!loaded || turn === "") return
    if (bySchedule) on = false
    turn = ""
    bySchedule = false
    save.restart()
  }

  // A turn later, once the schedule and its hours are all the new ones.
  onScheduledChanged: scheduled ? Qt.callLater(follow) : stop()
  onFromChanged: Qt.callLater(follow)
  onToChanged: Qt.callLater(follow)

  // A timer does not follow a sleep, a clock set or a new time zone.
  Connections {
    target: Wake
    function onWoke() { dnd.follow() }
  }

  Timer {
    id: timer
    onTriggered: dnd.follow()
  }

  Timer {
    id: save
    interval: 200
    onTriggered: if (dnd.loaded) file.setText(JSON.stringify({ dnd: dnd.on, turn: dnd.turn, bySchedule: dnd.bySchedule }) + "\n")
  }

  FileView {
    id: file
    path: dnd.path
    printErrors: false
    onLoaded: read(text())
    onLoadFailed: read("{}")

    function read(text) {
      if (dnd.loaded) return
      let kept = {}
      try {
        kept = JSON.parse(text) || {}
      } catch (e) {
        // Cut short by a crash: as though there were none.
      }
      dnd.on = kept.dnd === true
      dnd.turn = /^(on|off) \d{4}-\d\d-\d\d$/.test(kept.turn) ? kept.turn : ""
      dnd.bySchedule = dnd.turn !== "" && kept.bySchedule === true
      dnd.loaded = true
      dnd.follow()
    }
  }
}
