.import "Ical.js" as Ical

// The calendar's events and tasks: read out of its iCalendar file (Ical.js),
// laid out on the days they fall on, their reminders, and the edits the
// window makes, written back into the same file.
//
// An item is one VEVENT or VTODO: { kind: "event" | "task", uid, title,
// notes, location, allDay, start, end, due, dueTime, done, rrule, exdates,
// rdates, recurrenceId, reminder, cancelled, zone, calendar, readOnly }.
// Times are milliseconds; an all-day event's end is the midnight after its
// last day; zone is the clock a timed event repeats on (Ical.parseTime), and
// calendar the id of the calendar it is in. An occurrence is one time an
// item falls on: { item, uid, start, end, instance, recurring }, where
// instance is the start the series gave it, which an occurrence moved on its
// own keeps.

var MINUTE = 60000
var HOUR = 3600000
var DAY = 86400000
var DAYS = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

// ---- days, on the local wall clock

function pad2(n) {
  return n < 10 ? "0" + n : String(n)
}

// A day's first moment: its midnight, or the moment the clocks land on where
// they skip it (Ical.localTime).
function dayStart(time) {
  var t = new Date(time)
  return Ical.localTime(t.getFullYear(), t.getMonth(), t.getDate())
}

// <n> days on, at the same time on the clock across a DST change; from a
// day's first moment, to that day's.
function addDays(time, n) {
  var t = new Date(time)
  if (time === dayStart(time)) return Ical.localTime(t.getFullYear(), t.getMonth(), t.getDate() + n)
  return Ical.localTime(t.getFullYear(), t.getMonth(), t.getDate() + n, t.getHours(), t.getMinutes(), t.getSeconds(), t.getMilliseconds())
}

function daysBetween(a, b) {
  return Math.round((dayStart(b) - dayStart(a)) / DAY)
}

function dayKey(time) {
  var t = new Date(time)
  return t.getFullYear() + "-" + pad2(t.getMonth() + 1) + "-" + pad2(t.getDate())
}

// The first moment of a date given by its numbers, or NaN for one there is
// not (31 April). Noon tells, as no clock skips it.
function dateStart(year, month, date) {
  var noon = new Date(year, month, date, 12)
  return noon.getMonth() === month && noon.getDate() === date ? Ical.localTime(year, month, date) : NaN
}

// "2026-10-29" as its day's first moment, or NaN.
function parseDayKey(key) {
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(key || ""))
  return m ? dateStart(+m[1], +m[2] - 1, +m[3]) : NaN
}

// Minutes since the day's midnight, as the clock shows them.
function minutesInDay(time) {
  var t = new Date(time)
  return t.getHours() * 60 + t.getMinutes()
}

function atMinutes(day, minutes) {
  var t = new Date(day)
  return Ical.localTime(t.getFullYear(), t.getMonth(), t.getDate(), 0, minutes)
}

// The first day of the week <time> is in, a week starting on <weekStart>
// (0 Sunday … 6 Saturday).
function weekOf(time, weekStart) {
  var day = dayStart(time)
  return addDays(day, -((new Date(day).getDay() - weekStart + 7) % 7))
}

// The weeks a month's grid shows, six of seven days each, from the week of
// its first day.
function monthWeeks(year, month, weekStart) {
  var first = weekOf(new Date(year, month, 1, 12).getTime(), weekStart)
  var weeks = []
  for (var w = 0; w < 6; w++) {
    var days = []
    for (var d = 0; d < 7; d++) days.push(addDays(first, w * 7 + d))
    weeks.push(days)
  }
  return weeks
}

// The day weeks start on, as the bar's clock keeps it in shell.json
// ("monday", "sun", 1), or <fallback>, the locale's.
function weekStartFrom(value, fallback) {
  var names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
  var text = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
  for (var i = 0; i < 7; i++) if (text !== "" && (names[i] === text || names[i].slice(0, 3) === text)) return i
  var n = parseInt(text, 10)
  return isFinite(n) ? ((n % 7) + 7) % 7 : ((fallback % 7) + 7) % 7
}

function snap(minutes, step) {
  return Math.round(minutes / step) * step
}

// What a time typed in reads as, in minutes after midnight, or NaN: 9, 930,
// 9:30, 09.30, 9:30 pm, 21:30.
function parseClock(text) {
  var m = /^\s*(\d{1,2})(?:[:.h]?(\d{2}))?\s*([ap]\.?m?\.?)?\s*$/i.exec(String(text || ""))
  if (!m) return NaN
  var h = +m[1], min = m[2] === undefined ? 0 : +m[2]
  if (m[3]) {
    if (h < 1 || h > 12) return NaN
    h = h % 12 + (/^p/i.test(m[3]) ? 12 : 0)
  }
  return h < 24 && min < 60 ? h * 60 + min : NaN
}

// A day typed in: 2026-10-29, or 29/10/2026 and 29.10.2026, day first, as
// the interface is English but not American. Its first moment, or NaN.
function parseDate(text) {
  var t = String(text || "").trim()
  var iso = parseDayKey(t)
  if (!isNaN(iso)) return iso
  var m = /^(\d{1,2})[\/.](\d{1,2})[\/.](\d{4})$/.exec(t)
  return m ? dateStart(+m[3], +m[2] - 1, +m[1]) : NaN
}

// ---- reading

function calendarOf(root) {
  var cal = Ical.child(root, "VCALENDAR")
  if (!cal) {
    cal = { name: "VCALENDAR", props: [], components: [] }
    Ical.setProp(cal, "VERSION", "2.0")
    Ical.setProp(cal, "PRODID", "-//Nova//Calendar//EN")
    root.components.push(cal)
  }
  return cal
}

// Whether a file's text is a calendar's at all.
function isCalendar(text) {
  return /^\s*BEGIN:VCALENDAR/im.test(text)
}

// An empty file reads as no items.
function parse(text) {
  var root = Ical.parse(text)
  calendarOf(root)
  return root
}

// The zones the file's VTIMEZONEs define, read once: an edit made here adds
// none and takes none away.
function zonesOf(root) {
  if (!root.zones) root.zones = Ical.zonesOf(calendarOf(root))
  return root.zones
}

