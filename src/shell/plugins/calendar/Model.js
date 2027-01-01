.import "../../Commons/ClockFormat.js" as ClockFormat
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
// The fewest and the most days a period of each rule has.
var PERIODS = { DAILY: [1, 1], WEEKLY: [7, 7], MONTHLY: [28, 31], YEARLY: [365, 366] }
// What a file from anywhere may ask for, past any calendar's own: a repeated
// event longer than this is shown for so long, a rule's count looked for no
// further than so many periods, and a rule written longer not followed.
var LONGEST = 400 * DAY
var WALKED = 5000
var RULE_LENGTH = 1000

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

// A day typed in: 2026-10-29, 29.10.2026, or 29/10/2026 as the region writes
// it, in the US 10/29/2026. Its first moment, or NaN.
function parseDate(text, region) {
  var t = String(text || "").trim()
  var iso = parseDayKey(t)
  if (!isNaN(iso)) return iso
  var m = /^(\d{1,2})([\/.])(\d{1,2})\2(\d{4})$/.exec(t)
  if (!m) return NaN
  return m[2] === "/" && ClockFormat.monthFirst(region) ? dateStart(+m[4], +m[1] - 1, +m[3]) : dateStart(+m[4], +m[3] - 1, +m[1])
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

// The zones the file's VTIMEZONEs define, read once (an edit made here adds
// none and takes none away), and the system's for those it only names
// (root.known, which the store gives).
function zonesOf(root) {
  if (!root.zones) root.zones = Object.assign({}, root.known, Ical.zonesOf(calendarOf(root)))
  return root.zones
}

// The zones the file names and nothing defines, but for <own>, the one this
// computer is in: as the system's zone database would name them, and no more
// than a calendar can need.
function lackingZones(root, own) {
  var zones = zonesOf(root)
  var found = {}
  calendarOf(root).components.forEach(function (c) {
    c.props.forEach(function (p) { if (p.params.TZID && !zones[p.params.TZID]) found[p.params.TZID] = true })
  })
  return Object.keys(found).filter(function (name) { return name !== own && /^[A-Za-z0-9_+\/-]{1,64}$/.test(name) }).slice(0, 200)
}

// The zones a text of VTIMEZONEs defines.
function readZones(text) {
  return Ical.zonesOf(calendarOf(Ical.parse(text)))
}

// The parts of a rule this calendar follows. One with others (an hourly
// rule, BYWEEKNO) is kept in the file, and shows its first time.
var RULE_PARTS = ["FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "BYMONTHDAY", "BYMONTH", "BYSETPOS", "WKST"]

function parseRrule(value) {
  if (!value) return null
  var parts = Ical.ruleParts(value)
  var list = function (name) { return (parts[name] || "").split(",").filter(function (v) { return v !== "" }) }
  var numbers = function (name) { return list(name).map(Number) }
  var until = Ical.parseTime({ value: parts.UNTIL, params: {} })
  var days = list("BYDAY").map(function (d) { return /^([+-]?\d{1,2})?(SU|MO|TU|WE|TH|FR|SA)$/.exec(d) })
  var rule = {
    freq: parts.FREQ || "",
    interval: Math.max(1, parseInt(parts.INTERVAL, 10) || 1),
    count: Math.max(0, parseInt(parts.COUNT, 10) || 0),
    until: until ? (until.allDay ? addDays(until.time, 1) - 1 : until.time) : null,
    byday: days.filter(Boolean).map(function (m) { return { n: parseInt(m[1], 10) || 0, day: DAYS.indexOf(m[2]) } }),
    bymonthday: numbers("BYMONTHDAY"),
    bymonth: numbers("BYMONTH"),
    bysetpos: numbers("BYSETPOS"),
    wkst: DAYS.indexOf(parts.WKST) >= 0 ? DAYS.indexOf(parts.WKST) : 1,
    supported: false
  }
  // The days are a month's, or with a yearly rule those of the months named.
  var inMonths = rule.freq === "MONTHLY" || (rule.freq === "YEARLY" && rule.bymonth.length > 0)
  var ofMonth = rule.bymonthday.length > 0 || rule.byday.some(function (b) { return b.n !== 0 }) || (rule.freq === "YEARLY" && rule.byday.length > 0)
  rule.supported = PERIODS[rule.freq] !== undefined && value.length <= RULE_LENGTH && days.every(Boolean) && (inMonths || !ofMonth)
    && rule.bymonthday.concat(rule.bymonth, rule.bysetpos).every(function (n) { return n && Math.round(n) === n })
    && Object.keys(parts).every(function (name) { return RULE_PARTS.indexOf(name) >= 0 })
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

// The days of a month a rule names, as Date.UTC has them, in order: those of
// BYMONTHDAY and of BYDAY, with its place in the month (2TU, -1FR), or both
// at once; with neither, the one the series starts on.
function monthDays(rule, y, m, date) {
  var first = new Date(Date.UTC(y, m, 1)).getUTCDay()
  var length = new Date(Date.UTC(y, m + 1, 0)).getUTCDate()
  var out = []
  for (var d = 1; d <= length; d++) {
    var named = rule.bymonthday.indexOf(d) >= 0 || rule.bymonthday.indexOf(d - length - 1) >= 0
    var place = Math.ceil(d / 7), fromEnd = -Math.ceil((length - d + 1) / 7)
    var weekday = (first + d - 1) % 7
    var onDay = rule.byday.some(function (b) { return b.day === weekday && (b.n === 0 || b.n === place || b.n === fromEnd) })
    if (rule.bymonthday.length || rule.byday.length ? (named || !rule.bymonthday.length) && (onDay || !rule.byday.length) : d === date)
      out.push(Date.UTC(y, m, d))
  }
  return out
}

// The times the rule's <k>th period offers, in order, at the series' time of
// day.
function periodStarts(item, rule, k) {
  var first = wallParts(item, item.start)
  var on = k * rule.interval
  var weekday = function (day) { return new Date(day).getUTCDay() }
  var wanted = rule.byday.map(function (b) { return b.day })
  var days = []
  if (rule.freq === "DAILY") {
    days.push(Date.UTC(first.y, first.m, first.d + on))
    if (wanted.length) days = days.filter(function (day) { return wanted.indexOf(weekday(day)) >= 0 })
  } else if (rule.freq === "WEEKLY") {
    var own = weekday(Date.UTC(first.y, first.m, first.d))
    if (!wanted.length) wanted.push(own)
    for (var i = 0; i < 7; i++)
      if (wanted.indexOf((rule.wkst + i) % 7) >= 0) days.push(Date.UTC(first.y, first.m, first.d - (own - rule.wkst + 7) % 7 + on * 7 + i))
  } else if (rule.freq === "MONTHLY") {
    days = monthDays(rule, first.y, first.m + on, first.d)
  } else {
    var months = rule.bymonth.length ? rule.bymonth.slice().sort(function (a, b) { return a - b }) : [first.m + 1]
    months.forEach(function (m) { days = days.concat(monthDays(rule, first.y + on, m - 1, first.d)) })
  }
  if (rule.bymonth.length) days = days.filter(function (day) { return rule.bymonth.indexOf(new Date(day).getUTCMonth() + 1) >= 0 })
  if (rule.bysetpos.length)
    days = days.filter(function (day, i) { return rule.bysetpos.indexOf(i + 1) >= 0 || rule.bysetpos.indexOf(i - days.length) >= 0 })
  return days.map(function (day) {
    var t = new Date(day)
    return wallTime(item, t.getUTCFullYear(), t.getUTCMonth(), t.getUTCDate(), first.minutes, first.seconds)
  })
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
  var length = Math.min(item.end - item.start, LONGEST)
  var rule = item.rrule
  if (!rule || !rule.supported) return visible(item.start) && !excluded(item.start) ? [item.start] : []
  var out = []
  var fewest = PERIODS[rule.freq][0] * rule.interval * DAY, most = PERIODS[rule.freq][1] * rule.interval * DAY
  var last = Math.min(rule.until === null ? Infinity : rule.until, rule.count ? lastOf(item, rule, to) : Infinity)
  if (visible(item.start) && !excluded(item.start)) out.push(item.start)
  // The periods long before the window need not be walked.
  for (var k = Math.max(0, Math.floor((from - length - item.start) / most) - 1); item.start + (k - 1) * fewest < to; k++) {
    var starts = periodStarts(item, rule, k)
    for (var i = 0; i < starts.length; i++) {
      var s = starts[i]
      if (s <= item.start) continue
      if (s >= to || s > last) return out
      if (visible(s) && !excluded(s)) out.push(s)
    }
  }
  return out
}

// The last time a rule with a COUNT makes, looked for once; Infinity for one
// that makes too few times before <to> to come to it.
function lastOf(item, rule, to) {
  var periods = (to - item.start) / (PERIODS[rule.freq][0] * rule.interval * DAY) + 2
  var once = rule.byday.length + rule.bymonthday.length + rule.bymonth.length === 0
  if (rule.count > 1 + periods * (once ? 1 : PERIODS[rule.freq][1])) return Infinity
  if (rule.last !== undefined) return rule.last
  rule.last = rule.count === 1 ? item.start : Infinity
  for (var k = 0, n = 1; k < WALKED && rule.last === Infinity; k++) {
    var starts = periodStarts(item, rule, k)
    for (var i = 0; i < starts.length && n < rule.count; i++)
      if (starts[i] > item.start && ++n === rule.count) rule.last = starts[i]
  }
  return rule.last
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

// When the time of an item that starts at <start> ends: as long after as its
// own, and for an all-day one as many days, as a day the clocks change on is
// an hour shorter or longer.
function endOf(item, start) {
  return item.allDay ? addDays(start, daysBetween(item.start, item.end)) : start + (item.end - item.start)
}

// Every occurrence between <from> and <to>: events, the times a series
// falls on (one moved on its own in its place), and dated tasks on their day.
function occurrences(list, from, to) {
  var moved = movedTimes(list)
  var out = []
  list.forEach(function (item) { timesOfItem(item, moved, from, to, out) })
  return out.sort(byStart)
}

// The times of series that events moved on their own take the place of.
function movedTimes(list) {
  var moved = {}
  list.forEach(function (item) {
    if (item.kind === "event" && item.recurrenceId !== null) moved[item.calendar + "\n" + item.uid + "@" + item.recurrenceId] = true
  })
  return moved
}

// One item's occurrences between <from> and <to>, added to <out>.
function timesOfItem(item, moved, from, to, out) {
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
    out.push({ item: item, uid: item.uid, start: starts[i], end: endOf(item, starts[i]), instance: starts[i], recurring: item.rrule !== null || item.rdates.length > 0 })
  }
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
    for (var d = dayStart(Math.max(o.start, from)); d <= last && d < to; d = addDays(d, 1)) out[dayKey(d)] = true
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

// Whether an occurrence is over by <now>: a task is once it is done.
function isOver(o, now) {
  return o.item.kind === "task" ? o.item.done : Math.max(o.end, o.start + 1) <= now
}

// The items whose title, place or notes have every word of <query>, each at
// its next time from <now> on, or its last, within two years: the coming ones
// first, by when, then overdue tasks, then what is over, both the latest
// first, then tasks with no day. A series is found once, by its first time
// that matches.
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
  function open(o) {
    return !isOver(o, now)
  }
  var gone = occurrences(group, addDays(today, -730), addDays(today, 1)).reverse()
  occurrences(group, today, addDays(today, 730)).filter(open).forEach(take)
  gone.filter(open).forEach(take)
  gone.forEach(take)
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
  var moved = movedTimes(list)
  var out = []
  list.forEach(function (item) {
    var offset = item.kind === "event" ? item.reminder : item.dueTime && !item.done ? 0 : null
    if (offset === null) return
    var around = []
    timesOfItem(item, moved, from - offset, to - offset + 1, around)
    around.forEach(function (o) {
      var time = o.start + offset
      if (time > from && time <= to) out.push({ time: time, occ: o })
    })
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

// How far off an event is, as its reminder says it; "" once it has started.
function countdown(o, now) {
  var days = daysBetween(now, o.start)
  var minutes = Math.round((o.start - now) / MINUTE)
  if (days > 1) return "in " + days + " days"
  if (o.item.allDay || minutes >= 720) return days > 0 ? "tomorrow" : "today"
  if (minutes >= 120) return "in " + Math.round(minutes / 60) + " hours"
  return minutes > 1 ? "in " + minutes + " minutes" : minutes >= -1 ? "now" : ""
}

// ---- repeat and reminder choices, as the window offers them

var REPEATS = [
  { value: "none", label: "Never" },
  { value: "daily", label: "Every day" },
  { value: "weekdays", label: "Every weekday" },
  { value: "weekly", label: "Every week" },
  { value: "biweekly", label: "Every 2 weeks" },
  { value: "monthly", label: "Every month" },
  { value: "yearly", label: "Every year" }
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
  var own = { byday: [{ n: 0, day: new Date(start).getDay() }] }
  if (rule.freq === "WEEKLY" && !rule.byday.length) rule = Object.assign({}, rule, own)
  for (var i = 1; i < REPEATS.length; i++)
    if (sameRule(parseRrule(repeatRule(REPEATS[i].value, start)), rule)) return REPEATS[i].value
  return "custom"
}

function sameRule(a, b) {
  var days = function (r) {
    return [r.byday.map(function (x) { return x.n + ":" + x.day }).sort(), r.bymonthday, r.bymonth, r.bysetpos].join(";")
  }
  return a.freq === b.freq && a.interval === b.interval && days(a) === days(b)
}

var TIMED_REMINDERS = [
  { value: "none", label: "None" },
  { value: "0", label: "At the start" },
  { value: "-300000", label: "5 minutes before" },
  { value: "-600000", label: "10 minutes before" },
  { value: "-900000", label: "15 minutes before" },
  { value: "-1800000", label: "30 minutes before" },
  { value: "-3600000", label: "1 hour before" },
  { value: "-86400000", label: "1 day before" }
]

var ALL_DAY_REMINDERS = [
  { value: "none", label: "None" },
  { value: "32400000" }, // 9:00 on the day
  { value: "-54000000" } // 9:00 the day before
]

// A new timed event's; a new all-day one has none.
var DEFAULT_REMINDER = -10 * MINUTE

function reminderValue(offset) {
  return offset === null || offset === undefined ? "none" : String(offset)
}

function reminderOffset(value) {
  return value === "none" || value === "" || value === undefined ? null : parseInt(value, 10)
}

// "2 hours before", "10 minutes after".
function beforeOrAfter(offset) {
  var minutes = Math.round(Math.abs(offset) / MINUTE)
  var unit = minutes > 0 && minutes % 1440 === 0 ? 1440 : minutes > 0 && minutes % 60 === 0 ? 60 : 1
  var count = minutes / unit
  return count + { 1: " minute", 60: " hour", 1440: " day" }[unit] + (count === 1 ? "" : "s") + (offset < 0 ? " before" : " after")
}

// "The day before, 9:00", "2 days before, 18:30": <offset> from an all-day
// event's midnight.
function dayAndTime(offset, clock) {
  var days = Math.floor(offset / DAY)
  var day = days === 0 ? "On the day" : days === -1 ? "The day before" : beforeOrAfter(days * DAY)
  return day + ", " + clock(new Date(2000, 0, 1, 0, Math.round((offset - days * DAY) / MINUTE)))
}

// The reminder's choice, with one the window did not make added as itself.
// <clock> writes a time of day as the bar's clock does.
function reminderOptions(allDay, offset, clock) {
  var options = (allDay ? ALL_DAY_REMINDERS : TIMED_REMINDERS).slice()
  var value = reminderValue(offset)
  if (!options.some(function (o) { return o.value === value })) options.push({ value: value })
  return options.map(function (o) {
    return { value: o.value, label: o.label || (allDay ? dayAndTime(Number(o.value), clock) : beforeOrAfter(Number(o.value))) }
  })
}

// ---- editing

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
  // An all-day end is the midnight nearest: one of days the clocks change on,
  // moved with its start, is an hour off it.
  end = allDay ? Math.max(dayStart(end + 12 * HOUR), addDays(dayStart(start), 1)) : Math.max(end, start)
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

// A new item of the calendar's, a VEVENT or a VTODO.
function newItem(root, name, now) {
  var c = { name: name, props: [], components: [] }
  Ical.setProp(c, "UID", Math.floor(now).toString(36) + "-" + Math.floor(Math.random() * 2147483647).toString(36) + "@nova")
  Ical.setProp(c, "CREATED", Ical.formatUtc(now))
  Ical.setProp(c, "DTSTAMP", Ical.formatUtc(now))
  Ical.setProp(c, "LAST-MODIFIED", Ical.formatUtc(now))
  Ical.setProp(c, "SEQUENCE", "0")
  calendarOf(root).components.push(c)
  return c
}

// <fields>: { title, notes, location, start, end, allDay, repeat, reminder }.
// Returns the new event's uid.
function addEvent(root, fields, now, zone) {
  var c = newItem(root, "VEVENT", now)
  setTimes(c, fields.start, fields.end, !!fields.allDay, zone)
  setText(c, "SUMMARY", fields.title || "New event")
  setText(c, "DESCRIPTION", fields.notes)
  setText(c, "LOCATION", fields.location)
  var rule = repeatRule(fields.repeat, fields.start)
  if (rule) Ical.setProp(c, "RRULE", rule)
  setReminder(c, fields.reminder)
  return Ical.text(c, "UID")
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
  if (fields.title !== undefined) setText(c, "SUMMARY", fields.title || "New event")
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
  var c = newItem(root, "VTODO", now)
  Ical.setProp(c, "STATUS", "NEEDS-ACTION")
  setText(c, "SUMMARY", fields.title || "New task")
  setText(c, "DESCRIPTION", fields.notes)
  if (fields.due !== null && fields.due !== undefined) Ical.setTime(c, "DUE", fields.due, !fields.dueTime, zone)
  return Ical.text(c, "UID")
}

// A repeating task done goes to its next time, today or later, as the other
// programs that share it expect; whether there is one.
function doneOnce(c, now, zone, zones) {
  var due = Ical.parseTime(Ical.prop(c, "DUE") || Ical.prop(c, "DTSTART"), zones)
  var rrule = Ical.prop(c, "RRULE")
  if (!due || !rrule) return false
  var series = { start: due.time, end: due.time, zone: due.zone, rrule: parseRrule(rrule.value), rdates: [], exdates: timesOf(Ical.props(c, "EXDATE"), zones) }
  var left = expand(series, due.time + 1, addDays(Math.max(due.time, now), 3000))
  var skipped = left.filter(function (t) { return t < dayStart(now) }).length
  if (skipped >= left.length) return false
  var next = left[skipped]
  var start = Ical.parseTime(Ical.prop(c, "DTSTART"), zones)
  if (start) Ical.setTime(c, "DTSTART", shiftWall(start.time, daysBetween(due.time, next), 0), start.allDay, zone)
  Ical.setTime(c, "DUE", next, due.allDay, zone)
  if (series.rrule.count) Ical.setProp(c, "RRULE", rrule.value.replace(/COUNT=\d+/i, "COUNT=" + (series.rrule.count - skipped - 1)), rrule.params)
  return true
}

function updateTask(root, uid, fields, now, zone) {
  var c = masterOf(root, uid)
  if (!c) return false
  if (fields.title !== undefined) setText(c, "SUMMARY", fields.title || "New task")
  if (fields.notes !== undefined) setText(c, "DESCRIPTION", fields.notes)
  if (fields.due !== undefined) {
    Ical.removeProp(c, "DTSTART")
    if (fields.due === null) Ical.removeProp(c, "DUE")
    else Ical.setTime(c, "DUE", fields.due, !fields.dueTime, zone)
  }
  var zones = zonesOf(root)
  if (fields.done !== undefined && fields.done !== itemOf(c, zones).done) {
    if (fields.done && doneOnce(c, now, zone, zones)) {
      Ical.setProp(c, "STATUS", "NEEDS-ACTION")
      Ical.removeProp(c, "PERCENT-COMPLETE")
    } else if (fields.done) {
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
