import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// An event or a task, new or as it is, and the calendar it is in. Days are
// typed as 2026-10-29 or 29/10/2026, times as 9:30, 930 or 9:30 pm; a new
// start takes the end with it. Only what was changed is saved, and what a
// read-only calendar has is shown, not edited.
Card {
  id: editor

  required property var calendar

  // The occurrence opened, or null for a new item.
  property var occ: null
  property string kind: "event"
  property bool allDay: false
  property string repeat: "none"
  property string reminder: "none"
  property bool done: false
  property string calendarId: "local"
  // The calendar a new item went in last, for the next one.
  property string lastCalendar: "local"
  property string error: ""
  // What it opened with, to save only what changed.
  property var original: ({})
  // The start the end was last kept in step with.
  property real keptStart: NaN

  readonly property bool isNew: occ === null
  readonly property bool isEvent: kind === "event"
  readonly property bool readOnly: occ !== null && occ.item.readOnly
  readonly property var store: calendar.store
  readonly property var elsewhere: occ !== null && isEvent ? Model.elsewhere(occ) : null
  // The calendars it can go in. Two of a name say where each is.
  readonly property var choices: {
    var list = store ? store.choices(kind) : []
    var accounts = store ? store.accounts : []
    var twice = function (c) { return list.filter(function (x) { return x.name === c.name }).length > 1 }
    return list.map(function (c) {
      var where = c.kind === "local" ? "On this computer" : (accounts.filter(function (a) { return a.id === c.account })[0] || {}).name
      return { value: c.id, label: twice(c) && where ? c.name + " · " + where : c.name }
    })
  }

  title: isNew ? (isEvent ? "New event" : "New task") : isEvent ? "Event" : "Task"
  cardWidth: Style.space(460)
  onCanceled: opened = false

  function dateText(time) {
    return Qt.formatDate(new Date(time), "yyyy-MM-dd")
  }

  function clockText(time) {
    return editor.calendar.clock(time)
  }

  // Where a new item of <wanted> goes: the calendar the last one went in, or
  // this computer's, or the first that takes it, one shown before any other.
  function calendarFor(wanted) {
    var all = store ? store.choices(wanted) : []
    var shown = all.filter(function (c) { return c.shown })
    var list = shown.length ? shown : all
    var has = function (id) { return list.some(function (c) { return c.id === id }) }
    return has(lastCalendar) ? lastCalendar : has("local") || !list.length ? "local" : list[0].id
  }

  function create(wanted, start, end, wholeDay) {
    occ = null
    kind = wanted
    calendarId = calendarFor(kind)
    original = {}
    fill({ title: "", notes: "", location: "", allDay: wholeDay, start: start, end: end, repeat: "none",
      reminder: wholeDay ? null : Model.DEFAULT_REMINDER, due: start, dueTime: !wholeDay, done: false })
  }

  function edit(o) {
    var item = o.item
    occ = o
    kind = item.kind
    calendarId = item.calendar
    original = {
      title: item.title, notes: item.notes, location: item.location, allDay: item.allDay, start: o.start, end: o.end,
      repeat: item.kind === "event" ? Model.repeatPreset(item.rrule, item.start) : "none", reminder: item.reminder,
      due: item.due, dueTime: item.dueTime, done: item.done
    }
    fill(original)
  }

  function fill(v) {
    error = ""
    titleField.text = v.title
    notes.text = v.notes
    place.text = v.location
    allDay = v.allDay
    repeat = v.repeat
    reminder = Model.reminderValue(v.reminder)
    done = v.done
    if (isEvent) {
      startDate.text = dateText(v.start)
      startClock.text = clockText(v.start)
      // An all-day event shows the last day it is on, not the midnight after.
      endDate.text = dateText(v.allDay ? Math.max(v.start, Model.addDays(v.end, -1)) : v.end)
      endClock.text = clockText(v.end)
      keptStart = v.start
    } else {
      dueDate.text = v.due === null ? "" : dateText(v.due)
      dueClock.text = v.due !== null && v.dueTime ? clockText(v.due) : ""
    }
    opened = true
    Qt.callLater(function () {
      if (editor.readOnly) return closeButton.forceActiveFocus()
      titleField.forceActiveFocus()
      titleField.selectAll()
    })
  }

  // The moment a day's field and a clock's name, or NaN.
  function timeOf(date, clock) {
    var day = Model.parseDate(date.text)
    var minutes = allDay ? 0 : Model.parseClock(clock.text)
    return isNaN(day) || isNaN(minutes) ? NaN : allDay ? day : Model.atMinutes(day, minutes)
  }

  function startValue() {
    return timeOf(startDate, startClock)
  }

  function endValue() {
    var end = timeOf(endDate, endClock)
    return allDay && !isNaN(end) ? Model.addDays(end, 1) : end
  }

  // The start moved: the end goes as far.
  function keepLength() {
    var start = startValue(), end = endValue()
    if (isNaN(start)) return
    if (!isNaN(keptStart) && !isNaN(end)) {
      var moved = end + (start - keptStart)
      endDate.text = dateText(allDay ? Model.addDays(moved, -1) : moved)
      if (!allDay) endClock.text = clockText(moved)
    }
    keptStart = start
  }

  function setAllDay(on) {
    var start = startValue()
    allDay = on
    // Minutes before mean nothing to a day, nor nine the day before to a
    // meeting.
    if (reminder !== "none") reminder = on ? Model.ALL_DAY_REMINDERS[1].value : String(Model.DEFAULT_REMINDER)
    if (!on && !isNaN(start)) setTimes(Model.atMinutes(Model.dayStart(start), 9 * 60))
    keptStart = startValue()
  }

  // An hour from <start>.
  function setTimes(start) {
    startDate.text = dateText(start)
    startClock.text = clockText(start)
    endDate.text = dateText(start + Model.HOUR)
    endClock.text = clockText(start + Model.HOUR)
  }

  function setKind(value) {
    if (value === kind) return
    var start = isEvent ? startValue() : Model.parseDate(dueDate.text)
    kind = value
    if (!choices.some(function (c) { return c.value === calendarId })) calendarId = calendarFor(value)
    if (value === "task") {
      dueDate.text = isNaN(start) ? "" : dateText(start)
      dueClock.text = isNaN(start) || allDay ? "" : clockText(start)
      return
    }
    // At the task's time, or nine on its day; as the event was, if the task
    // kept its day and time.
    var minutes = Model.parseClock(dueClock.text)
    var at = Model.atMinutes(isNaN(start) ? calendar.today : start, isNaN(minutes) ? 9 * 60 : minutes)
    var was = startValue()
    if (isNaN(was) || Model.dayStart(was) !== Model.dayStart(at) || (!allDay && was !== at)) setTimes(at)
    keptStart = startValue()
  }

  function wrong(words) {
    error = words
    return null
  }

  // The fields to save, only those changed for an item as it was; or null,
  // with <error> saying what is wrong.
  function values() {
    // A start typed in and saved straight away takes the end with it too.
    if (isEvent && startValue() !== keptStart) keepLength()
    var v = { title: titleField.text.trim(), notes: notes.text }
    if (isEvent) {
      v.location = place.text
      v.allDay = allDay
      v.start = startValue()
      v.end = endValue()
      v.repeat = repeat
      v.reminder = Model.reminderOffset(reminder)
      if (isNaN(v.start)) return wrong(allDay ? "Write the first day like 2026-12-03." : "Write the start like 2026-12-03 and 9:00.")
      if (isNaN(v.end)) return wrong(allDay ? "Write the last day like 2026-12-03." : "Write the end like 2026-12-03 and 10:00.")
      if (v.end < v.start || (allDay && v.end <= v.start)) return wrong("It ends before it starts.")
    } else {
      var day = dueDate.text.trim() === "" ? null : Model.parseDate(dueDate.text)
      var minutes = dueClock.text.trim() === "" ? null : Model.parseClock(dueClock.text)
      if (day !== null && isNaN(day)) return wrong("Write the day like 2026-12-03.")
      if (minutes !== null && isNaN(minutes)) return wrong("Write the time like 9:00.")
      if (minutes !== null && day === null) return wrong("Give it a day too, not just a time.")
      v.due = minutes === null ? day : Model.atMinutes(day, minutes)
      v.dueTime = minutes !== null
      v.done = done
    }
    if (isNew) return Object.assign(v, { calendar: calendarId })
    var changed = {}
    for (var key in v) if (v[key] !== original[key]) changed[key] = v[key]
    // A day and its hours are one change.
    ;[["allDay", "start", "end"], ["due", "dueTime"]].forEach(function (group) {
      if (group.some(function (k) { return changed[k] !== undefined })) group.forEach(function (k) { changed[k] = v[k] })
    })
    if (calendarId !== occ.item.calendar) changed.calendar = calendarId
    return changed
  }

  function save() {
    var v = readOnly ? null : values()
    if (v === null && !readOnly) return
    opened = false
    if (readOnly) return
    if (isNew) lastCalendar = calendarId
    editor.calendar.saveItem(occ, kind, v)
  }

  function entered(event) {
    event.accepted = !notes.activeFocus || readOnly
    if (event.accepted) save()
  }
  Keys.onReturnPressed: function (event) { entered(event) }
  Keys.onEnterPressed: function (event) { entered(event) }

  component Input: TextField {
    height: Style.space(32)
    readOnly: editor.readOnly
    // In a Field, its label; on its own, what it asks for.
    Accessible.name: (parent && parent.parent && parent.parent.label) || placeholderText
  }
  component Day: Input {
    width: Style.space(112)
    placeholderText: "YYYY-MM-DD"
  }
  component Clock: Input {
    visible: !editor.allDay
    width: Style.space(84)
  }
  component Weekday: Words {
    property string date: ""
    readonly property real day: Model.parseDate(date)
    height: Style.space(32)
    verticalAlignment: Text.AlignVCenter
    text: isNaN(day) ? "" : editor.calendar.weekdayName(day, true)
    quiet: true
    font.pixelSize: Style.font.bodySmall
  }
  component Choice: Dropdown {
    width: Math.min(Style.space(240), parent ? parent.width : 0)
    rowHeight: Style.space(32)
    enabled: !editor.readOnly
  }

  ButtonGroup {
    visible: editor.isNew
    name: "Event or task"
    options: [{ value: "event", label: "Event" }, { value: "task", label: "Task" }]
    value: editor.kind
    onChanged: function (value) { editor.setKind(value) }
  }

  Input {
    id: titleField
    width: parent.width
    placeholderText: editor.isEvent ? "Title" : "What to do"
  }

  Field {
    visible: editor.readOnly || editor.choices.length > 1
    label: "Calendar"
    Rectangle {
      id: dot
      width: Style.space(4)
      height: Style.space(32)
      radius: width / 2
      color: editor.store ? editor.store.colorOf(editor.calendarId) : Commons.Color.accent
    }
    Choice {
      visible: !editor.readOnly
      width: Math.min(Style.space(240), parent.width) - dot.width - Style.space(8)
      options: editor.choices
      value: editor.calendarId
      onChanged: function (value) { editor.calendarId = value }
    }
    Words {
      visible: editor.readOnly
      height: Style.space(32)
      verticalAlignment: Text.AlignVCenter
      text: editor.calendar.calendarName(editor.calendarId)
    }
  }

  // ---- an event

  Toggle {
    visible: editor.isEvent && !editor.readOnly
    width: parent.width
    label: "All day"
    checked: editor.allDay
    onClicked: editor.setAllDay(!editor.allDay)
  }
  Field {
    visible: editor.isEvent
    label: editor.allDay ? "From" : "Starts"
    Day { id: startDate; onEditingFinished: editor.keepLength() }
    Clock { id: startClock; placeholderText: "9:00"; onEditingFinished: editor.keepLength() }
    Weekday { date: startDate.text }
  }
  Field {
    visible: editor.isEvent
    label: editor.allDay ? "To" : "Ends"
    Day { id: endDate }
    Clock { id: endClock; placeholderText: "10:00" }
    Weekday { date: endDate.text }
  }
  // One another zone keeps says when it is there.
  Field {
    visible: editor.elsewhere !== null
    Words {
      width: parent.width
      text: editor.elsewhere ? editor.clockText(editor.elsewhere.start) + "–" + editor.clockText(editor.elsewhere.end) + " in " + editor.elsewhere.place : ""
      quiet: true
      font.pixelSize: Style.font.bodySmall
    }
  }
  Field {
    visible: editor.isEvent && !(editor.readOnly && editor.repeat === "none")
    label: "Repeats"
    Choice {
      options: editor.repeat === "custom" ? Model.REPEATS.concat([{ value: "custom", label: "As set elsewhere" }]) : Model.REPEATS
      value: editor.repeat
      onChanged: function (value) { editor.repeat = value }
    }
  }
  Field {
    visible: editor.isEvent && !editor.readOnly
    label: "Reminder"
    Choice {
      options: Model.reminderOptions(editor.allDay, Model.reminderOffset(editor.reminder), editor.clockText)
      value: editor.reminder
      onChanged: function (value) { editor.reminder = value }
    }
  }
  Field {
    visible: editor.isEvent && !(editor.readOnly && place.text === "")
    label: "Where"
    Input { id: place; width: parent.width; placeholderText: "Location" }
  }

  // ---- a task

  Field {
    visible: !editor.isEvent
    label: "Day"
    Day { id: dueDate; placeholderText: "None" }
    Clock { id: dueClock; visible: true; placeholderText: "Any time" }
    Weekday { date: dueDate.text }
  }
  Toggle {
    visible: !editor.isEvent && !editor.isNew
    width: parent.width
    enabled: !editor.readOnly
    label: "Done"
    checked: editor.done
    onClicked: editor.done = !editor.done
  }

  NotesField {
    id: notes
    visible: !(editor.readOnly && text === "")
    width: parent.width
    height: Math.max(Style.space(64), Math.min(Style.space(160), implicitHeight))
    placeholderText: "Notes"
    readOnly: editor.readOnly
  }

  Words {
    visible: editor.error !== ""
    width: parent.width
    text: editor.error
    color: Commons.Color.urgent
    wrapMode: Text.Wrap
  }

  buttons: [
    Button {
      visible: !editor.isNew && !editor.readOnly
      tabStop: true
      text: "Delete"
      foreground: Commons.Color.urgent
      bordered: true
      onClicked: {
        editor.opened = false
        editor.calendar.deleteItem(editor.occ)
      }
    },
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button {
        visible: !editor.readOnly
        tabStop: true
        text: "Cancel"
        bordered: true
        onClicked: editor.opened = false
      }
      Button {
        visible: !editor.readOnly
        tabStop: true
        text: "Save"
        bordered: true
        selected: true
        onClicked: editor.save()
      }
      Button {
        id: closeButton
        visible: editor.readOnly
        tabStop: true
        text: "Close"
        bordered: true
        selected: true
        onClicked: editor.opened = false
      }
    }
  ]
}
