// zone: America/New_York
// stub: bin/nova-calendar-sync nova-calendar-sync
// stub: bin/timedatectl timedatectl
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/calendar" as Calendar
import "plugins/calendar/Model.js" as Model

// A computer from Rome, now in New York. What was written at home names its
// zone and does not define it, as this calendar writes a file: it is at its
// hour in Rome, its repeats too, and not at the same hour of New York's; with
// its title changed it still is. The system is asked for the zone once, and for the one the
// computer leaves as it goes home.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string file: home + "/.local/share/nova/calendar/calendar.ics"
  property var calendars: null
  property Item stage: Item {}

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter { id: waiter; seconds: 5 }

  Component {
    id: reader
    FileView { blockLoading: true; printErrors: false }
  }
  function textOf(path) {
    var view = reader.createObject(test.stage, { path: path })
    var text = String(view.text() || "")
    view.destroy()
    return text
  }
  function asked() {
    return textOf(home + "/stub-calls").split("\n").filter(line => line.indexOf("nova-calendar-sync zones") === 0)
  }

  function zone(id, standard, summer, start, end) {
    return ["BEGIN:VTIMEZONE", "TZID:" + id,
      "BEGIN:DAYLIGHT", "TZOFFSETFROM:" + standard, "TZOFFSETTO:" + summer, start, "END:DAYLIGHT",
      "BEGIN:STANDARD", "TZOFFSETFROM:" + summer, "TZOFFSETTO:" + standard, end, "END:STANDARD", "END:VTIMEZONE"].join("\n") + "\n"
  }

  function event(uid, lines) {
    return ["BEGIN:VEVENT", "UID:" + uid, "SUMMARY:" + uid].concat(lines, ["END:VEVENT"]).join("\r\n") + "\r\n"
  }

  Process {
    id: seed
    command: ["sh", "-c", 'mkdir -p "$1/zones" "$1/.local/share/nova/calendar" && echo America/New_York >"$1/zone" && printf "%s" "$2" >"$1/zones/Rome" && printf "%s" "$3" >"$1/zones/New_York" && printf "%s" "$4" >"$1/.local/share/nova/calendar/calendar.ics"', "sh", test.home,
      test.zone("Europe/Rome", "+0100", "+0200", "DTSTART:19700329T020000\nRRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU", "DTSTART:19701025T030000\nRRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU"),
      test.zone("America/New_York", "-0500", "-0400", "DTSTART:20070311T020000\nRRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU", "DTSTART:20071104T020000\nRRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU"),
      "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Nova//Calendar//EN\r\n"
        + test.event("call", ["DTSTART;TZID=Europe/Rome:20270310T100000", "DTEND;TZID=Europe/Rome:20270310T110000", "RRULE:FREQ=WEEKLY;COUNT=4"])
        + test.event("lunch", ["DTSTART;TZID=America/New_York:20270310T120000", "DTEND;TZID=America/New_York:20270310T130000"])
        + test.event("odd", ["DTSTART;TZID=Nowhere/Land:20270310T150000"])
        + "END:VCALENDAR\r\n"]
    onExited: {
      test.calendars = made.createObject(test.stage, {})
      waiter.when(() => test.calendars.local.loaded && test.calendars.zones["Europe/Rome"] !== undefined, "the zone the file only names is asked for", test.away)
    }
  }

  Component {
    id: made
    Calendar.Calendars {}
  }

  function starts(title) {
    return Model.occurrences(calendars.items.filter(i => i.title === title), Date.UTC(2027, 2, 1), Date.UTC(2027, 3, 10))
      .map(o => new Date(o.start).toISOString().slice(0, 16)).join(" ")
  }

  function away() {
    check(starts("call") === "2027-03-10T09:00 2027-03-17T09:00 2027-03-24T09:00 2027-03-31T08:00", "ten o'clock in Rome is that in New York too, through both changes of the clocks")
    check(starts("lunch") === "2027-03-10T17:00", "what is New York's is on its clock")
    check(starts("odd") === "2027-03-10T20:00", "a zone nobody knows is read on this computer's")
    check(asked().join() === "nova-calendar-sync zones Europe/Rome Nowhere/Land", "asked for once, all together")

    calendars.updateEvent("call", Date.UTC(2027, 2, 10, 9), { title: "Long call" }, "all", "local")
    waiter.when(() => test.textOf(test.file).indexOf("SUMMARY:Long call") >= 0, "a change is written", leave)
  }

  Process {
    id: trip
    command: ["sh", "-c", 'echo Europe/Rome >"$1/zone" && mkdir -p "$XDG_RUNTIME_DIR/nova" && echo "zone 1 1" >"$XDG_RUNTIME_DIR/nova/new" && mv "$XDG_RUNTIME_DIR/nova/new" "$XDG_RUNTIME_DIR/nova/clock"', "sh", test.home]
  }

  function leave() {
    check(textOf(file).indexOf("DTSTART;TZID=Europe/Rome:20270310T100000") >= 0 && starts("Long call").indexOf("2027-03-10T09:00 ") === 0, "a change to its title leaves it on Rome's clock")
    trip.running = true
    waiter.when(() => test.calendars.zone === "Europe/Rome" && test.asked().length === 2, "home again, the zone is read anew", back)
  }

  function back() {
    check(asked()[1] === "nova-calendar-sync zones America/New_York", "and the one left is asked for")
    waiter.when(() => test.calendars.zones["America/New_York"] !== undefined && test.starts("lunch") === "2027-03-10T17:00", "lunch stays at noon in New York", () => {
      check(starts("Long call").indexOf("2027-03-10T09:00 ") === 0, "and the call at ten in Rome")
      console.log("DONE")
      Qt.quit()
    })
  }

  Component.onCompleted: Qt.callLater(() => { seed.running = true })
}
