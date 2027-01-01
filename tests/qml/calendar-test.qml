import QtQuick
import Quickshell
import "Commons/ClockFormat.js" as ClockFormat
import "plugins/calendar/Ical.js" as Ical
import "plugins/calendar/Model.js" as Model

// The calendar's file, its repeats, its layout, its reminders and its edits.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function local(y, m, d, h, min) {
    return new Date(y, m - 1, d, h || 0, min || 0).getTime()
  }

  function starts(occs) {
    return occs.map(function (o) { return Model.dayKey(o.start) + (o.item.allDay ? "" : " " + Model.pad2(new Date(o.start).getHours()) + ":" + Model.pad2(new Date(o.start).getMinutes())) }).join(", ")
  }

  function file(body) {
    return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\n" + body + "END:VCALENDAR\r\n"
  }

  function event(uid, lines) {
    return "BEGIN:VEVENT\r\nUID:" + uid + "\r\n" + lines.join("\r\n") + "\r\nEND:VEVENT\r\n"
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    // ---- the file
    var long = "SUMMARY:" + "Réunion très importante, ".repeat(6)
    var text = file(event("a@x", ["DTSTART:20261029T090000", "X-ODD;X-P=\"a:b\":kept", "ATTENDEE;CN=Ann;ROLE=CHAIR:mailto:ann@example.org", long]))
    var root = Ical.parse(text)
    var again = Ical.serialize(root)
    check(Ical.serialize(Ical.parse(again)) === again, "written, read and written again, the file is the same")
    check(again.indexOf("X-ODD;X-P=\"a:b\":kept") >= 0 && again.indexOf("ATTENDEE;CN=Ann;ROLE=CHAIR:mailto:ann@example.org") >= 0, "what the calendar does not know is kept as it was")
    check(again.split("\r\n").every(function (l) { return encodeURIComponent(l).replace(/%[0-9A-F]{2}/g, "x").length <= 75 }), "lines are folded at 75 bytes")
    check(Model.items(Ical.parse(again))[0].title === long.slice(8), "a folded line reads back whole, accents and all")
    check(Ical.unescapeText(Ical.escapeText("a, b; c\\d\nnext")) === "a, b; c\\d\nnext" && Ical.escapeText("a,b") === "a\\,b", "text is escaped and unescaped")
    var utc = Ical.parseTime({ value: "20261029T080000Z", params: {} })
    var day = Ical.parseTime({ value: "20261029", params: { VALUE: "DATE" } })
    var zoned = Ical.parseTime({ value: "20261029T090000", params: { TZID: "Europe/Rome" } })
    check(utc.time === Date.UTC(2026, 9, 29, 8) && day.allDay && day.time === local(2026, 10, 29) && zoned.time === local(2026, 10, 29, 9), "UTC, a day and a zoned time")
    check(Ical.parseDuration("-PT10M") === -600000 && Ical.parseDuration("P1DT2H") === 93600000 && Ical.parseDuration("P1W") === 604800000 && Ical.parseDuration("PT") === null, "durations")
    check(Ical.formatDuration(-600000) === "-PT10M" && Ical.formatDuration(32400000) === "PT9H" && Ical.formatDuration(0) === "PT0S", "durations written")
    check(Model.items(Model.parse("")).length === 0 && Model.items(Model.parse("not a calendar")).length === 0, "an empty or broken file has no items")
    check(Model.isCalendar(text) && !Model.isCalendar("not a calendar") && !Model.isCalendar("<html>BEGIN</html>"), "a file that holds no calendar is told from one that does")

    // ---- items
    var list = Model.items(Ical.parse(file(
      event("t", ["DTSTART;TZID=Europe/Rome:20261029T090000", "DTEND;TZID=Europe/Rome:20261029T103000", "SUMMARY:Standup", "BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-PT15M", "END:VALARM"]) +
      event("d", ["DTSTART;VALUE=DATE:20261030", "SUMMARY:Holiday"]) +
      event("p", ["DTSTART:20261029T120000", "DURATION:PT45M"]) +
      "BEGIN:VTODO\r\nUID:k\r\nSUMMARY:Pay rent\r\nDUE;VALUE=DATE:20261031\r\nSTATUS:NEEDS-ACTION\r\nEND:VTODO\r\n" +
      "BEGIN:VTODO\r\nUID:u\r\nSUMMARY:Someday\r\nCOMPLETED:20261001T000000Z\r\nEND:VTODO\r\n")))
    var byUid = {}
    list.forEach(function (i) { byUid[i.uid] = i })
    check(byUid.t.start === local(2026, 10, 29, 9) && byUid.t.end === local(2026, 10, 29, 10, 30) && byUid.t.reminder === -900000, "a timed event, its end and its reminder")
    check(byUid.d.allDay && byUid.d.end === local(2026, 10, 31), "an all-day event with no end lasts its day")
    check(byUid.p.end - byUid.p.start === 45 * 60000, "an end given as a duration")
    check(byUid.k.kind === "task" && byUid.k.due === local(2026, 10, 31) && !byUid.k.dueTime && !byUid.k.done, "a task with a day")
    check(byUid.u.due === null && byUid.u.done, "a task with no day, done")

    // ---- repeating
    function series(lines, from, to) {
      return starts(Model.occurrences(Model.items(Ical.parse(file(event("s", lines)))), from, to))
    }
    check(series(["DTSTART:20261026T090000", "DTEND:20261026T100000", "RRULE:FREQ=WEEKLY;BYDAY=MO,WE"], local(2026, 10, 26), local(2026, 11, 9)) ===
      "2026-10-26 09:00, 2026-10-28 09:00, 2026-11-02 09:00, 2026-11-04 09:00", "every Monday and Wednesday, at the same time on the clock")
    check(series(["DTSTART:20261026T090000", "RRULE:FREQ=DAILY;COUNT=3"], local(2026, 10, 1), local(2026, 12, 1)) === "2026-10-26 09:00, 2026-10-27 09:00, 2026-10-28 09:00", "a count")
    check(series(["DTSTART:20261026T090000", "RRULE:FREQ=DAILY;UNTIL=20261028T090000"], local(2026, 10, 1), local(2026, 12, 1)) === "2026-10-26 09:00, 2026-10-27 09:00, 2026-10-28 09:00", "an end date, the last time included")
    check(series(["DTSTART:20261026T090000", "RRULE:FREQ=DAILY;COUNT=3", "EXDATE:20261027T090000"], local(2026, 10, 1), local(2026, 12, 1)) === "2026-10-26 09:00, 2026-10-28 09:00", "a time taken out still counts")
    check(series(["DTSTART;VALUE=DATE:20260131", "RRULE:FREQ=MONTHLY"], local(2026, 1, 1), local(2026, 6, 1)) === "2026-01-31, 2026-03-31, 2026-05-31", "the 31st, in the months that have one")
    check(series(["DTSTART;VALUE=DATE:20280229", "RRULE:FREQ=YEARLY"], local(2028, 1, 1), local(2033, 1, 1)) === "2028-02-29, 2032-02-29", "the 29th of February, in leap years")
    check(series(["DTSTART:20261013T180000", "RRULE:FREQ=MONTHLY;BYDAY=2TU"], local(2026, 10, 1), local(2027, 1, 1)) === "2026-10-13 18:00, 2026-11-10 18:00, 2026-12-08 18:00", "the second Tuesday")
    check(series(["DTSTART:20261030T180000", "RRULE:FREQ=MONTHLY;BYDAY=-1FR"], local(2026, 10, 1), local(2027, 1, 1)) === "2026-10-30 18:00, 2026-11-27 18:00, 2026-12-25 18:00", "the last Friday")
    check(series(["DTSTART:20160104T080000", "RRULE:FREQ=DAILY;INTERVAL=2"], local(2026, 10, 26), local(2026, 10, 30)) !== "" &&
      series(["DTSTART:20160104T080000", "RRULE:FREQ=DAILY;INTERVAL=2"], local(2026, 10, 26), local(2026, 10, 30)).split(", ").length === 2, "a series from ten years ago, every other day")
    check(series(["DTSTART;VALUE=DATE:20261126", "RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH"], local(2026, 1, 1), local(2029, 1, 1)) === "2026-11-26, 2027-11-25, 2028-11-23", "the fourth Thursday of November, every year")
    check(series(["DTSTART;VALUE=DATE:20161225", "RRULE:FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25"], local(2026, 12, 1), local(2028, 1, 1)) === "2026-12-25, 2027-12-25", "a day of a month, every year, ten years on")
    check(series(["DTSTART:20261030T090000", "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"], local(2026, 10, 1), local(2027, 1, 1)) === "2026-10-30 09:00, 2026-11-30 09:00, 2026-12-31 09:00", "the last working day of the month")
    check(series(["DTSTART;VALUE=DATE:20261113", "RRULE:FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13"], local(2026, 11, 1), local(2028, 1, 1)) === "2026-11-13, 2027-08-13", "a Friday that is the 13th")
    check(series(["DTSTART;VALUE=DATE:20270131", "RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;COUNT=3"], local(2027, 1, 1), local(2028, 1, 1)) === "2027-01-31, 2027-02-28, 2027-03-31", "the last day of the month, three times")
    check(series(["DTSTART:20261026T090000", "RRULE:FREQ=HOURLY"], local(2026, 10, 1), local(2026, 12, 1)) === "2026-10-26 09:00", "a rule it does not follow shows its first time")
    check(series(["DTSTART:20261025T230000", "DTEND:20261026T010000"], local(2026, 10, 26), local(2026, 10, 27)) === "2026-10-25 23:00", "an event over midnight is on the next day too")

    var moved = Model.occurrences(Model.items(Ical.parse(file(
      event("m", ["DTSTART:20261026T090000", "DTEND:20261026T100000", "RRULE:FREQ=DAILY;COUNT=3", "SUMMARY:Daily"]) +
      event("m", ["RECURRENCE-ID:20261027T090000", "DTSTART:20261027T150000", "DTEND:20261027T160000", "SUMMARY:Moved"])))), local(2026, 10, 1), local(2026, 12, 1))
    check(starts(moved) === "2026-10-26 09:00, 2026-10-27 15:00, 2026-10-28 09:00" && moved[1].item.title === "Moved" && moved[1].instance === local(2026, 10, 27, 9),
      "a time moved on its own takes its place in the series")

    // ---- laying out
    var day = local(2026, 10, 29)
    var boxes = Model.dayLayout(Model.occurrences(Model.items(Ical.parse(file(
      event("1", ["DTSTART:20261029T090000", "DTEND:20261029T110000"]) +
      event("2", ["DTSTART:20261029T100000", "DTEND:20261029T103000"]) +
      event("3", ["DTSTART:20261029T120000", "DTEND:20261029T120500"]) +
      event("4", ["DTSTART:20261028T220000", "DTEND:20261029T020000"])))), day, Model.addDays(day, 1)), day)
    var box = {}
    boxes.forEach(function (b) { box[b.occ.uid] = b })
    check(box["1"].columns === 2 && box["2"].columns === 2 && box["1"].column !== box["2"].column, "two events at once, side by side")
    check(box["3"].columns === 1 && box["3"].bottom - box["3"].top === 15, "alone, full width, and at least a quarter of an hour")
    check(box["4"].top === 0 && box["4"].bottom === 120, "one from the day before, cut at midnight")
    check(Model.monthWeeks(2026, 9, 1)[0][0] === local(2026, 9, 28) && Model.monthWeeks(2026, 9, 0)[0][0] === local(2026, 9, 27), "a month's grid starts on the week's first day")
    check(Model.weekOf(local(2026, 11, 1, 15), 1) === local(2026, 10, 26), "the week a day is in")

    // A row of days as lines: a, b and c over several days, x and y on one.
    function rows(lists, fits) {
      var made = {}
      var occ = function (name) { return made[name] = made[name] || { uid: name } }
      return Model.rowLines(lists.map(function (names) { return names.split("").map(occ) }), fits).map(function (day) {
        return day.lines.map(function (line) { return line === null ? "-" : line.occ.uid + line.span + (line.joined ? "+" : "") }).join(" ") + (day.more ? " …" + day.more : "")
      }).join(" | ")
    }
    check(rows(["a", "ab", "b", "xb"], 3) === "a2 | a1+ b3 | - b2+ | x1 b1+", "an event over several days keeps its line across them, and a free one is taken")
    check(rows(["abxy", "ab", "a"], 3) === "a3 b2 …2 | a2+ b1+ | a1+", "where there are more than fit, the last line says how many more")
    check(rows(["abc", "abcx", "c"], 3) === "a2 b2 c1 | a1+ b1+ …2 | - - c1", "an event whose line the next day has no room for is whole again after it")

    var london = Model.occurrences(Model.items(Ical.parse(file(
      "BEGIN:VTIMEZONE\r\nTZID:Europe/London\r\nBEGIN:STANDARD\r\nDTSTART:19701025T020000\r\nTZOFFSETFROM:+0100\r\nTZOFFSETTO:+0000\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n" +
      event("l", ["DTSTART;TZID=Europe/London:20261029T090000", "DTEND;TZID=Europe/London:20261029T100000"]) +
      event("r", ["DTSTART;TZID=Europe/Rome:20261029T090000", "DTEND;TZID=Europe/Rome:20261029T100000"])))), day, Model.addDays(day, 1))
    var there = Model.elsewhere(london.filter(function (o) { return o.uid === "l" })[0])
    check(there && there.place === "London" && there.start === local(2026, 10, 29, 9) && there.end === local(2026, 10, 29, 10)
      && Model.elsewhere(london.filter(function (o) { return o.uid === "r" })[0]) === null, "an event of another zone says its time there, one of this zone nothing")

    // ---- searching, at noon on Thursday
    var found = Model.search(Model.items(Ical.parse(file(
      event("s", ["DTSTART:20261026T090000", "DTEND:20261026T091500", "RRULE:FREQ=DAILY;COUNT=10", "SUMMARY:Plan the day"]) +
      event("o", ["DTSTART:20261029T080000", "DTEND:20261029T083000", "SUMMARY:Plan, over"]) +
      event("n", ["DTSTART:20261029T113000", "DTEND:20261029T123000", "SUMMARY:Plan, now"]) +
      "BEGIN:VTODO\r\nUID:l\r\nSUMMARY:Plan, late\r\nDUE;VALUE=DATE:20261012\r\nEND:VTODO\r\n" +
      "BEGIN:VTODO\r\nUID:k\r\nSUMMARY:Plan, to do\r\nDUE:20261029T100000\r\nEND:VTODO\r\n"))), "plan", local(2026, 10, 29, 12))
    check(found.map(function (o) { return o.uid }).join("") === "knslo" && starts(found.slice(2, 3)) === "2026-10-30 09:00",
      "a search gives what is still to come first, a series by its next time, then what is overdue, then what is over")

    // ---- reminders
    var reminded = Model.items(Ical.parse(file(
      event("r", ["DTSTART:20261029T090000", "DTEND:20261029T100000", "SUMMARY:Call", "BEGIN:VALARM", "TRIGGER:-PT10M", "END:VALARM"]) +
      event("a", ["DTSTART;VALUE=DATE:20261030", "SUMMARY:Trip", "BEGIN:VALARM", "TRIGGER:-PT15H", "END:VALARM"]) +
      "BEGIN:VTODO\r\nUID:k\r\nSUMMARY:Pick up\r\nDUE:20261029T170000\r\nEND:VTODO\r\n" +
      "BEGIN:VTODO\r\nUID:x\r\nSUMMARY:Done\r\nDUE:20261029T170000\r\nSTATUS:COMPLETED\r\nEND:VTODO\r\n")))
    var due = Model.alarms(reminded, local(2026, 10, 29), local(2026, 10, 30))
    check(due.map(function (a) { return a.occ.uid + "@" + Model.minutesInDay(a.time) }).join(" ") === "r@530 a@540 k@1020", "an event's ten minutes before, a task's at its time, an all-day one's the day before at 9:00")
    check(Model.alarms(reminded, local(2026, 10, 29, 8, 50), local(2026, 10, 29, 8, 59)).length === 0, "a reminder at the very start of the window was said before it")
    check(Model.stillDue(due[0], local(2026, 10, 29, 9, 30)) && !Model.stillDue(due[0], local(2026, 10, 29, 11)), "after a shutdown, said only while the event is on")

    var far = function (start, allDay) { return Model.countdown({ start: start, item: { allDay: allDay } }, local(2026, 10, 29, 9)) }
    check(far(local(2026, 11, 5), true) === "in 7 days" && far(local(2026, 10, 30), true) === "tomorrow" && far(local(2026, 10, 29), true) === "today"
      && far(local(2026, 10, 30, 9)) === "tomorrow" && far(local(2026, 10, 29, 12)) === "in 3 hours" && far(local(2026, 10, 29, 9, 10)) === "in 10 minutes"
      && far(local(2026, 10, 29, 9)) === "now" && far(local(2026, 10, 29, 8)) === "", "a reminder says how far off the event is, a week before as well")

    // ---- choices
    check(Model.repeatPreset(Model.parseRrule("FREQ=WEEKLY;BYDAY=TH"), local(2026, 10, 29)) === "weekly" && Model.repeatPreset(Model.parseRrule("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"), local(2026, 10, 29)) === "weekdays"
      && Model.repeatPreset(Model.parseRrule("FREQ=WEEKLY;WKST=SU"), local(2026, 10, 29)) === "weekly", "a rule as the choice it is, its day named or not")
    check(Model.repeatPreset(Model.parseRrule("FREQ=DAILY;COUNT=5"), 0) === "custom" && Model.repeatPreset(null, 0) === "none", "a rule the window did not make is custom")
    check(Model.reminderOptions(false, -7200000).some(function (o) { return o.label === "2 hours before" }), "a reminder the window did not make is offered as itself")
    var written = function (time) { return ClockFormat.timeOf(time, false) }
    check(Model.reminderOptions(true, -2 * 86400000 + 66600000, written).map(function (o) { return o.label }).join("; ")
      === "None; On the day, 9:00 AM; The day before, 9:00 AM; 2 days before, 6:30 PM", "an all-day event's are told by the bar clock's hours")

    check(Model.parseClock("9") === 540 && Model.parseClock("930") === 570 && Model.parseClock("09.30") === 570 && Model.parseClock("21:30") === 1290, "times typed in")
    check(Model.parseClock("9:30 pm") === 1290 && Model.parseClock("12am") === 0 && isNaN(Model.parseClock("25:00")) && isNaN(Model.parseClock("13pm")), "with am and pm, and not past the day")
    check(Model.parseDate("2026-10-29") === local(2026, 10, 29) && Model.parseDate("29/10/2026") === local(2026, 10, 29) && isNaN(Model.parseDate("31/02/2026")), "days typed in, the day first")
    check(Model.parseDate("10/29/2026", Qt.locale("en_US")) === local(2026, 10, 29) && Model.parseDate("29.10.2026", Qt.locale("en_US")) === local(2026, 10, 29), "or the month, where the region writes it so")

    // ---- editing
    var now = local(2026, 10, 28, 12)
    var edit = Model.parse("")
    var uid = Model.addEvent(edit, { title: "Lunch, then a walk", start: local(2026, 10, 29, 12), end: local(2026, 10, 29, 13), reminder: -600000, repeat: "none" }, now, "Europe/Rome")
    var written = Model.serialize(edit)
    check(written.indexOf("DTSTART;TZID=Europe/Rome:20261029T120000") >= 0 && written.indexOf("SUMMARY:Lunch\\, then a walk") >= 0 && written.indexOf("TRIGGER:-PT10M") >= 0, "a new event, in the system's zone, escaped, with its reminder")
    check(written.indexOf("PRODID:-//Nova//Calendar//EN") >= 0 && /UID:[0-9a-z]+-[0-9a-z]+@nova/.test(written), "a new file is Nova's, a new event has a uid of its own")
    Model.updateEvent(edit, uid, local(2026, 10, 29, 12), { start: local(2026, 10, 30, 14), end: local(2026, 10, 30, 15, 30) }, "all", now, "Europe/Rome")
    var after = Model.items(Model.parse(Model.serialize(edit)))[0]
    check(after.start === local(2026, 10, 30, 14) && after.end === local(2026, 10, 30, 15, 30) && after.title === "Lunch, then a walk", "an event dragged to another day and made longer")

    var weekly = Model.parse("")
    var w = Model.addEvent(weekly, { title: "Gym", start: local(2026, 10, 26, 18), end: local(2026, 10, 26, 19), repeat: "weekly" }, now, "")
    Model.updateEvent(weekly, w, local(2026, 11, 2, 18), { start: local(2026, 11, 2, 20), end: local(2026, 11, 2, 21) }, "this", now, "")
    var occ = Model.occurrences(Model.items(weekly), local(2026, 10, 26), local(2026, 11, 17))
    check(starts(occ) === "2026-10-26 18:00, 2026-11-02 20:00, 2026-11-09 18:00, 2026-11-16 18:00", "one time of a series moved on its own")
    Model.updateEvent(weekly, w, local(2026, 11, 9, 18), { start: local(2026, 11, 10, 19), end: local(2026, 11, 10, 20) }, "all", now, "")
    occ = Model.occurrences(Model.items(weekly), local(2026, 10, 26), local(2026, 11, 18))
    check(starts(occ) === "2026-10-27 19:00, 2026-11-03 21:00, 2026-11-10 19:00, 2026-11-17 19:00", "the whole series moved a day and an hour on, its weekday with it, and the time moved on its own as far")
    Model.deleteEvent(weekly, w, local(2026, 11, 3, 19), "this", now, "")
    occ = Model.occurrences(Model.items(weekly), local(2026, 10, 26), local(2026, 11, 18))
    check(starts(occ) === "2026-10-27 19:00, 2026-11-10 19:00, 2026-11-17 19:00", "one time of a series deleted")
    Model.updateEvent(weekly, w, local(2026, 10, 27, 19), { title: "Run" }, "this", now, "")
    Model.updateEvent(weekly, w, local(2026, 10, 27, 19), { repeat: "none" }, "all", now, "")
    check(Model.items(weekly).length === 1 && Model.serialize(weekly).indexOf("EXDATE") < 0, "a series made to happen once keeps no times of its own")
    Model.deleteEvent(weekly, w, local(2026, 10, 27, 19), "this", now, "")
    check(Model.items(weekly).length === 0, "an event that does not repeat is deleted whole")

    var tasks = Model.parse("")
    var t = Model.addTask(tasks, { title: "Call the bank", due: local(2026, 10, 29, 15), dueTime: true }, now, "")
    Model.moveTask(tasks, t, local(2026, 10, 31), now, "")
    var task = Model.items(tasks)[0]
    check(task.due === local(2026, 10, 31, 15) && task.dueTime, "a task dragged to another day keeps its time")
    Model.updateTask(tasks, t, { done: true }, now, "")
    check(Model.items(tasks)[0].done && Model.serialize(tasks).indexOf("STATUS:COMPLETED") >= 0, "a task ticked off")
    Model.updateTask(tasks, t, { done: false }, now, "")
    Model.moveTask(tasks, t, null, now, "")
    check(!Model.items(tasks)[0].done && Model.items(tasks)[0].due === null && Model.undatedTasks(Model.items(tasks)).length === 1, "untick it, and take its day away")
    Model.deleteTask(tasks, t)
    check(Model.items(tasks).length === 0, "a task deleted")
    var bins = Model.parse(file("BEGIN:VTODO\r\nUID:bins\r\nSUMMARY:Bins out\r\nDUE;VALUE=DATE:20261005\r\nRRULE:FREQ=WEEKLY;COUNT=5\r\nEND:VTODO\r\n"))
    var dues = [local(2026, 10, 5, 20), local(2026, 10, 22), local(2026, 11, 2)].map(function (time) {
      Model.updateTask(bins, "bins", { done: true }, time, "")
      var bin = Model.items(bins)[0]
      return Model.dayKey(bin.due) + (bin.done ? " done" : "")
    })
    check(dues.join(", ") === "2026-10-12, 2026-10-26, 2026-11-02" && Model.serialize(bins).indexOf("COUNT=1") >= 0, "a repeating task done comes back at its next time, those missed left out (" + dues + ")")
    Model.updateTask(bins, "bins", { done: true }, local(2026, 11, 2), "")
    check(Model.items(bins)[0].done, "and after its last time it is done")

    // ---- a series, its zone and its times moved on their own
    function at(occs, uid) {
      return occs.filter(function (o) { return o.uid === uid }).map(function (o) { return o.start })
    }
    var dst = Model.parse("")
    var sat = Model.addEvent(dst, { title: "Club", start: local(2026, 1, 3, 18), end: local(2026, 1, 3, 19), repeat: "weekly" }, now, "Europe/Rome")
    var march = Model.occurrences(Model.items(dst), local(2026, 3, 28), local(2026, 3, 29))[0]
    Model.updateEvent(dst, sat, march.instance, Model.forAll(march, { start: local(2026, 3, 30, 18), end: local(2026, 3, 30, 19) }), "all", now, "Europe/Rome")
    var monday = at(Model.occurrences(Model.items(dst), local(2026, 1, 1), local(2026, 4, 14)), sat)
    check(monday[0] === local(2026, 1, 5, 18) && monday[monday.length - 1] === local(2026, 4, 13, 18) &&
      monday.every(function (t) { return new Date(t).getDay() === 1 && new Date(t).getHours() === 18 }), "a series moved across the change to summer time stays at six")

    var zoned = Model.parse(file(event("z", ["DTSTART;TZID=America/New_York:20261029T090000", "DTEND;TZID=America/New_York:20261029T100000", "SUMMARY:Call"])))
    var call = Model.occurrences(Model.items(zoned), local(2026, 10, 29), local(2026, 10, 30))[0]
    Model.updateEvent(zoned, "z", call.instance, Model.forAll(call, { end: local(2026, 10, 29, 10, 30) }), "all", now, "Europe/Rome")
    var rezoned = Model.serialize(zoned)
    check(rezoned.indexOf("DTSTART;TZID=America/New_York:20261029T090000") >= 0 && rezoned.indexOf("DTEND;TZID=Europe/Rome:20261029T103000") >= 0, "an end changed leaves the start in the zone it was written in")

    var early = Model.items(Ical.parse(file(event("w", ["DTSTART:20261110T090000", "DTEND:20261110T100000", "SUMMARY:Trip", "BEGIN:VALARM", "TRIGGER:-P1W", "END:VALARM"]))))
    check(Model.alarms(early, local(2026, 11, 3, 8), local(2026, 11, 3, 10)).length === 1, "a reminder a week before is said")

    var moved2 = Model.parse("")
    var gym2 = Model.addEvent(moved2, { title: "Gym", start: local(2026, 10, 5, 18), end: local(2026, 10, 5, 19), repeat: "weekly" }, now, "")
    Model.updateEvent(moved2, gym2, local(2026, 10, 12, 18), { start: local(2026, 10, 12, 20), end: local(2026, 10, 12, 21) }, "this", now, "")
    var late = Model.occurrences(Model.items(moved2), local(2026, 10, 12), local(2026, 10, 13))[0]
    Model.updateEvent(moved2, gym2, late.instance, Model.forAll(late, { start: local(2026, 10, 13, 20), end: local(2026, 10, 13, 21), title: "Run" }), "all", now, "")
    var after2 = Model.occurrences(Model.items(moved2), local(2026, 10, 5), local(2026, 10, 21))
    check(starts(after2) === "2026-10-06 18:00, 2026-10-13 20:00, 2026-10-20 18:00" && after2.every(function (o) { return o.item.title === "Run" }),
      "a time moved on its own, moved for all of them, lands where it was dropped, and takes the new title")
    var flip = Model.parse("")
    var gym3 = Model.addEvent(flip, { title: "Gym", start: local(2026, 10, 5, 18), end: local(2026, 10, 5, 19), repeat: "weekly" }, now, "")
    Model.updateEvent(flip, gym3, local(2026, 10, 12, 18), { start: local(2026, 10, 12, 20), end: local(2026, 10, 12, 21) }, "this", now, "")
    var whole = Model.occurrences(Model.items(flip), local(2026, 10, 5), local(2026, 10, 6))[0]
    Model.updateEvent(flip, gym3, whole.instance, Model.forAll(whole, { allDay: true, start: local(2026, 10, 5), end: local(2026, 10, 6) }), "all", now, "")
    var allDays = Model.occurrences(Model.items(flip), local(2026, 10, 5), local(2026, 10, 20))
    check(starts(allDays) === "2026-10-05, 2026-10-12, 2026-10-19" && allDays.every(function (o) { return o.item.allDay }),
      "a series made all-day takes back the times moved on their own")

    // ---- all-day events on the days the clocks change, 23 and 25 hours long
    function on(root, days) {
      return days.map(function (d) { return Model.dayItems(Model.occurrences(Model.items(root), d, Model.addDays(d, 1)), d).length }).join()
    }
    var sundays = Model.parse(file(event("s", ["DTSTART;VALUE=DATE:20270307", "RRULE:FREQ=WEEKLY", "SUMMARY:Market"]) +
      event("b", ["DTSTART;VALUE=DATE:20261025", "DTEND;VALUE=DATE:20261026", "RRULE:FREQ=YEARLY", "SUMMARY:Birthday"])))
    check(on(sundays, [local(2027, 3, 27), local(2027, 3, 28), local(2027, 3, 29)]) === "0,1,0", "an all-day series is on its day alone, the day summer time starts too")
    check(on(sundays, [local(2027, 10, 24), local(2027, 10, 25), local(2027, 10, 26)]) === "1,1,0", "one whose first day had 25 hours is on one day in the years after")
    var trip = Model.parse(file(event("w", ["DTSTART;VALUE=DATE:20260328", "DTEND;VALUE=DATE:20260330", "SUMMARY:Trip"])))
    Model.updateEvent(trip, "w", local(2026, 3, 28), { start: local(2026, 4, 4) }, "all", now, "")
    check(on(trip, [local(2026, 4, 3), local(2026, 4, 4), local(2026, 4, 5), local(2026, 4, 6)]) === "0,1,1,0", "two days moved from that weekend to the next are still two")

    var member = "ATTENDEE;MEMBER=\"mailto:a@x.org\",\"mailto:b@x.org\";X-P=a,b:mailto:c@x.org"
    check(Ical.serialize(Ical.parse(file(event("m", ["DTSTART:20261029T090000", member])))).indexOf(member) >= 0, "a parameter that is a list is written back as it was")

    console.log("DONE")
    Qt.quit()
  }
}