// FREQ, INTERVAL, COUNT, UNTIL, BYDAY, BYMONTHDAY and WKST, as far as this
// calendar repeats them. Anything more (BYSETPOS, BYMONTH, an hourly rule)
// is kept in the file but not followed: such a series shows its first time.
function parseRrule(value) {
  if (!value) return null
  var rule = { freq: "", interval: 1, count: 0, until: null, byday: [], bymonthday: [], wkst: 1, supported: true, text: String(value) }
  var parts = String(value).split(";")
  for (var i = 0; i < parts.length; i++) {
    var eq = parts[i].indexOf("=")
    if (eq < 0) continue
    var key = parts[i].slice(0, eq).toUpperCase()
    var val = parts[i].slice(eq + 1).toUpperCase()
    if (key === "FREQ") rule.freq = val
    else if (key === "INTERVAL") rule.interval = Math.max(1, parseInt(val, 10) || 1)
    else if (key === "COUNT") rule.count = Math.max(0, parseInt(val, 10) || 0)
    else if (key === "UNTIL") {
      var until = Ical.parseTime({ value: val, params: {} })
      if (until) rule.until = until.allDay ? addDays(until.time, 1) - 1 : until.time
    } else if (key === "BYDAY") {
      var days = val.split(",")
      for (var d = 0; d < days.length; d++) {
        var m = /^([+-]?\d{1,2})?(SU|MO|TU|WE|TH|FR|SA)$/.exec(days[d])
        if (!m) { rule.supported = false; continue }
        rule.byday.push({ n: m[1] ? parseInt(m[1], 10) : 0, day: DAYS.indexOf(m[2]) })
      }
    } else if (key === "BYMONTHDAY") {
      var mdays = val.split(",")
      for (var k = 0; k < mdays.length; k++) {
        var md = parseInt(mdays[k], 10)
        if (md && md >= -31 && md <= 31) rule.bymonthday.push(md)
        else rule.supported = false
      }
    } else if (key === "WKST") {
      var w = DAYS.indexOf(val)
      if (w >= 0) rule.wkst = w
    } else {
      rule.supported = false
    }
  }
  if (["DAILY", "WEEKLY", "MONTHLY", "YEARLY"].indexOf(rule.freq) < 0) rule.supported = false
  var ordinals = rule.byday.some(function (b) { return b.n !== 0 })
  if (ordinals && rule.freq !== "MONTHLY") rule.supported = false
  if (rule.bymonthday.length && rule.freq !== "MONTHLY") rule.supported = false
  if (rule.freq === "YEARLY" && rule.byday.length) rule.supported = false
  return rule
}

// The times a list of EXDATEs or RDATEs gives; a period (start/end) by its
// start.
function timesOf(propsList, zones) {
  var out = []
  for (var i = 0; i < propsList.length; i++) {
    var values = String(propsList[i].value).split(",")
    for (var j = 0; j < values.length; j++) {
      var t = Ical.parseTime({ value: values[j].split("/")[0], params: propsList[i].params }, zones)
      if (t) out.push(t.time)
    }
  }
  return out
}

// The first reminder relative to the start: what the window sets, and what
// most programs write. One at the end, or at a fixed time, is not shown, nor
// the one that does nothing (ACTION:NONE), which Apple's calendars write in
// place of none.
function reminderOf(c) {
  for (var i = 0; i < c.components.length; i++) {
    var a = c.components[i]
    if (a.name !== "VALARM" || Ical.text(a, "ACTION").toUpperCase() === "NONE") continue
    var trigger = Ical.prop(a, "TRIGGER")
    if (!trigger || trigger.params.RELATED === "END" || trigger.params.VALUE === "DATE-TIME") continue
    var offset = Ical.parseDuration(trigger.value)
    if (offset !== null) return offset
  }
  return null
}

function itemOf(c, zones) {
  var start = Ical.parseTime(Ical.prop(c, "DTSTART"), zones)
  var uid = Ical.text(c, "UID")
  var recurrence = Ical.parseTime(Ical.prop(c, "RECURRENCE-ID"), zones)
  var item = {
    kind: c.name === "VTODO" ? "task" : "event",
    uid: uid,
    title: Ical.text(c, "SUMMARY"),
    notes: Ical.text(c, "DESCRIPTION"),
    location: Ical.text(c, "LOCATION"),
    allDay: false,
    start: 0,
    end: 0,
    due: null,
    dueTime: false,
    done: false,
    rrule: null,
    exdates: [],
    rdates: [],
    recurrenceId: recurrence ? recurrence.time : null,
    reminder: reminderOf(c),
    cancelled: Ical.text(c, "STATUS").toUpperCase() === "CANCELLED",
    zone: null,
    calendar: "local",
    readOnly: false
  }
  if (c.name === "VTODO") {
    var due = Ical.parseTime(Ical.prop(c, "DUE"), zones) || start
    if (due) {
      item.due = due.time
      item.dueTime = !due.allDay
      item.allDay = due.allDay
      item.start = item.end = due.time
    }
    var status = Ical.text(c, "STATUS").toUpperCase()
    item.done = status === "COMPLETED" || (status === "" && Ical.prop(c, "COMPLETED") !== null)
    return item
  }
  if (!start) return null
  item.allDay = start.allDay
  item.start = start.time
  item.zone = start.zone
  var end = Ical.parseTime(Ical.prop(c, "DTEND"), zones)
  var duration = Ical.prop(c, "DURATION")
  if (end) item.end = end.time
  else if (duration && Ical.parseDuration(duration.value) !== null) item.end = start.time + Ical.parseDuration(duration.value)
  else item.end = start.allDay ? addDays(start.time, 1) : start.time
  if (item.allDay && item.end <= item.start) item.end = addDays(item.start, 1)
  if (item.end < item.start) item.end = item.start
  var rrule = Ical.prop(c, "RRULE")
  if (rrule && item.recurrenceId === null) item.rrule = parseRrule(rrule.value)
  item.exdates = timesOf(Ical.props(c, "EXDATE"), zones)
  if (item.recurrenceId === null) item.rdates = timesOf(Ical.props(c, "RDATE"), zones)
  return item
}

