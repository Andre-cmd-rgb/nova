// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/panels/clock" as Clock

// The clock's bar widget with its month, the real one on a fake bar: the
// label, the card opened and closed, its keys moving the day and turning the
// month, a touchpad over it, and the clicks that change the format or ask for
// a time zone.
ShellRoot {
  id: test

  property Item stage: Item {}
  property var clock: null

  property QtObject fakeBar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: "white"
    readonly property color background: "black"
    readonly property color textColour: "white"
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    property var popup: null
    property var buttons: []
    property var summoned: []
    property var ran: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return null }
      function summon(id, argument) { test.fakeBar.summoned = test.fakeBar.summoned.concat([id]) }
      function updateEntryInline(id, entry) {}
    }
    function listButton(button, on) {}
    function copiesOf(id) { return [] }
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) { ran = ran.concat([command]) }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // The first Item under <item>, the surface's content included, for which
  // <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  // <host>'s PanelSurface, which a panel keeps among its data.
  function surfaceOf(host) {
    for (const child of host.data) if (child.keys !== undefined && child.host !== undefined) return child
    return null
  }

  TestCase { id: input; name: "input"; when: false }
  Waiter { id: waiter }

  function swiped() {
    clock.open()
    const sheet = surfaceOf(clock).keys
    const month = find(sheet, item => item.dayWidth !== undefined)
    waiter.when(() => month.width > 0 && surfaceOf(clock).backingWindowVisible, "the month is drawn", () => {
      for (let i = 0; i < 10; i++) input.mouseWheel(month, month.width / 2, month.height / 2, 0, -12)
      const today = new Date(sheet.day.getFullYear(), sheet.day.getMonth() + 1)
      check("a touchpad's ten small turns are one month", sheet.shownAt, { year: today.getFullYear(), month: today.getMonth() })
      finish()
    })
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Component {
    id: made
    Clock.BarWidget { bar: test.fakeBar }
  }

  // The widget's own button, which the bar would click.
  function button() {
    return find(clock, item => typeof item.click === "function" && item.textWidth !== undefined)
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    clock = made.createObject(stage)
    check("the bar shows a label", clock.label.length > 0, true)
    // The 24-hour switch of Settings → Date & Time writes the format; the
    // label follows it at once.
    clock.moveTo(new Date(2026, 11, 3, 22, 40))
    clock.settings = { id: "nova.clock", format: "dddd HH:mm" }
    check("on 24 hours", clock.label, "Thursday 22:40")
    clock.settings = { id: "nova.clock", format: "dddd h:mm AP" }
    check("on 12 hours, as the switch off writes it", clock.label, "Thursday 10:40 PM")
    // A right click walks the formats on the hours in use, and keeps them
    // through the one with no hours: it never turns the clock to 24 hours.
    let walked = []
    for (let i = 0; i < 5; i++) {
      clock.cycleFormat()
      walked.push(clock.label)
    }
    check("on 12 hours, a right click keeps to 12 hours", walked,
      ["10:40 PM", "Thu 3 Dec 10:40 PM", "3 December W49 2026", "Thursday 10:40 PM", "10:40 PM"])
    check("and the hours are kept beside the format", [clock.settings.hours, clock.twentyFour], [12, false])
    clock.settings = { id: "nova.clock", format: "dddd HH:mm" }
    walked = []
    for (let i = 0; i < 5; i++) {
      clock.cycleFormat()
      walked.push(clock.label)
    }
    check("on 24 hours, to 24 hours", walked, ["22:40", "Thu 3 Dec 22:40", "3 December W49 2026", "2026-12-03 22:40", "Thursday 22:40"])
    clock.settings = {}
    clock.moveTo(new Date())
    check("closed at first", clock.opened, false)
    clock.open()
    check("opened: the surface is up", surfaceOf(clock).open, true)
    check("opened: the bar knows it is the panel open", test.fakeBar.popup === clock, true)
    const sheet = surfaceOf(clock).keys
    check("it opens on today's month", sheet.onToday, true)
    sheet.choose("2026-12-31")
    sheet.stepped(1, 0)
    check("Right goes to the next day, and the month with it", [sheet.chosen, sheet.shownAt], ["2027-01-01", { year: 2027, month: 0 }])
    sheet.stepped(0, -1)
    check("Up goes a week back", [sheet.chosen, sheet.shownAt], ["2026-12-25", { year: 2026, month: 11 }])
    sheet.struck("]")
    sheet.struck("]")
    sheet.struck("[")
    sheet.struck("}")
    check("] and [ turn a month, } a year, and the day chosen stays", [sheet.shownAt, sheet.chosen], [{ year: 2028, month: 0 }, "2026-12-25"])
    sheet.struck("t")
    check("t comes back to today", sheet.onToday, true)
    sheet.struck("c")
    sheet.activated(Qt.Key_Return)
    check("c and Return with no calendar leave the card open", clock.opened, true)
    const before = clock.weekStart
    sheet.struck("w")
    check("w switches the day weeks start on", clock.weekStart !== before, true)
    surfaceOf(clock).close()
    check("the surface's close closes the panel", clock.opened, false)

    const label = clock.label
    button().click(Qt.RightButton)
    check("a right click goes on to the next format", clock.label !== label, true)
    button().click(Qt.MiddleButton)
    check("a middle click asks for a time zone", test.fakeBar.ran, ["nova-menu-timezone"])
    button().click(Qt.LeftButton)
    check("a click opens the panel", clock.opened, true)
    button().click(Qt.LeftButton)
    check("a second click closes it", clock.opened, false)
    clock.settings = { id: "nova.clock", format: "" }
    clock.moveTo(new Date(2026, 11, 3, 22, 40))
    check("an empty format is Nova's own", clock.label, "Thursday 22:40")
    clock.settings = { id: "nova.clock", format: "HH:mm:ss" }
    const second = clock.label
    waiter.when(() => clock.label !== second, "seconds move, where the format shows them", () => {
      check("seconds move, where the format shows them", /^\d\d:\d\d:\d\d$/.test(clock.label), true)
      swiped()
    })
  }
}
