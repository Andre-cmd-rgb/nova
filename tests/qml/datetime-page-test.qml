// stub: bin/nova-time nova-time
import QtQuick
import Quickshell
import "plugins/settings"
import "plugins/settings/DateTimeModel.js" as Model
import "plugins/settings/Pick.js" as Pick
import "Commons/ClockFormat.js" as ClockFormat

// Settings → Date & Time, over a nova time of the test's (stubs/nova-time):
// network time on and off, the clock set by hand only with it off, only to
// a day there is and on the bar clock's hours, the time zone found by
// typing and picked, which turns the automatic one off, and the automatic
// one's switch, which an account that is not an administrator's cannot
// turn on.
ShellRoot {
  id: test

  property Item stage: Item { width: 700; height: 900 }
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

  function line(view, label) {
    return all(view, item => item.label === label && item.detail !== undefined && item.control !== undefined)[0]
  }

  function button(under, text) {
    return all(under, item => item.text === text && typeof item.clicked === "function")[0]
  }

  // The sheets are the view's own, opened over <stage>.
  function sheetOf(view, title) {
    return all(stage, item => item.title === title && typeof item.picked === "function")[0]
  }

  Component {
    id: page
    DateTimeView {}
  }

  readonly property var rome: ({ zone: "Europe/Rome", city: "Rome", country: "Italy", ntp: true, canNtp: true, synced: true, automaticZone: false })

  function made(time, format) {
    const view = page.createObject(stage, { time: time, clock: { format: format || "dddd HH:mm" }, weatherShown: true, overlayParent: stage, now: new Date(2026, 11, 3, 22, 40) })
    view.command.connect((argv, changes) => test.sent.push({ argv: argv.join(" "), changes: changes }))
    return view
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("network time's words", [Model.networkText(rome), Model.networkText(Object.assign({}, rome, { synced: false })),
      Model.networkText(Object.assign({}, rome, { ntp: false })), Model.networkText({ canNtp: false })],
      ["Synchronised with a time server", "Not synchronised yet", "", "No network time service is installed"])
    check("a zone by its place", [Model.placeText(rome), Model.placeText({ zone: "UTC", city: "UTC", country: "" }), Model.placeText({})], ["Rome, Italy", "UTC", ""])
    check("a day and a time to set the clock to, on 24 hours or 12",
      [Model.clockProblem("2026-12-03", "22:40", true), Model.clockProblem(" 2028-02-29 ", "00:00", true), Model.clockProblem("2026-12-03", "9:05", true),
       Model.clockProblem("2026-12-03", "10:40 PM", false), Model.clockProblem("2026-12-03", "10:40pm", false), Model.clockProblem("2026-12-03", "10:40 p.m.", true)],
      ["", "", "", "", "", ""])
    check("and what is wrong with others",
      [Model.clockProblem("3/12/2026", "22:40", true), Model.clockProblem("2026-02-29", "22:40", true), Model.clockProblem("2026-13-01", "22:40", true),
       Model.clockProblem("2026-12-03", "24:00", true), Model.clockProblem("2026-12-03", "22:40", false), Model.clockProblem("2026-12-03", "13:40 PM", false)],
      ["A date is year, month and day, as 2026-12-03", "There is no such day", "There is no such day",
       "A time is hours and minutes on a 24-hour clock, as 22:40", "A time is hours, minutes and AM or PM, as 10:40 PM", "A time is hours, minutes and AM or PM, as 10:40 PM"])
    check("a time typed on 12 hours, in minutes since midnight",
      ["12:05 AM", "12:05 PM", "10:40 pm", "7:05 a.m.", "0:05 AM", "10:40", "10:40\u202fPM", "10:40\u00a0p.\u00a0m."].map(t => ClockFormat.typedMinutes(t, false)),
      [5, 725, 1360, 425, -1, -1, 1360, 1360])
    check("a search without accents or case, the names that begin with it first",
      Pick.matching([{ value: "a", name: "New York", detail: "United States" }, { value: "b", name: "York", detail: "" }, { value: "c", name: "São Paulo", detail: "Brazil" }], "york").map(c => c.value)
        .concat(Pick.matching([{ value: "c", name: "São Paulo", detail: "Brazil" }], "SAO pau").map(c => c.value)), ["b", "a", "c"])

    const view = made(rome)
    check("the date and time, on the bar clock's hours", line(view, "Date and time").detail, "Thursday 3 December 2026, 22:40")
    check("network time on, synchronised", [toggle(view, "Set time and date automatically").checked, toggle(view, "Set time and date automatically").detail],
      [true, "Synchronised with a time server"])
    check("the clock is not set by hand while it is on", button(line(view, "Date and time"), "Set…").enabled, false)
    check("the zone, by its place", line(view, "Time zone").detail, "Rome, Italy")

    toggle(view, "Set time and date automatically").clicked()
    check("network time off", sent, [{ argv: "nova-time network off", changes: { "time.ntp": false } }])

    sent = []
    view.time = Object.assign({}, rome, { ntp: false })
    check("with it off, the clock can be set", button(line(view, "Date and time"), "Set…").enabled, true)
    button(line(view, "Date and time"), "Set…").clicked()
    const clockSheet = all(stage, item => item.problem !== undefined && item.opened === true)[0]
    const fields = all(clockSheet, item => item.placeholderText !== undefined && item.echoMode !== undefined)
    check("the sheet opens on the minute shown", fields.map(f => f.text), ["2026-12-03", "22:40"])
    fields[0].text = "2026-02-30"
    check("a day there is not is refused, said, and not sent", [clockSheet.problem, button(clockSheet, "Set").enabled], ["There is no such day", false])
    clockSheet.set()
    check("nothing sent", sent, [])
    fields[0].text = "2026-12-04"
    fields[1].text = "07:05"
    button(clockSheet, "Set").clicked()
    check("a day and a time set the clock", [sent, clockSheet.opened], [[{ argv: "nova-time set 2026-12-04 07:05", changes: null }], false])

    // On a 12-hour bar clock, the sheet's time is on 12 hours too.
    sent = []
    const twelve = made(Object.assign({}, rome, { ntp: false }), "dddd h:mm AP")
    button(line(twelve, "Date and time"), "Set…").clicked()
    const twelveSheet = all(stage, item => item.problem !== undefined && item.opened === true)[0]
    const twelveFields = all(twelveSheet, item => item.placeholderText !== undefined && item.echoMode !== undefined)
    check("on 12 hours, the sheet opens on the minute as the bar shows it", [twelveFields.map(f => f.text), line(twelveSheet, "Time").detail],
      [["2026-12-03", "10:40 PM"], "Hours, minutes and AM or PM"])
    twelveFields[1].text = "7:05"
    check("and a time without AM or PM is refused", button(twelveSheet, "Set").enabled, false)
    twelveFields[1].text = "7:05 pm"
    button(twelveSheet, "Set").clicked()
    check("one with it is sent on 24 hours, as nova time takes it", sent, [{ argv: "nova-time set 2026-12-03 19:05", changes: null }])

    sent = []
    toggle(view, "Set time zone automatically").clicked()
    check("the automatic zone on", sent, [{ argv: "nova-time zone automatic on", changes: { "time.automaticZone": true } }])
    view.time = Object.assign({}, rome, { automaticZone: true })
    check("which says where it comes from", toggle(view, "Set time zone automatically").detail, "Follows the weather's place")

    wait(() => view.zonesRead, () => {
      sent = []
      button(line(view, "Time zone"), "Change…").clicked()
      const zones = sheetOf(view, "Time Zone")
      check("the zones, by city, the one in use lit", [zones.opened, zones.found.length, zones.found[all(zones, i => i.currentIndex !== undefined && i.model !== undefined)[0].currentIndex].value],
        [true, 6, "Europe/Rome"])
      const search = all(zones, item => item.placeholderText === "Search")[0]
      search.text = "brazil"
      check("found by country", zones.found.map(z => z.value), ["America/Sao_Paulo"])
      search.text = "sao_p"
      check("and by its name as written", zones.found.map(z => z.value), ["America/Sao_Paulo"])
      search.accepted()
      check("picked: the zone set, its place shown, and the automatic one off", [sent, zones.opened],
        [[{ argv: "nova-time zone America/Sao_Paulo", changes: { "time.zone": "America/Sao_Paulo", "time.city": "Sao Paulo", "time.country": "Brazil", "time.automaticZone": false } }], false])

      const none = made({ canNtp: false })
      check("with no network time service, its switch says so and takes no click",
        [toggle(none, "Set time and date automatically").detail, toggle(none, "Set time and date automatically").enabled],
        ["No network time service is installed", false])

      const guest = made(Object.assign({}, rome, { canAutomaticZone: false }))
      check("an account that is not an administrator's cannot have the zone set automatically, and is told why",
        [toggle(guest, "Set time zone automatically").enabled, toggle(guest, "Set time zone automatically").detail],
        [false, "Only an administrator's account can set it automatically"])
      guest.time = Object.assign({}, rome, { canAutomaticZone: false, automaticZone: true })
      check("but on from before, it can be turned off", toggle(guest, "Set time zone automatically").enabled, true)

      console.log("DONE")
      Qt.quit()
    })
  }

  // Calls <then> once <ready>() holds, looking every 20 ms, for 5 s at most.
  function wait(ready, then) {
    const started = Date.now()
    const timer = Qt.createQmlObject("import QtQuick; Timer { interval: 20; repeat: true; running: true }", test)
    timer.triggered.connect(() => {
      if (!ready() && Date.now() - started < 5000) return
      timer.stop()
      if (!ready()) console.log("FAIL waited 5 s for the zones")
      then()
    })
  }
}