// The items of a calendar's file; <calendar>, { id, readOnly, tasks,
// reminders }, says which calendar they are in, whether they may be changed,
// whether it takes tasks (a subscription's feed, say, does not), and whether
// its reminders are said.
function items(root, calendar) {
  var cal = calendarOf(root)
  var zones = zonesOf(root)
  var out = []
  for (var i = 0; i < cal.components.length; i++) {
    var c = cal.components[i]
    if (c.name !== "VEVENT" && c.name !== "VTODO") continue
    if (c.name === "VTODO" && calendar && calendar.tasks === false) continue
    var item = itemOf(c, zones)
    if (!item || !item.uid) continue
    if (calendar) {
      item.calendar = calendar.id
      item.readOnly = !!calendar.readOnly
      if (calendar.reminders === false) item.reminder = null
    }
    out.push(item)
  }
  return out
}

// ---- repeating

// A series' days are counted on the plain calendar (Date.UTC, which no clock
// change touches), and its times set on the clock of its zone: the one its
// start's TZID names, UTC, or, floating, in the system's zone or in one the
// file does not define, this computer's.
function wallParts(item, time) {
  if (item.zone) {
    var w = new Date(time + item.zone.offsetAt(time))
    return { y: w.getUTCFullYear(), m: w.getUTCMonth(), d: w.getUTCDate(), minutes: w.getUTCHours() * 60 + w.getUTCMinutes(), seconds: w.getUTCSeconds() }
  }
  var t = new Date(time)
  return { y: t.getFullYear(), m: t.getMonth(), d: t.getDate(), minutes: t.getHours() * 60 + t.getMinutes(), seconds: t.getSeconds() }
}

function wallTime(item, y, m, d, minutes, seconds) {
  if (item.zone) return item.zone.wallToUtc(Date.UTC(y, m, d, 0, minutes, seconds))
  return Ical.localTime(y, m, d, 0, minutes, seconds)
}

function weekday(y, m, d) {
  return new Date(Date.UTC(y, m, d)).getUTCDay()
}

// The days a period of the rule offers, in order, at the series' time of day.
function periodStarts(item, rule, k) {
  var first = wallParts(item, item.start)
  function at(y, m, d) {
    return wallTime(item, y, m, d, first.minutes, first.seconds)
  }
  var out = []
  if (rule.freq === "DAILY") {
    var day = new Date(Date.UTC(first.y, first.m, first.d + k * rule.interval))
    var weekdays = rule.byday.map(function (b) { return b.day })
    if (!weekdays.length || weekdays.indexOf(day.getUTCDay()) >= 0) out.push(at(day.getUTCFullYear(), day.getUTCMonth(), day.getUTCDate()))
  } else if (rule.freq === "WEEKLY") {
    var weekStart = first.d - ((weekday(first.y, first.m, first.d) - rule.wkst + 7) % 7)
    var days = rule.byday.length ? rule.byday.map(function (b) { return b.day }) : [weekday(first.y, first.m, first.d)]
    var offsets = days.map(function (d) { return (d - rule.wkst + 7) % 7 }).sort(function (a, b) { return a - b })
    for (var i = 0; i < offsets.length; i++) {
      if (i > 0 && offsets[i] === offsets[i - 1]) continue
      var date = new Date(Date.UTC(first.y, first.m, weekStart + k * 7 * rule.interval + offsets[i]))
      out.push(at(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()))
    }
  } else if (rule.freq === "MONTHLY") {
    var month = new Date(Date.UTC(first.y, first.m + k * rule.interval, 1))
    var y = month.getUTCFullYear(), m = month.getUTCMonth()
    var length = new Date(Date.UTC(y, m + 1, 0)).getUTCDate()
    var dates = []
    if (rule.bymonthday.length) {
      rule.bymonthday.forEach(function (d) {
        var date = d > 0 ? d : length + d + 1
        if (date >= 1 && date <= length) dates.push(date)
      })
    } else if (rule.byday.length) {
      rule.byday.forEach(function (b) {
        var matches = []
        for (var d = 1; d <= length; d++) if (weekday(y, m, d) === b.day) matches.push(d)
        if (b.n === 0) dates = dates.concat(matches)
        else {
          var pick = b.n > 0 ? matches[b.n - 1] : matches[matches.length + b.n]
          if (pick) dates.push(pick)
        }
      })
    } else if (first.d <= length) {
      dates.push(first.d)
    }
    dates.sort(function (a, b) { return a - b })
    for (var j = 0; j < dates.length; j++) if (j === 0 || dates[j] !== dates[j - 1]) out.push(at(y, m, dates[j]))
  } else if (rule.freq === "YEARLY") {
    var year = first.y + k * rule.interval
    if (new Date(Date.UTC(year, first.m, first.d)).getUTCMonth() === first.m) out.push(at(year, first.m, first.d))
  }
  return out
}

// The starts of a series that are on screen between <from> and <to>: those
// that begin before <to> and end after <from>. The first is the series' own
// start; COUNT counts the times the rule makes, RDATE adds some and EXDATE
// takes some away.
function expand(item, from, to) {
  var length = item.end - item.start
  var visible = function (s) { return s < to && Math.max(s + length, s + 1) > from }
  var excluded = function (s) { return item.exdates.indexOf(s) >= 0 }
  var made = ruleStarts(item, from, to, visible, excluded)
  var added = item.rdates.filter(function (s) { return visible(s) && !excluded(s) && made.indexOf(s) < 0 })
  return added.length ? made.concat(added).sort(function (a, b) { return a - b }) : made
}

function ruleStarts(item, from, to, visible, excluded) {
  var length = item.end - item.start
  var rule = item.rrule
  if (!rule || !rule.supported) return visible(item.start) && !excluded(item.start) ? [item.start] : []
  var out = []
  var n = 0
  // Without a count, the periods long before the window need not be walked.
  var k = 0
  if (!rule.count && (rule.freq === "DAILY" || rule.freq === "WEEKLY")) {
    var span = (rule.freq === "DAILY" ? 1 : 7) * rule.interval * DAY
    k = Math.max(0, Math.floor((from - length - item.start) / span) - 1)
  }
  if (k === 0 || rule.count) {
    n = 1
    if (visible(item.start) && !excluded(item.start)) out.push(item.start)
  }
  for (var guard = 0; guard < 5000; guard++, k++) {
    var starts = periodStarts(item, rule, k)
    for (var i = 0; i < starts.length; i++) {
      var s = starts[i]
      if (s <= item.start) continue
      if (rule.until !== null && s > rule.until) return out
      if (s >= to) return out
      if (rule.count && ++n > rule.count) return out
      if (visible(s) && !excluded(s)) out.push(s)
    }
    if (rule.count && n >= rule.count) return out
  }
  return out
}

