// stub: bin/nova-time nova-time
import QtQuick
import Quickshell
import Quickshell.Io
import "Commons/ClockFormat.js" as ClockFormat
import "plugins/panels/clock/Model.js" as Clock
import "plugins/file-picker/FilePickerModel.js" as Files
import "plugins/settings"

// The clock's hours and date, as Settings → Date & Time sets them: the bar
// clock's format (ClockFormat.js) on 24 or 12 hours, with or without the
// date, the hours kept for a format without any, and the bar clock's label
// (its Model.label) in what the page's switch wrote. The right click's walk
// keeps to the hours; the calendar, Night Light's and Do Not Disturb's
// hours, Battery's and Screen Time's charts and the file picker take theirs
// from the same clock. clock-panel-test has the widget itself follow it.
ShellRoot {
  id: test

  property Item stage: Item {}
  property var sent: []

  // The cases nova-shell-config's reader (nova-clock-time, clock-time.bats)
  // answers too.
  FileView {
    id: hoursCases
    path: Qt.resolvedUrl("lib/clock-hours.json").toString().replace(/^file:\/\//, "")
    blockLoading: true
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function all(item, test) {
    let found = test(item) ? [item] : []
    for (let i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], test))
    return found
  }

  function toggle(view, label) {
    return all(view, item => item.label === label && item.checked !== undefined && typeof item.clicked === "function")[0]
  }

  Component {
    id: page
    DateTimeView {}
  }

  Component {
    id: hoursLine
    HoursLine {}
  }

  Component {
    id: nightLight
    NightLightView {}
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const F = ClockFormat
    check("the hours a format shows: 12 only with h and a mark, as Qt shows h without one on 24",
      ["dddd HH:mm", "h:mm AP", "hh:mm ap", "h:mm", "HH:mm AP", "d MMMM 'W'ww yyyy", "'H' d MMM", ""].map(F.hours), [24, 12, 12, 24, 24, 0, 0, 0])
    check("a format without hours keeps the clock's: 24 unless it is 12",
      [F.twentyFourHour("d MMM"), F.twentyFourHour("d MMM", 12), F.twentyFourHour("d MMM", "12"), F.twentyFourHour("d MMM", 24)], [true, false, false, true])
    check("and a format with hours has its own", [F.twentyFourHour("h:mm AP", 24), F.twentyFourHour("HH:mm", 12)], [false, true])
    check("Nova's format and its 12-hour twin, each the other",
      [F.withTwentyFourHour("dddd HH:mm", false), F.withTwentyFourHour("dddd h:mm AP", true)], ["dddd h:mm AP", "dddd HH:mm"])
    check("the mark goes after the last part of the time, and its space with it, before or after",
      [F.withTwentyFourHour("HH:mm:ss 'on' ddd", false), F.withTwentyFourHour("h:mm:ss AP 'on' ddd", true), F.withTwentyFourHour("hh:mm ap", true),
       F.withTwentyFourHour("AP h:mm", true), F.withTwentyFourHour("h:mm", false)],
      ["h:mm:ss AP 'on' ddd", "HH:mm:ss 'on' ddd", "HH:mm", "HH:mm", "h:mm AP"])
    check("a mark there already is kept, and one with no hours is left", [F.withTwentyFourHour("h:mm a", false), F.withTwentyFourHour("d MMMM 'W'ww yyyy", false)],
      ["h:mm a", "d MMMM 'W'ww yyyy"])
    check("the time alone, on each clock", [F.timePattern(true), F.timePattern(false)], ["HH:mm", "h:mm AP"])
    check("whether seconds show", ["dddd HH:mm", "HH:mm:ss", "h:mm:s AP", "'s' HH:mm", ""].map(F.showsSeconds), [false, true, true, false, false])
    const evening = new Date(2026, 11, 3, 22, 40)
    check("a day is written the way round the region has it, its words in English",
      ["en_US", "en_GB", "it_IT", "sv_SE"].map(name => F.dayOf(evening, "dddd d MMMM yyyy", Qt.locale(name))),
      ["Thursday, December 3, 2026", "Thursday 3 December 2026", "Thursday 3 December 2026", "Thursday 3 December 2026"])
    check("the short ways too", ["ddd d MMM", "d MMM", "d MMMM", "ddd"].map(format => F.dayOf(evening, format, Qt.locale("en_US"))), ["Thu, Dec 3", "Dec 3", "December 3", "Thu"])
    check("whether the date shows", ["dddd HH:mm", "ddd d MMM HH:mm", "yyyy-MM-dd HH:mm", "'d' HH:mm"].map(F.showsDate), [false, true, true, false])
    check("the date shown: after the weekday, else before the time, the weekday short",
      [F.withDate("dddd HH:mm", true), F.withDate("dddd h:mm AP", true), F.withDate("HH:mm", true), F.withDate("ddd d MMM HH:mm", true),
       F.withDate("dddd 'at' HH:mm", true)],
      ["ddd d MMM HH:mm", "ddd d MMM h:mm AP", "d MMM HH:mm", "ddd d MMM HH:mm", "ddd d MMM 'at' HH:mm"])
    check("and taken away: the weekday written out again, the commas before it gone, the time alone where nothing else is",
      [F.withDate("ddd d MMM HH:mm", false), F.withDate("yyyy-MM-dd HH:mm", false), F.withDate("d MMMM 'W'ww yyyy", false), F.withDate("dddd HH:mm", false),
       F.withDate("dddd, d MMMM yyyy 'at' HH:mm", false), F.withDate("d MMMM 'W'ww yyyy", false, 12)],
      ["dddd HH:mm", "HH:mm", "HH:mm", "dddd HH:mm", "dddd 'at' HH:mm", "h:mm AP"])
    const config = { bar: { layout: { left: [{ id: "nova.clock", format: "HH:mm", off: true }],
      right: [{ id: "nova.wifi" }, { id: "nova.clock", format: "d MMMM yyyy", hours: 12 }] } } }
    check("the bar clock's format and hours, read from shell.json: its first entry that is not off, else Nova's",
      [F.formatIn(config), F.twentyFourIn(config), F.formatIn({ bar: { layout: { center: [{ id: "nova.clock" }] } } }), F.formatIn(null), F.twentyFourIn(null)],
      ["d MMMM yyyy", false, "dddd HH:mm", "dddd HH:mm", true])
    // Taken off the bar, the clock keeps its hours: every time of day stays
    // on 12 hours.
    const hidden = { bar: { layout: { center: [{ id: "nova.clock", format: "d MMMM yyyy", hours: 12, off: true }] } } }
    const cases = JSON.parse(hoursCases.text() || "[]")
    check("the hours of each shared case, as nova-shell-config's reader has them",
      cases.filter(c => F.twentyFourIn(c.layout === null ? {} : { bar: { layout: c.layout } }) !== c.twentyFour).map(c => c.case)
        .concat(cases.length >= 15 ? [] : ["only " + cases.length + " cases"]), [])
    check("a clock off the bar keeps its format and hours",
      [F.formatIn(hidden), F.twentyFourIn(hidden), F.twentyFourIn({ bar: { layout: { center: [{ id: "nova.clock", format: "h:mm AP", off: true }] } } })],
      ["d MMMM yyyy", false, false])
    // Given in JS, as the shell's own shellConfig is: createObject's
    // properties would make its lists something else than arrays.
    const lights = nightLight.createObject(stage)
    lights.shell = { shellConfig: hidden, serviceFor: () => null }
    check("and Night Light's hours with it", [lights.twentyFour, all(lights, item => item.times !== undefined && item.twentyFour !== undefined)[0].twentyFour],
      [false, false])

    check("a time of day and an hour alone, on each clock",
      [F.timeOf(evening, true), F.timeOf(evening, false), F.hourOf(22, true), F.hourOf(22, false), F.hourOf(0, false), F.hourOf(7, true)],
      ["22:40", "10:40 PM", "22:00", "10 PM", "12 AM", "07:00"])
    check("a time as a command takes it, whatever the clock",
      [F.written(0), F.written(7 * 60 + 30), F.written(22 * 60), F.minutesOf("7:30"), F.minutesOf("22:00"), F.minutesOf("24:00"), F.minutesOf("x")],
      ["00:00", "07:30", "22:00", 450, 1320, -1, -1])
    check("and as the clock shows it", [F.shownTime("22:00", true), F.shownTime("22:00", false), F.shownTime("soon", false)], ["22:00", "10:00 PM", "soon"])

    // The right click walks the formats on the hours in use, and through one
    // with no hours keeps them (BarWidget.qml: the ring of presetsOn).
    const walk = function (format, kept, steps) {
      let at = format
      let out = []
      for (let i = 0; i < steps; i++) {
        const twentyFour = F.twentyFourHour(at, kept)
        const ring = Clock.formatRing(at, F.withTwentyFourHour("d MMMM 'W'ww yyyy", twentyFour), Clock.presetsOn(twentyFour))
        at = Clock.nextFormat(ring, at)
        kept = F.keptHours(twentyFour)
        out.push([at, F.twentyFourHour(at, kept)])
      }
      return out
    }
    check("on 12 hours the walk keeps to 12 hours, through the date alone",
      walk("dddd h:mm AP", 24, 5), [["h:mm AP", false], ["ddd d MMM h:mm AP", false], ["d MMMM 'W'ww yyyy", false], ["dddd h:mm AP", false], ["h:mm AP", false]])
    check("and on 24 hours to 24, the ISO format among them",
      walk("dddd HH:mm", 24, 5), [["HH:mm", true], ["ddd d MMM HH:mm", true], ["d MMMM 'W'ww yyyy", true], ["yyyy-MM-dd HH:mm", true], ["dddd HH:mm", true]])

    // Night Light's and Do Not Disturb's hours, and the file picker's times.
    const line = hoursLine.createObject(stage, { from: "22:00", to: "07:00", twentyFour: false })
    const options = line.times("22:00")
    check("the hours to pick from show on the clock's hours, and are sent as a command takes them",
      [options.length, options[0], options[44]], [48, { value: "00:00", label: "12:00 AM" }, { value: "22:00", label: "10:00 PM" }])
    line.twentyFour = true
    check("on 24 hours", line.times("22:00")[44].label, "22:00")
    check("and a time set by hand is among them", line.times("22:15").length, 49)
    const now = new Date(2026, 10, 20, 18, 0).getTime()
    check("the file picker's times, on each clock",
      [Files.dateLabel(new Date(2026, 10, 20, 14, 2).getTime(), now), Files.dateLabel(new Date(2026, 10, 20, 14, 2).getTime(), now, false),
       Files.dateLabel(new Date(2026, 10, 19, 9, 10).getTime(), now, false)],
      ["Today 14:02", "Today 2:02 PM", "Yesterday 9:10 AM"])

    // The page's switches (datetime-page-test has the rest of it) write the
    // hours and the format; the bar clock shows them.
    const view = page.createObject(stage)
    view.run = (argv, changes) => test.sent.push({ argv: argv.join(" "), changes: changes })
    const clockIs = clock => { view.sections = { clock: clock, bar: { shown: ["nova.menu", "nova.clock"] } } }
    const clicked = function (label) {
      sent = []
      toggle(view, label).clicked()
      return sent.map(one => one.argv)
    }
    const shown = () => Clock.label(sent.map(one => one.changes["/clock.format"]).filter(format => format !== undefined)[0], evening)

    clockIs({ format: "dddd HH:mm", formatAlt: "d MMMM 'W'ww yyyy", hours: 24 })
    check("on 24 hours the bar clock reads 22:40, and the page's switch is on",
      [Clock.label("dddd HH:mm", evening), toggle(view, "24-hour time").checked], ["Thursday 22:40", true])
    check("the switch off writes the hours and the 12-hour twin, and not the alternate, which shows no time",
      clicked("24-hour time"), ["nova-bar set nova.clock hours 12 --json", "nova-bar set nova.clock format dddd h:mm AP"])
    check("which the bar clock follows", shown(), "Thursday 10:40 PM")

    clockIs({ format: "dddd h:mm AP", formatAlt: "yyyy-MM-dd HH:mm" })
    check("read back: the switch is off", toggle(view, "24-hour time").checked, false)
    check("on again: the hours, the format, and an alternate with a time, all on 24 hours", clicked("24-hour time"),
      ["nova-bar set nova.clock hours 24 --json", "nova-bar set nova.clock format dddd HH:mm", "nova-bar set nova.clock formatAlt yyyy-MM-dd HH:mm"])

    clockIs({ format: "d MMMM 'W'ww yyyy", hours: 12 })
    check("a format without hours: the switch shows the hours kept", toggle(view, "24-hour time").checked, false)
    check("and turned on, writes them alone", clicked("24-hour time"), ["nova-bar set nova.clock hours 24 --json"])

    clockIs({ format: "dddd h:mm AP" })
    check("the date shown: written into the format, on the hours it has", clicked("Show the date"), ["nova-bar set nova.clock format ddd d MMM h:mm AP"])
    check("and the bar clock shows it", shown(), "Thu 3 Dec 10:40 PM")

    view.sections = { clock: { format: "dddd h:mm AP", hours: 24 }, bar: { shown: ["nova.menu"] } }
    check("with the clock off the bar, its hours still show, and can be changed",
      [toggle(view, "Show on the bar").checked, toggle(view, "24-hour time").visible, toggle(view, "24-hour time").checked], [false, true, false])
    check("and its own switch puts it back", [clicked("Show on the bar"), sent[0].changes],
      [["nova-bar put nova.clock"], { "/bar.shown": ["nova.menu", "nova.clock"] }])
    view.sections = {}
    check("with no clock in shell.json at all, no switches for its hours", [toggle(view, "24-hour time").visible, toggle(view, "Show the date").visible], [false, false])

    console.log("DONE")
    Qt.quit()
  }
}
