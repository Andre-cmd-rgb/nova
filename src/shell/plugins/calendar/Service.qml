import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model
import "../../Commons/ClockFormat.js" as ClockFormat

// The calendar behind its window and the bar's clock: its calendars
// (Calendars.qml), and the reminders, said as notifications whether the window
// is open or not.
//
// One timer waits for the next reminder, a day at most. It stands still while
// the computer sleeps and does not follow a clock set by hand or a new time
// zone, so those (Wake) say what came due since and aim it again. A reminder
// already past when its event comes in, from a sync say, is not said: the
// phone that made it has said it. How far the reminders have been looked at is
// kept over a restart, which says those missed while there is still a reason.
Item {
  id: root

  property var shell: null

  readonly property var store: storeItem
  readonly property string statePath: Commons.Color.stateHome + "/nova/calendar.json"
  // Until when the reminders have been looked at, and what the file has of it.
  property real said: 0
  property real saidKept: 0
  property bool stateRead: false
  property bool looked: false
  // Until when the last look found none due: past it, one may be that the
  // timer has not come to yet.
  property real quietUntil: 0

  Calendars {
    id: storeItem
    lock: typeof root.shell?.serviceFor === "function" ? root.shell.serviceFor("nova.lock") : null
    onItemsChanged: root.changed()
  }

  // The events changed: a reminder that had come due is said, one the change
  // itself brings already past is not.
  function changed() {
    var now = Date.now()
    if (!looked || now >= quietUntil) {
      remind()
      return
    }
    said = now
    keep(now)
    schedule(now)
  }

  // Written only when a restart would say a reminder again from what the file
  // has, when the clock went back past it, or after two days.
  function keep(now) {
    if (saidKept > 0 && saidKept <= now && now - saidKept < 2 * Model.DAY
      && Model.alarms(storeItem.items, saidKept, now).length === 0) return
    saidKept = now
    stateFile.setText(JSON.stringify({ said: now }) + "\n")
  }

  function remind() {
    if (!storeItem.loaded || !stateRead) return
    var now = Date.now()
    // Never said one: from now, not from the beginning of time.
    var from = said > 0 && said < now ? said : now
    var due = Model.alarms(storeItem.items, from, now).filter(function (a) { return Model.stillDue(a, now) })
    due.forEach(function (a) { root.notify(a, now) })
    said = now
    looked = true
    keep(now)
    schedule(now)
  }

  // The next reminder's time, 0 with none in two days.
  property real nextAlarm: 0
  function schedule(now) {
    var next = Model.alarms(storeItem.items, now, now + 2 * Model.DAY)
    nextAlarm = next.length ? next[0].time : 0
    quietUntil = next.length ? next[0].time : now + 2 * Model.DAY
    tick.interval = Commons.Util.intervalTo(next.length ? next[0].time : now + Model.DAY, now)
    tick.restart()
  }

  // ---- for the bar's clock

  readonly property var items: storeItem.items

  // dayKey()s, between <from> and <to>.
  function busyDays(from, to) {
    return Model.busyDays(Model.occurrences(storeItem.items, from, to), from, to)
  }

  function agenda(day) {
    return Model.agenda(Model.occurrences(storeItem.items, day, Model.addDays(day, 1)), day)
  }

  // The first moment of a day by its key (2026-09-06), or <after> days on.
  function dayStart(key, after) {
    return Model.addDays(Model.parseDayKey(key), after || 0)
  }

  function toggleTask(uid, calendarId) {
    var task = storeItem.items.filter(function (i) { return i.uid === uid && (!calendarId || i.calendar === calendarId) })[0]
    if (task) storeItem.updateTask(uid, { done: !task.done }, task.calendar)
  }

  function colorOf(calendarId) {
    return storeItem.colorOf(calendarId)
  }

  function show(day) {
    if (shell && typeof shell.summon === "function")
      shell.summon("nova.calendar", JSON.stringify(day ? { date: Model.dayKey(day) } : {}))
  }

  function clock(time) {
    return ClockFormat.timeOf(time, ClockFormat.twentyFourIn(shell ? shell.shellConfig : null))
  }

  function notify(alarm, now) {
    var o = alarm.occ
    var title = o.item.title || (o.item.kind === "task" ? "Task" : "Event")
    var headline = title
    var detail = ""
    if (o.item.kind === "task") {
      detail = "Due at " + clock(o.start)
    } else if (o.item.allDay) {
      headline = title + (Model.dayStart(o.start) === Model.dayStart(now) ? ", today" : ", tomorrow")
      detail = "All day"
    } else {
      var minutes = Math.round((o.start - now) / Model.MINUTE)
      headline = minutes > 1 ? title + " in " + (minutes >= 120 ? Math.round(minutes / 60) + " hours" : minutes + " minutes")
        : minutes >= -1 ? title + ", now" : title + ", started at " + clock(o.start)
      detail = clock(o.start) + "–" + clock(o.end)
    }
    if (o.item.location) detail += " · " + o.item.location
    Quickshell.execDetached(["nova-notification-send", "-u", "normal", "-t", "30000", "-g", "󰃭", "--app-name", "Calendar", "--", headline, detail,
      "--exec", "nova-shell", "shell", "summon", "nova.calendar", JSON.stringify({ date: Model.dayKey(o.start) })])
  }

  Process {
    running: true
    command: ["mkdir", "-p", root.statePath.replace(/\/[^\/]*$/, "")]
  }

  Timer {
    id: tick
    onTriggered: root.remind()
  }

  FileView {
    id: stateFile
    path: root.statePath
    atomicWrites: true
    printErrors: false
    onLoaded: {
      try {
        var state = JSON.parse(text())
        root.said = root.saidKept = Number(state.said) || 0
      } catch (e) {
        root.said = root.saidKept = 0
      }
      root.stateRead = true
      root.remind()
    }
    onLoadFailed: {
      root.stateRead = true
      root.remind()
    }
  }

  Connections {
    target: storeItem
    function onLoadedChanged() { root.remind() }
  }

  Connections {
    target: Commons.Wake
    function onWoke() { root.remind() }
  }
}