// Where an occurrence is kept on another zone's clock: that place, and the
// times its clock shows, as times here that show the same; or null.
function elsewhere(o) {
  var zone = o.item.zone
  if (!zone || !zone.id || o.item.allDay) return null
  var apart = zone.offsetAt(o.start) + new Date(o.start).getTimezoneOffset() * MINUTE
  return apart === 0 ? null : { place: zone.id.split("/").pop().replace(/_/g, " "), start: o.start + apart, end: o.end + apart }
}

function byStart(a, b) {
  if (a.start !== b.start) return a.start - b.start
  if (a.item.allDay !== b.item.allDay) return a.item.allDay ? -1 : 1
  return String(a.item.title).localeCompare(String(b.item.title))
}

// Every occurrence between <from> and <to>: events, the times a series
// falls on (one moved on its own in its place), and dated tasks on their day.
function occurrences(list, from, to) {
  var moved = {}
  list.forEach(function (item) {
    if (item.kind === "event" && item.recurrenceId !== null) moved[item.calendar + "\n" + item.uid + "@" + item.recurrenceId] = true
  })
  var out = []
  list.forEach(function (item) {
    if (item.cancelled) return
    if (item.kind === "task") {
      if (item.due === null) return
      var day = dayStart(item.due)
      if (day < to && addDays(day, 1) > from) out.push({ item: item, uid: item.uid, start: item.due, end: item.due, instance: item.due, recurring: false })
      return
    }
    if (item.recurrenceId !== null) {
      if (item.start < to && Math.max(item.end, item.start + 1) > from)
        out.push({ item: item, uid: item.uid, start: item.start, end: item.end, instance: item.recurrenceId, recurring: true })
      return
    }
    var starts = expand(item, from, to)
    for (var i = 0; i < starts.length; i++) {
      if (moved[item.calendar + "\n" + item.uid + "@" + starts[i]]) continue
      out.push({ item: item, uid: item.uid, start: starts[i], end: starts[i] + (item.end - item.start), instance: starts[i], recurring: item.rrule !== null || item.rdates.length > 0 })
    }
  })
  return out.sort(byStart)
}

// ---- laying out

// A day's timed events as boxes in minutes from its midnight, side by side
// where they overlap: { occ, top, bottom, column, columns }. One that starts
// the day before, or ends the day after, is cut at midnight; none is shorter
// than a quarter of an hour.
function dayLayout(occs, day) {
  var next = addDays(day, 1)
  var boxes = []
  occs.forEach(function (o) {
    if (o.item.kind !== "event" || o.item.allDay) return
    if (o.start >= next || Math.max(o.end, o.start + 1) <= day) return
    var top = o.start <= day ? 0 : minutesInDay(o.start)
    var bottom = o.end >= next ? 1440 : minutesInDay(o.end)
    if (o.end > day && bottom === 0) bottom = 1440
    bottom = Math.min(1440, Math.max(bottom, top + 15))
    boxes.push({ occ: o, top: top, bottom: bottom, column: 0, columns: 1 })
  })
  boxes.sort(function (a, b) { return a.top - b.top || b.bottom - a.bottom })
  var cluster = []
  var clusterEnd = -1
  function place() {
    var ends = []
    cluster.forEach(function (box) {
      var col = 0
      while (col < ends.length && ends[col] > box.top) col++
      ends[col] = box.bottom
      box.column = col
    })
    cluster.forEach(function (box) { box.columns = ends.length })
  }
  boxes.forEach(function (box) {
    if (cluster.length && box.top >= clusterEnd) {
      place()
      cluster = []
      clusterEnd = -1
    }
    cluster.push(box)
    clusterEnd = Math.max(clusterEnd, box.bottom)
  })
  if (cluster.length) place()
  return boxes
}

// What a day has besides its timed events: the all-day events on it, then
// its tasks, those still to do first.
function dayItems(occs, day) {
  var next = addDays(day, 1)
  var events = occs.filter(function (o) {
    return o.item.kind === "event" && o.item.allDay && o.start < next && o.end > day
  })
  var tasks = occs.filter(function (o) {
    return o.item.kind === "task" && o.start >= day && o.start < next
  }).sort(function (a, b) { return (a.item.done - b.item.done) || byStart(a, b) })
  return events.concat(tasks)
}

// Everything on a day, in the order the bar's agenda reads it: all-day
// events, the timed ones by their start, then the tasks.
function agenda(occs, day) {
  var next = addDays(day, 1)
  var timed = occs.filter(function (o) {
    return o.item.kind === "event" && !o.item.allDay && o.start < next && Math.max(o.end, o.start + 1) > day
  })
  var rest = dayItems(occs, day)
  var allDay = rest.filter(function (o) { return o.item.kind === "event" })
  var tasks = rest.filter(function (o) { return o.item.kind === "task" })
  return allDay.concat(timed, tasks)
}

// A row of days, each with its items in <lists>, as the lines it shows: an
// event over several days keeps one line across them, and where there are
// more than <fits> the last one says how many more. For each day, { more,
// lines }, a line being null or { occ, span, joined }: how many days from this
// one it goes on, and whether it came from the day before.
function rowLines(lists, fits) {
  var days = []
  lists.forEach(function (list, d) {
    var line = d > 0 ? days[d - 1].map(function (o) { return list.indexOf(o) >= 0 ? o : null }) : []
    list.forEach(function (o) {
      if (line.indexOf(o) >= 0) return
      var free = line.indexOf(null)
      if (free < 0) line.push(o)
      else line[free] = o
    })
    while (line.length && line[line.length - 1] === null) line.pop()
    days.push(line)
  })
  var shown = days.map(function (line) { return line.length > fits ? fits - 1 : line.length })
  return days.map(function (line, d) {
    return {
      more: line.slice(shown[d]).filter(Boolean).length,
      lines: line.slice(0, shown[d]).map(function (o, i) {
        if (o === null) return null
        var has = function (day) { return day >= 0 && day < days.length && i < shown[day] && days[day][i] === o }
        var span = 1
        while (has(d + span)) span++
        return { occ: o, span: span, joined: has(d - 1) }
      })
    }
  })
}

