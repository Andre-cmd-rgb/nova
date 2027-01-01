// stub: bin/nova-time nova-time
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "lib"
import "plugins/settings"
import "plugins/settings/DateTimeModel.js" as Model
import "plugins/settings/Pick.js" as Pick
import "Commons/ClockFormat.js" as ClockFormat

// Settings → Date & Time, over stubs/nova-time: the clock set by hand only
// while the network does not, to a day there is and on the bar clock's
// hours; the zone found by typing, which ends the automatic one; and the bar
// clock's own switches.
ShellRoot {
  id: root

  PageTest { id: test }
  Item { id: stage; width: 700; height: 900 }
  property var sent: []
  property int rereads: 0
  FileView { id: stamp; path: Wake.folder + "/clock"; blockWrites: true; printErrors: false }
  function took() {
    const all = sent
    sent = []
    return all
  }

  readonly property var rome: ({ zone: "Europe/Rome", city: "Rome", country: "Italy", ntp: true, canNtp: true, synced: true, automaticZone: false })
  readonly property var byHand: Object.assign({}, rome, { ntp: false })

  DateTimeView {
    id: page
    parent: stage
    width: 560
    overlayParent: stage
    info: root.rome
    sections: ({ clock: { format: "dddd HH:mm", formatAlt: "d MMMM" }, bar: { shown: ["nova.clock", "nova.weather"] } })
    now: new Date(2026, 11, 3, 22, 40)
    run: (argv, changes) => root.sent.push([argv.join(" "), changes])
    onFinished: root.rereads++
  }

  function fields(sheet) {
    return test.all(sheet, item => item.placeholderText !== undefined && item.echoMode !== undefined)
  }
  function clockSheet() {
    test.button(test.row(page, "Date and time"), "Set…").clicked()
    return test.all(stage, item => item.problem !== undefined && item.opened === true)[0]
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(words)

  function words() {
    test.same([rome, Object.assign({}, rome, { synced: false }), byHand, { canNtp: false }].map(Model.networkText),
      ["", "Waiting for a time server", "", "This needs systemd-timesyncd or chrony"], "the network's time, in words only where it waits")
    test.same([rome, { zone: "UTC", city: "UTC", country: "" }, {}].map(Model.placeText), ["Rome, Italy", "UTC", ""], "a zone by its place")
    test.same([["2026-12-03", "22:40", true], [" 2028-02-29 ", "00:00", true], ["2026-12-03", "9:05", true], ["2026-12-03", "10:40pm", false]].map(one => Model.clockProblem(...one)),
      ["", "", "", ""], "a day and a time to set the clock to, on 24 hours or 12")
    test.same([["3/12/2026", "22:40", true], ["2026-02-29", "22:40", true], ["2026-13-01", "22:40", true], ["2026-12-03", "24:00", true], ["2026-12-03", "22:40", false]].map(one => Model.clockProblem(...one)),
      ["A date is a year, a month and a day: 2026-12-03", "There is no such day", "There is no such day",
       "A time is hours and minutes: 22:40", "A time is hours, minutes, and AM or PM: 10:40 PM"], "and what is wrong with others")
    test.same(["12:05 AM", "12:05 PM", "10:40 pm", "7:05 a.m.", "0:05 AM", "10:40", "10:40\u202fPM", "10:40\u00a0p.\u00a0m."].map(typed => ClockFormat.typedMinutes(typed, false)),
      [5, 725, 1360, 425, -1, -1, 1360, 1360], "a time typed on 12 hours, in minutes since midnight")
    test.same(Pick.matching([{ value: "a", name: "New York", detail: "United States" }, { value: "b", name: "York", detail: "" }], "york").map(one => one.value)
      .concat(Pick.matching([{ value: "c", name: "São Paulo", detail: "Brazil" }], "SAO pau").map(one => one.value)), ["b", "a", "c"], "a search without accents or case, the names it begins first")
    clock()
  }

  function clock() {
    test.same([test.row(page, "Date and time").detail, test.button(page, "Set…")], ["Thursday 3 December 2026, 22:40", null], "the clock on the bar's hours, not set by hand while the network sets it")
    test.row(page, "Set time and date automatically").clicked()
    test.same(took(), [["nova-time network off", { ntp: false }]], "the network's time off")
    page.info = byHand
    let sheet = clockSheet()
    test.same(fields(sheet).map(one => one.text), ["2026-12-03", "22:40"], "the sheet opens on the minute shown")
    fields(sheet)[0].text = "2026-02-30"
    fields(sheet)[1].accepted()
    test.same([sheet.problem, test.button(sheet, "Set").enabled, took()], ["There is no such day", false, []], "a day there is not is said, and not sent")
    fields(sheet)[0].text = "2026-12-04"
    fields(sheet)[1].text = "07:05"
    test.button(sheet, "Set").clicked()
    test.same([took(), sheet.opened], [[["nova-time set 2026-12-04 07:05", null]], false], "a day and a time set it")

    page.sections = { clock: { format: "dddd h:mm AP" }, bar: { shown: ["nova.clock"] } }
    sheet = clockSheet()
    test.same([fields(sheet).map(one => one.text), test.row(sheet, "Time").detail], [["2026-12-03", "10:40 PM"], "Hours, minutes, AM or PM"], "on 12 hours, as the bar shows it")
    fields(sheet)[1].text = "7:05 pm"
    test.button(sheet, "Set").clicked()
    test.same(took()[0][0], "nova-time set 2026-12-03 19:05", "and sent on 24")

    test.same([test.row(page, "Set time zone automatically").enabled, test.row(page, "Set time zone automatically").detail],
      [false, "This needs the weather in the menu bar"], "the automatic zone follows the weather's place: none without it")
    page.sections = { clock: { format: "dddd HH:mm" }, bar: { shown: ["nova.clock", "nova.weather"] } }
    test.row(page, "Set time zone automatically").clicked()
    test.same(took(), [["nova-time zone automatic on", { automaticZone: true }]], "and with it, its switch")

    test.row(page, "24-hour time").clicked()
    test.same(took().map(one => one[0]), ["nova-bar set nova.clock hours 12 --json", "nova-bar set nova.clock format dddd h:mm AP"], "12 hours: kept, and in the bar's format")
    test.row(page, "Show in the menu bar").clicked()
    test.same(took(), [["nova-bar remove nova.clock", { "/bar.shown": ["nova.weather"] }]], "the clock off the bar")
    test.when(() => page.zonesRead, "the zones are read", zone)
  }

  function zone() {
    test.button(test.row(page, "Time zone"), "Change…").clicked()
    const zones = test.all(stage, item => item.title === "Time Zone" && typeof item.picked === "function")[0]
    test.same(zones.found.length, 6, "the zones, by city")
    const search = test.all(zones, item => item.placeholderText === "Search")[0]
    search.text = "brazil"
    search.accepted()
    test.same([took(), zones.opened],
      [[["nova-time zone America/Sao_Paulo", { zone: "America/Sao_Paulo", city: "Sao Paulo", country: "Brazil", automaticZone: false }]], false], "one found by its country: set, and the automatic one off")
    page.info = { canNtp: false }
    test.same(test.row(page, "Set time and date automatically").enabled, false, "with no time service, its switch takes no click")
    test.same(rereads, 0, "nothing is read again while nothing changes")
    page.info = Object.assign({}, rome, { synced: false })
    test.when(() => rereads === 1, "a time server is waited for", () => {
      page.info = rome
      test.when(() => Wake.read, "the clock's stamp was looked at", () => {
        stamp.setText("zone 1796250000 1\n")
        test.when(() => rereads === 2, "a zone or a clock set by something else is read", test.done)
      })
    })
  }
}
