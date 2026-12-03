// stub: bin/nova-time nova-time
import QtQuick
import Quickshell
import "Commons/ClockFormat.js" as ClockFormat
import "plugins/panels/clock/Model.js" as Clock
import "plugins/settings"

// The clock's hours and date, as Settings → Date & Time sets them: the bar
// clock's format (ClockFormat.js) on 24 or 12 hours, with or without the
// date, and the bar clock's label (its Model.label) in what the page's
// switch wrote. The calendar, Night Light and Battery take their hours from
// the same format. clock-panel-test has the widget itself follow it.
ShellRoot {
  id: test

  property Item stage: Item {}
  property var sent: []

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

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const F = ClockFormat
    check("the hours a format shows", ["dddd HH:mm", "h:mm AP", "hh:mm ap", "d MMMM 'W'ww yyyy", "'H' d MMM", ""].map(F.hours), [24, 12, 12, 0, 0, 0])
    check("a format without hours counts as 24", [F.twentyFourHour("d MMM"), F.twentyFourHour("h:mm AP")], [true, false])
    check("Nova's format and its 12-hour twin, each the other",
      [F.withTwentyFourHour("dddd HH:mm", false), F.withTwentyFourHour("dddd h:mm AP", true)], ["dddd h:mm AP", "dddd HH:mm"])
    check("the mark goes after the last part of the time, and its space with it",
      [F.withTwentyFourHour("HH:mm:ss 'on' ddd", false), F.withTwentyFourHour("h:mm:ss AP 'on' ddd", true), F.withTwentyFourHour("hh:mm ap", true)],
      ["h:mm:ss AP 'on' ddd", "HH:mm:ss 'on' ddd", "HH:mm"])
    check("a mark there already is kept, and one with no hours is left", [F.withTwentyFourHour("h:mm a", false), F.withTwentyFourHour("d MMMM 'W'ww yyyy", false)],
      ["h:mm a", "d MMMM 'W'ww yyyy"])
    check("the time alone, on each clock", [F.timePattern(true), F.timePattern(false)], ["HH:mm", "h:mm AP"])
    check("whether the date shows", ["dddd HH:mm", "ddd d MMM HH:mm", "yyyy-MM-dd HH:mm", "'d' HH:mm"].map(F.showsDate), [false, true, true, false])
    check("the date shown: before the time, the weekday short",
      [F.withDate("dddd HH:mm", true), F.withDate("dddd h:mm AP", true), F.withDate("HH:mm", true), F.withDate("ddd d MMM HH:mm", true)],
      ["ddd d MMM HH:mm", "ddd d MMM h:mm AP", "d MMM HH:mm", "ddd d MMM HH:mm"])
    check("and taken away: the weekday written out again, the time alone where nothing else is",
      [F.withDate("ddd d MMM HH:mm", false), F.withDate("yyyy-MM-dd HH:mm", false), F.withDate("d MMMM 'W'ww yyyy", false), F.withDate("dddd HH:mm", false)],
      ["dddd HH:mm", "HH:mm", "HH:mm", "dddd HH:mm"])
    check("the bar clock's format, read from shell.json: its first entry's, else Nova's",
      [F.formatIn({ bar: { layout: { right: [{ id: "nova.wifi" }, { id: "nova.clock", format: "h:mm AP" }] } } }),
       F.formatIn({ bar: { layout: { center: [{ id: "nova.clock" }] } } }), F.formatIn(null)],
      ["h:mm AP", "dddd HH:mm", "dddd HH:mm"])

    // The page's switches write the format; the bar clock shows it.
    const view = page.createObject(stage, { time: { zone: "Europe/Rome", ntp: true, canNtp: true }, clock: { format: "dddd HH:mm", formatAlt: "d MMMM 'W'ww yyyy" } })
    view.command.connect((argv, changes) => test.sent.push({ argv: argv, changes: changes }))
    const evening = new Date(2026, 11, 3, 22, 40)
    check("on 24 hours, the bar clock reads 22:40", Clock.label("dddd HH:mm", evening), "Thursday 22:40")
    check("and the page's switch is on", toggle(view, "24-hour time").checked, true)

    toggle(view, "24-hour time").clicked()
    check("the switch off writes the 12-hour twin, and not the alternate, which shows no time",
      sent.map(s => s.argv.join(" ")), ["nova bar set nova.clock format dddd h:mm AP"])
    check("which the bar clock follows", Clock.label(sent[0].changes["clock.format"], evening), "Thursday 10:40 PM")

    sent = []
    view.clock = { format: "dddd h:mm AP", formatAlt: "yyyy-MM-dd HH:mm" }
    check("read back: the switch is off", toggle(view, "24-hour time").checked, false)
    toggle(view, "24-hour time").clicked()
    check("on again: the format, and an alternate with a time, both on 24 hours",
      sent.map(s => s.argv.join(" ")), ["nova bar set nova.clock format dddd HH:mm", "nova bar set nova.clock formatAlt yyyy-MM-dd HH:mm"])

    sent = []
    view.clock = { format: "dddd h:mm AP" }
    toggle(view, "Show the date").clicked()
    check("the date shown: written into the format, on the hours it has", sent.map(s => s.argv.join(" ")), ["nova bar set nova.clock format ddd d MMM h:mm AP"])
    check("and the bar clock shows it", Clock.label(sent[0].changes["clock.format"], evening), "Thu 3 Dec 10:40 PM")

    view.clock = {}
    check("with no clock in the bar, no switches for it", [toggle(view, "24-hour time").visible, toggle(view, "Show the date").visible], [false, false])

    console.log("DONE")
    Qt.quit()
  }
}