// The days between <from> and <to> with anything on them, as dayKey()s.
function busyDays(occs, from, to) {
  var out = {}
  occs.forEach(function (o) {
    var last = o.item.kind === "task" ? o.start : (o.item.allDay ? o.end - 1 : Math.max(o.start, o.end - 1))
    for (var d = dayStart(o.start); d <= last && d < to; d = addDays(d, 1))
      if (d >= dayStart(from)) out[dayKey(d)] = true
  })
  return out
}

// Tasks still to do from before <today>, the oldest first.
function overdueTasks(list, today) {
  return list.filter(function (i) { return i.kind === "task" && !i.done && i.due !== null && i.due < today })
    .sort(function (a, b) { return a.due - b.due })
}

// Tasks with no day, those still to do first, then by title.
function undatedTasks(list) {
  return list.filter(function (i) { return i.kind === "task" && i.due === null })
    .sort(function (a, b) { return (a.done - b.done) || String(a.title).localeCompare(String(b.title)) })
}

// ---- searching

// The items whose title, place or notes have every word of <query>, each at
// its next time from <now>'s day, or its last before it, within two years:
// the coming ones first, by when, then those gone by, the latest first, then
// tasks with no day. A series is found once, by its first time that matches.
function search(list, query, now) {
  var words = String(query || "").toLowerCase().split(/\s+/).filter(function (w) { return w !== "" })
  if (!words.length) return []
  function matches(item) {
    var text = (item.title + "\n" + item.location + "\n" + item.notes).toLowerCase()
    return words.every(function (w) { return text.indexOf(w) >= 0 })
  }
  var keys = {}
  list.forEach(function (i) { if (!i.cancelled && matches(i)) keys[i.calendar + "\n" + i.uid] = true })
  var group = list.filter(function (i) { return keys[i.calendar + "\n" + i.uid] })
  var today = dayStart(now)
  var seen = {}
  var out = []
  function take(o) {
    var key = o.item.calendar + "\n" + o.uid
    if (seen[key] || !matches(o.item)) return
    seen[key] = true
    out.push(o)
  }
  occurrences(group, today, addDays(today, 730)).forEach(take)
  occurrences(group, addDays(today, -730), today).reverse().forEach(take)
  group.forEach(function (i) {
    if (i.kind === "task" && i.due === null && matches(i)) out.push({ item: i, uid: i.uid, start: 0, end: 0, instance: 0, recurring: false })
  })
  return out.slice(0, 200)
}

// ---- reminders

// The reminders due after <from>, up to and including <to>: { time, occ }.
// An event's comes its reminder before its start (or after, for an all-day
// event's "on the day"); a task with a time, at that time, while not done.
function alarms(list, from, to) {
  var out = []
  // As far around as the earliest reminder before, or latest after, its time.
  var reach = 2 * DAY
  list.forEach(function (i) { if (i.reminder !== null) reach = Math.max(reach, Math.abs(i.reminder) + DAY) })
  occurrences(list, from - reach, to + reach).forEach(function (o) {
    var time = null
    if (o.item.kind === "event" && o.item.reminder !== null) time = o.start + o.item.reminder
    else if (o.item.kind === "task" && o.item.dueTime && !o.item.done) time = o.start
    if (time !== null && time > from && time <= to) out.push({ time: time, occ: o })
  })
  return out.sort(function (a, b) { return a.time - b.time })
}

// What a reminder is for, once its time has passed: an event still to end,
// or a task still to do, today. A shutdown over the time of one an hour
// before a meeting that is over says nothing of it.
function stillDue(alarm, now) {
  var o = alarm.occ
  if (o.item.kind === "task") return !o.item.done && dayStart(o.start) === dayStart(now)
  return Math.max(o.end, o.start + 1) > now
}

// ---- repeat and reminder choices, as the window offers them

var REPEATS = [
  { value: "none", label: "Never" },
  { value: "daily", label: "Every Day" },
  { value: "weekdays", label: "Every Weekday" },
  { value: "weekly", label: "Every Week" },
  { value: "biweekly", label: "Every 2 Weeks" },
  { value: "monthly", label: "Every Month" },
  { value: "yearly", label: "Every Year" }
]

function repeatRule(preset, start) {
  var day = DAYS[new Date(start).getDay()]
  switch (preset) {
    case "daily": return "FREQ=DAILY"
    case "weekdays": return "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
    case "weekly": return "FREQ=WEEKLY;BYDAY=" + day
    case "biweekly": return "FREQ=WEEKLY;INTERVAL=2;BYDAY=" + day
    case "monthly": return "FREQ=MONTHLY"
    case "yearly": return "FREQ=YEARLY"
  }
  return ""
}

// The choice a rule is, or "custom" for one the window did not make (an end
// date, a count, other days), which it keeps until another is picked.
function repeatPreset(rule, start) {
  if (!rule) return "none"
  if (rule.count || rule.until !== null || !rule.supported) return "custom"
  var presets = ["daily", "weekdays", "weekly", "biweekly", "monthly", "yearly"]
  for (var i = 0; i < presets.length; i++) {
    var made = parseRrule(repeatRule(presets[i], start))
    if (sameRule(made, rule)) return presets[i]
  }
  return "custom"
}

function sameRule(a, b) {
  var days = function (r) { return r.byday.map(function (x) { return x.n + ":" + x.day }).sort().join(",") }
  return a.freq === b.freq && a.interval === b.interval && days(a) === days(b) &&
    a.bymonthday.join(",") === b.bymonthday.join(",")
}

var TIMED_REMINDERS = [
  { value: "none", label: "None" },
  { value: "0", label: "At the Start" },
  { value: "-300000", label: "5 Minutes Before" },
  { value: "-600000", label: "10 Minutes Before" },
  { value: "-900000", label: "15 Minutes Before" },
  { value: "-1800000", label: "30 Minutes Before" },
  { value: "-3600000", label: "1 Hour Before" },
  { value: "-86400000", label: "1 Day Before" }
]

