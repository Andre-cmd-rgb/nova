import QtQuick
import Quickshell
import "plugins/calendar/Ical.js" as Ical
import "plugins/calendar/Model.js" as Model

// A calendar from anywhere on the internet, and one with ten thousand events:
// neither may hold up the desktop, which reads it in its own process.
ShellRoot {
  id: root

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function local(y, m, d, h, min) {
    return new Date(y, m - 1, d, h || 0, min || 0).getTime()
  }

  function file(body) {
    return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\n" + body + "END:VCALENDAR\r\n"
  }

  function event(uid, lines) {
    return "BEGIN:VEVENT\r\nUID:" + uid + "\r\n" + lines.join("\r\n") + "\r\nEND:VEVENT\r\n"
  }

  // What <make> gives, having taken no longer than <most> milliseconds.
  function within(most, what, make) {
    var from = Date.now()
    var made = make()
    var took = Date.now() - from
    check(took <= most, what + ": " + took + " ms, " + most + " at most")
    return made
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    var from = local(2027, 3, 1), to = local(2027, 4, 1)
    function shown(lines, what) {
      var items = Model.items(Model.parse(file(event("x", lines))))
      return within(200, what, function () {
        var occs = Model.occurrences(items, from, to)
        Model.busyDays(occs, from, to)
        Model.alarms(items, from, from + 3600000)
        return occs
      })
    }

    // ---- rules made to be slow
    shown(["DTSTART:01000101T000000Z", "RRULE:FREQ=DAILY;COUNT=999999999"], "a count of a thousand million from the year 100")
    shown(["DTSTART:01000101T000000Z", "RRULE:FREQ=DAILY;COUNT=700000"], "a count that ends in our time, from the year 100")
    shown(["DTSTART:01000101T000000", "DTEND:99991231T000000", "RRULE:FREQ=DAILY"], "ten thousand years long, every day")
    shown(["DTSTART:01000101T000000", "DTEND:99991231T000000"], "ten thousand years long, once")
    shown(["DTSTART:20270301T090000", "DURATION:P99999999999999999999D", "RRULE:FREQ=DAILY"], "a duration past the end of time")
    shown(["DTSTART:20270301T090000", "RRULE:FREQ=MONTHLY;BYMONTHDAY=" + "31,".repeat(200000) + "31"], "a rule of six hundred thousand letters")
    shown(["DTSTART:20270301T090000", "RRULE:FREQ=MONTHLY;BYMONTHDAY=31;BYMONTH=2"], "a rule whose day never comes")
    shown(["DTSTART:20270301T090000", "BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-P999999W", "END:VALARM", "RRULE:FREQ=DAILY"], "a reminder twenty thousand years before")

    // ---- what a count and a length mean is as it was
    function days(lines, a, b) {
      return Model.occurrences(Model.items(Model.parse(file(event("x", lines)))), a, b).map(function (o) { return Model.dayKey(o.start) }).join(" ")
    }
    check(days(["DTSTART:20270301T090000", "RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=5"], from, to) === "2027-03-01 2027-03-03 2027-03-08 2027-03-10 2027-03-15", "a count ends the series at its last time")
    check(days(["DTSTART:20220301T090000", "RRULE:FREQ=DAILY;COUNT=1830"], from, to) === "2027-03-01 2027-03-02 2027-03-03 2027-03-04", "five years on too")
    check(days(["DTSTART:20270301T090000", "RRULE:FREQ=DAILY;COUNT=1"], from, to) === "2027-03-01", "a count of one is one")
    check(days(["DTSTART:20270228T220000", "DTEND:20270302T100000", "RRULE:FREQ=MONTHLY;COUNT=3"], local(2027, 3, 2), local(2027, 3, 3)) === "2027-02-28", "an event of days is there on its last")
    check(days(["DTSTART:20261215T090000", "DTEND:20270310T100000", "RRULE:FREQ=YEARLY"], from, local(2027, 3, 2)) === "2026-12-15", "and one of months")

    // ---- lines
    var odd = Ical.parseLine("X-A;P=\"a:b;c\";Q=1:x:\"y\"")
    check(odd.params.P === "a:b;c" && odd.params.Q === "1" && odd.value === "x:\"y\"" && odd.raw === "X-A;P=\"a:b;c\";Q=1", "a colon in quotes is the parameter's")
    check(Ical.parseLine("SUMMARY:say \"a;b:c\"").value === "say \"a;b:c\"" && Ical.parseLine("SUMMARY;LANGUAGE=it:\"a\"").value === "\"a\"", "quotes in a title are the title's")
    check(Ical.parseLine("no colon") === null && Ical.parseLine("A;B=\"c:d") === null && Ical.parseLine("X;Y=\"no colon\"") === null, "a line with no colon of its own is none")
    check(Ical.fold("x".repeat(75)) === "x".repeat(75) && Ical.fold("x".repeat(76)) === "x".repeat(75) + "\r\n x"
      && Ical.fold("x".repeat(75 + 74 + 1)) === "x".repeat(75) + "\r\n " + "x".repeat(74) + "\r\n x", "75 letters are one line, 76 two, and 150 three")

    // ---- markup and line breaks in a title
    var title = Model.items(Model.parse(file(event("x", ["DTSTART:20270301T090000", "SUMMARY:<b>a</b>\\nEND:VEVENT"]))))
    check(title.length === 1 && title[0].title.indexOf("<b>a</b>") === 0, "a title's markup and line breaks are only letters")

    // ---- ten thousand events, three hundred of them repeated
    var body = []
    for (var i = 0; i < 10000; i++) {
      var day = new Date(2024, 0, 1 + i % 1500, 8 + i % 10)
      body.push(event("e" + i + "@test", [
        "DTSTAMP:20260101T000000Z",
        "DTSTART;TZID=Europe/Rome:" + Ical.formatLocal(day.getTime()),
        "DTEND;TZID=Europe/Rome:" + Ical.formatLocal(day.getTime() + 3600000),
        "SUMMARY:Meeting number " + i,
        "LOCATION:Room " + i % 40,
        Ical.fold("DESCRIPTION:Bring the papers of last time\\, and the two that were missing then. Nothing else is needed.")
      ].concat(i % 33 === 0 ? ["RRULE:FREQ=WEEKLY;COUNT=" + (i % 2 ? 100 : 400)] : []).concat(i % 3 === 0 ? ["BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-PT15M", "END:VALARM"] : [])))
    }
    var text = file(body.join(""))
    console.log("     " + Math.round(text.length / 1024) + " KB")
    var tree = within(1500, "ten thousand events read", function () { return Model.parse(text) })
    var items = within(1000, "their items", function () { return Model.items(tree) })
    check(items.length === 10000, "all of them")
    var month = within(300, "their month", function () { return Model.occurrences(items, from, to) })
    check(month.length > 200, month.length + " events in it")
    within(300, "its days with something", function () { return Model.busyDays(month, from, to) })
    within(300, "their reminders of an hour", function () { return Model.alarms(items, from, from + 3600000) })
    within(500, "a search of them", function () { return Model.search(items, "number 77", from) })
    check(within(1000, "written again", function () { return Model.serialize(tree) }) === text, "as they were")

    console.log("DONE")
    Qt.quit()
  }
}