var ALL_DAY_REMINDERS = [
  { value: "none", label: "None" },
  { value: "32400000", label: "On the Day, 9:00" },
  { value: "-54000000", label: "The Day Before, 9:00" }
]

// A new timed event's; a new all-day one has none.
var DEFAULT_REMINDER = -10 * MINUTE

function reminderValue(offset) {
  return offset === null || offset === undefined ? "none" : String(offset)
}

function reminderOffset(value) {
  return value === "none" || value === "" || value === undefined ? null : parseInt(value, 10)
}

// The reminder's choice, with one the window did not make added as itself.
function reminderOptions(allDay, offset) {
  var options = (allDay ? ALL_DAY_REMINDERS : TIMED_REMINDERS).slice()
  var value = reminderValue(offset)
  if (!options.some(function (o) { return o.value === value })) {
    var minutes = Math.round(Math.abs(offset) / MINUTE)
    options.push({ value: value, label: minutes + (minutes === 1 ? " Minute " : " Minutes ") + (offset < 0 ? "Before" : "After") })
  }
  return options
}

// ---- editing

function newUid(now) {
  return Math.floor(now).toString(36) + "-" + Math.floor(Math.random() * 2147483647).toString(36) + "@nova"
}

function componentsOf(root, uid) {
  return calendarOf(root).components.filter(function (c) {
    return (c.name === "VEVENT" || c.name === "VTODO") && Ical.text(c, "UID") === uid
  })
}

function masterOf(root, uid) {
  var list = componentsOf(root, uid).filter(function (c) { return !Ical.prop(c, "RECURRENCE-ID") })
  return list.length ? list[0] : null
}

function overrideOf(root, uid, instance) {
  var zones = zonesOf(root)
  var list = componentsOf(root, uid).filter(function (c) {
    var r = Ical.parseTime(Ical.prop(c, "RECURRENCE-ID"), zones)
    return r && r.time === instance
  })
  return list.length ? list[0] : null
}

// A change is stamped as one, for whatever later reads or syncs the file.
function touch(c, now) {
  Ical.setProp(c, "DTSTAMP", Ical.formatUtc(now))
  Ical.setProp(c, "LAST-MODIFIED", Ical.formatUtc(now))
  var seq = Ical.prop(c, "SEQUENCE")
  if (seq) Ical.setProp(c, "SEQUENCE", (parseInt(seq.value, 10) || 0) + 1)
}

function setText(c, name, value) {
  if (value) Ical.setProp(c, name, Ical.escapeText(value))
  else Ical.removeProp(c, name)
}

function setReminder(c, offset) {
  c.components = c.components.filter(function (a) { return a.name !== "VALARM" })
  if (offset === null || offset === undefined) return
  var alarm = { name: "VALARM", props: [], components: [] }
  Ical.setProp(alarm, "ACTION", "DISPLAY")
  Ical.setProp(alarm, "DESCRIPTION", "Reminder")
  Ical.setProp(alarm, "TRIGGER", Ical.formatDuration(offset))
  c.components.push(alarm)
}

// Writes only what changes: a start or an end as it was keeps the zone
// another program wrote it in, unless <rezone> asks for this computer's;
// one changed is written in the system's.
function setTimes(c, start, end, allDay, zone, zones, rezone) {
  end = allDay ? Math.max(end, addDays(dayStart(start), 1)) : Math.max(end, start)
  var was = Ical.parseTime(Ical.prop(c, "DTSTART"), zones)
  var sameStart = was !== null && was.time === start && was.allDay === allDay && !rezone
  if (!sameStart) Ical.setTime(c, "DTSTART", start, allDay, zone)
  var wasEnd = Ical.parseTime(Ical.prop(c, "DTEND"), zones)
  var duration = Ical.prop(c, "DURATION")
  var length = duration ? Ical.parseDuration(duration.value) : null
  var sameEnd = sameStart && (wasEnd ? wasEnd.time === end && wasEnd.allDay === allDay : length !== null && was.time + length === end)
  if (sameEnd) return
  Ical.removeProp(c, "DURATION")
  Ical.setTime(c, "DTEND", end, allDay, zone)
}

// <fields>: { title, notes, location, start, end, allDay, repeat, reminder }.
// Returns the new event's uid.
function addEvent(root, fields, now, zone) {
  var c = { name: "VEVENT", props: [], components: [] }
  var uid = newUid(now)
  Ical.setProp(c, "UID", uid)
  Ical.setProp(c, "DTSTAMP", Ical.formatUtc(now))
  Ical.setProp(c, "CREATED", Ical.formatUtc(now))
  Ical.setProp(c, "LAST-MODIFIED", Ical.formatUtc(now))
  Ical.setProp(c, "SEQUENCE", "0")
  setTimes(c, fields.start, fields.end, !!fields.allDay, zone)
  setText(c, "SUMMARY", fields.title || "New Event")
  setText(c, "DESCRIPTION", fields.notes)
  setText(c, "LOCATION", fields.location)
  var rule = repeatRule(fields.repeat, fields.start)
  if (rule) Ical.setProp(c, "RRULE", rule)
  setReminder(c, fields.reminder === undefined ? null : fields.reminder)
  calendarOf(root).components.push(c)
  return uid
}

// <time>, <days> and <minutes> on by the clock: across a change to or from
// summer time, a series moved stays at the time of day it was moved to.
function shiftWall(time, days, minutes) {
  return atMinutes(addDays(dayStart(time), days), minutesInDay(time) + minutes)
}

// A time the series was given (an EXDATE, a RECURRENCE-ID) moved with it:
// <days> on, at the series' new time of day, <wall> minutes after midnight
// on this computer's clock, or by <minutes> where it has none (made all-day).
function moveInstance(time, days, minutes, wall) {
  return wall === null ? shiftWall(time, days, minutes) : atMinutes(addDays(dayStart(time), days), wall)
}

function shiftTimes(c, name, days, minutes, allDay, zone, zones, wall) {
  var shifted = timesOf(Ical.props(c, name), zones).map(function (t) { return moveInstance(t, days, minutes, wall) })
  Ical.removeProp(c, name)
  shifted.forEach(function (t) {
    c.props.push({ name: name, params: allDay ? { VALUE: "DATE" } : (zone ? { TZID: zone } : {}),
      value: allDay ? Ical.formatDate(t) : Ical.formatLocal(t) })
  })
}

// The days of a weekly rule, moved <days> on with the series.
function shiftRuleDays(c, days) {
  var p = Ical.prop(c, "RRULE")
  if (!p || days % 7 === 0) return
  var value = p.value.replace(/BYDAY=([^;]*)/i, function (m, list) {
    return "BYDAY=" + list.split(",").map(function (d) {
      var x = /^([+-]?\d{1,2})?(SU|MO|TU|WE|TH|FR|SA)$/i.exec(d)
      if (!x) return d
      return (x[1] || "") + DAYS[(DAYS.indexOf(x[2].toUpperCase()) + days % 7 + 7) % 7]
    }).join(",")
  })
  Ical.setProp(c, "RRULE", value, p.params)
}

// Edits the occurrence of <uid> that the series put at <instance>: on its
// own (scope "this", for one time of a series) or the whole event. Only the
// fields given change. For the whole series, a new start moves it by as much,
// by the clock, as it moves this time from where the series put it: its
// weekdays, the times taken out of it, and those moved on their own, this
// one too, which also take what else was changed for all of them.
function updateEvent(root, uid, instance, fields, scope, now, zone) {
  var done = editEvent(root, uid, instance, fields, scope, now, zone)
  if (done) dropOrphans(root, uid)
  return done
}

function editEvent(root, uid, instance, fields, scope, now, zone) {
  var zones = zonesOf(root)
  var master = masterOf(root, uid)
  var own = overrideOf(root, uid, instance)
  if (!master && !own) return false
  var item = itemOf(master || own, zones)
  var series = master && (item.rrule !== null || item.rdates.length > 0)
  if (series && scope === "this") {
    if (!own) {
      own = JSON.parse(JSON.stringify(master))
      own.props = own.props.filter(function (p) {
        return ["RRULE", "EXDATE", "RDATE", "DTSTART", "DTEND", "DURATION"].indexOf(p.name) < 0
      })
      Ical.setTime(own, "RECURRENCE-ID", instance, item.allDay, zone)
      setTimes(own, instance, instance + (item.end - item.start), item.allDay, zone, zones)
      calendarOf(root).components.push(own)
    }
    return applyFields(own, fields, now, zone, false, zones)
  }
  if (!series) return applyFields(master || own, fields, now, zone, !!master, zones)

  var allDay = fields.allDay !== undefined ? !!fields.allDay : item.allDay
  var flipped = allDay !== item.allDay
  var timed = fields.start !== undefined || fields.end !== undefined
  var days = 0
  var minutes = 0
  // The time of day every time of the series is at once moved, on this
  // computer's clock: a series in another zone (New York's, UTC) is then
  // at that time here, the time moved where it was dropped.
  var wall = null
  var length = item.end - item.start
  var masterFields = {}
  for (var key in fields) masterFields[key] = fields[key]
  if (timed) {
    var start = fields.start !== undefined ? fields.start : instance
    days = daysBetween(instance, start)
    minutes = minutesInDay(start) - minutesInDay(instance)
    if (!allDay) wall = minutesInDay(start)
    length = (fields.end !== undefined ? fields.end : start + length) - start
    masterFields.start = moveInstance(item.start, days, minutes, wall)
    masterFields.end = masterFields.start + length
    // Its times are this computer's from now on, its start one of them.
    masterFields.rezone = item.zone !== null && wall !== null
  }
  var moves = days !== 0 || minutes !== 0 || (wall !== null && wall !== minutesInDay(item.start))
  if (moves || flipped) shiftTimes(master, "EXDATE", days, minutes, allDay, zone, zones, wall)
  if (days !== 0) shiftRuleDays(master, days)
  componentsOf(root, uid).forEach(function (c) {
    if (c === master || !Ical.prop(c, "RECURRENCE-ID")) return
    // A time moved on its own keeps no hours of its own in a series made
    // all-day, nor its day alone in one given hours: it goes back into it.
    if (flipped) {
      removeComponent(root, c)
      return
    }
    var moved = itemOf(c, zones)
    if (moves || (c === own && timed)) {
      var from = shiftWall(moved.start, days, minutes)
      if (moves) shiftTimes(c, "RECURRENCE-ID", days, minutes, allDay, zone, zones, wall)
      setTimes(c, from, from + (c === own && timed ? length : moved.end - moved.start), moved.allDay, zone, zones)
    }
    applyWords(c, fields)
    touch(c, now)
  })
  return applyFields(master, masterFields, now, zone, true, zones)
}

// The fields a change to occurrence <o> makes, for every time of its series:
// a new start or end moves the series as far, by the clock, from where it put
// this time as the change moves it from where it is.
function forAll(o, fields) {
  var f = {}
  for (var key in fields) f[key] = fields[key]
  if (f.start === undefined && f.end === undefined) return f
  var start = f.start !== undefined ? f.start : o.start
  var end = f.end !== undefined ? f.end : start + (o.end - o.start)
  f.start = shiftWall(o.instance, daysBetween(o.start, start), minutesInDay(start) - minutesInDay(o.start))
  f.end = f.start + (end - start)
  return f
}

// What an event says, besides when: its title, notes, place and reminder.
function applyWords(c, fields) {
  if (fields.title !== undefined) setText(c, "SUMMARY", fields.title || "New Event")
  if (fields.notes !== undefined) setText(c, "DESCRIPTION", fields.notes)
  if (fields.location !== undefined) setText(c, "LOCATION", fields.location)
  if (fields.reminder !== undefined) setReminder(c, fields.reminder)
}

function applyFields(c, fields, now, zone, isMaster, zones) {
  var item = itemOf(c, zones)
  applyWords(c, fields)
  if (fields.start !== undefined || fields.end !== undefined || fields.allDay !== undefined) {
    var allDay = fields.allDay !== undefined ? !!fields.allDay : item.allDay
    var start = fields.start !== undefined ? fields.start : item.start
    var end = fields.end !== undefined ? fields.end : start + (item.end - item.start)
    setTimes(c, start, end, allDay, zone, zones, fields.rezone)
  }
  if (isMaster && fields.repeat !== undefined && fields.repeat !== "custom") {
    var startNow = itemOf(c, zones).start
    var rule = repeatRule(fields.repeat, startNow)
    if (rule) Ical.setProp(c, "RRULE", rule)
    else Ical.removeProp(c, "RRULE")
  }
  touch(c, now)
  return true
}

function removeComponent(root, c) {
  var cal = calendarOf(root)
  cal.components = cal.components.filter(function (x) { return x !== c })
}

// A series that no longer repeats has no times of its own left.
function dropOrphans(root, uid) {
  var master = masterOf(root, uid)
  // A time of a series whose event is not in this file is all there is of it.
  if (!master || Ical.prop(master, "RRULE") || Ical.prop(master, "RDATE")) return
  componentsOf(root, uid).forEach(function (c) {
    if (Ical.prop(c, "RECURRENCE-ID")) removeComponent(root, c)
  })
  Ical.removeProp(master, "EXDATE")
}

// One time of a series (scope "this"), or the event and every time of it.
function deleteEvent(root, uid, instance, scope, now, zone) {
  var master = masterOf(root, uid)
  var own = overrideOf(root, uid, instance)
  if (scope === "this" && master && (Ical.prop(master, "RRULE") || Ical.prop(master, "RDATE"))) {
    if (own) removeComponent(root, own)
    var item = itemOf(master, zonesOf(root))
    master.props.push({ name: "EXDATE", params: item.allDay ? { VALUE: "DATE" } : (zone ? { TZID: zone } : {}),
      value: item.allDay ? Ical.formatDate(instance) : Ical.formatLocal(instance) })
    touch(master, now)
    return true
  }
  componentsOf(root, uid).forEach(function (c) { removeComponent(root, c) })
  return true
}

// <fields>: { title, notes, due (or null), dueTime }. Returns its uid.
function addTask(root, fields, now, zone) {
  var c = { name: "VTODO", props: [], components: [] }
  var uid = newUid(now)
  Ical.setProp(c, "UID", uid)
  Ical.setProp(c, "DTSTAMP", Ical.formatUtc(now))
  Ical.setProp(c, "CREATED", Ical.formatUtc(now))
  Ical.setProp(c, "LAST-MODIFIED", Ical.formatUtc(now))
  Ical.setProp(c, "SEQUENCE", "0")
  Ical.setProp(c, "STATUS", "NEEDS-ACTION")
  setText(c, "SUMMARY", fields.title || "New Task")
  setText(c, "DESCRIPTION", fields.notes)
  if (fields.due !== null && fields.due !== undefined) Ical.setTime(c, "DUE", fields.due, !fields.dueTime, zone)
  calendarOf(root).components.push(c)
  return uid
}

function updateTask(root, uid, fields, now, zone) {
  var c = masterOf(root, uid)
  if (!c) return false
  if (fields.title !== undefined) setText(c, "SUMMARY", fields.title || "New Task")
  if (fields.notes !== undefined) setText(c, "DESCRIPTION", fields.notes)
  if (fields.due !== undefined) {
    if (fields.due === null) {
      Ical.removeProp(c, "DUE")
      Ical.removeProp(c, "DTSTART")
    } else {
      Ical.removeProp(c, "DTSTART")
      Ical.setTime(c, "DUE", fields.due, !fields.dueTime, zone)
    }
  }
  if (fields.done !== undefined) {
    if (fields.done) {
      Ical.setProp(c, "STATUS", "COMPLETED")
      Ical.setProp(c, "COMPLETED", Ical.formatUtc(now))
      Ical.setProp(c, "PERCENT-COMPLETE", "100")
    } else {
      Ical.setProp(c, "STATUS", "NEEDS-ACTION")
      Ical.removeProp(c, "COMPLETED")
      Ical.removeProp(c, "PERCENT-COMPLETE")
    }
  }
  touch(c, now)
  return true
}

// A task dragged to another day keeps its time on the clock, if it has one;
// dragged off the calendar, it has no day.
function moveTask(root, uid, day, now, zone) {
  var c = masterOf(root, uid)
  if (!c) return false
  var item = itemOf(c, zonesOf(root))
  if (day === null) return updateTask(root, uid, { due: null }, now, zone)
  var due = item.dueTime ? atMinutes(day, minutesInDay(item.due)) : dayStart(day)
  return updateTask(root, uid, { due: due, dueTime: item.dueTime }, now, zone)
}

function deleteTask(root, uid) {
  componentsOf(root, uid).forEach(function (c) { removeComponent(root, c) })
  return true
}

// ---- from one calendar to another

// An item taken out of its calendar, every time of it, as a file's text with
// the zones it names; "" when there is none of that uid.
function take(root, uid) {
  var list = componentsOf(root, uid)
  if (!list.length) return ""
  var named = {}
  function walk(c) {
    c.props.forEach(function (p) { if (p.params.TZID) named[p.params.TZID] = true })
    c.components.forEach(walk)
  }
  list.forEach(walk)
  var zones = calendarOf(root).components.filter(function (c) { return c.name === "VTIMEZONE" && named[Ical.text(c, "TZID")] })
  list.forEach(function (c) { removeComponent(root, c) })
  return Ical.serialize({ components: [{ name: "VCALENDAR", props: [], components: zones.concat(list) }] })
}

// What take() gave, put into this calendar, with the zones it lacks.
function put(root, text) {
  var from = calendarOf(Ical.parse(text))
  var cal = calendarOf(root)
  var have = {}
  cal.components.forEach(function (c) { if (c.name === "VTIMEZONE") have[Ical.text(c, "TZID")] = true })
  var added = false
  from.components.forEach(function (c) {
    if (c.name === "VTIMEZONE" && !have[Ical.text(c, "TZID")]) {
      cal.components.unshift(c)
      root.zones = null
    } else if (c.name === "VEVENT" || c.name === "VTODO") {
      cal.components.push(c)
      added = true
    }
  })
  return added
}

function serialize(root) {
  return Ical.serialize(root)
}
