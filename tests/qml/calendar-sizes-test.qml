// stub: bin/nova-calendar-sync nova-calendar-sync
// stub: bin/nova-calculator record
// stub: bin/qalc qalc
// warns: This plugin does not support propagateSizeHints()
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import qs.Commons as Commons
import "plugins/calendar" as Calendar
import "plugins/calendar/Model.js" as Model
import "plugins/calculator" as Calculator

// The Calendar's and the Calculator's windows at every size a tiled window
// takes, from 480 px wide to a whole screen, light and dark, and with text
// twice as large: no words are cut without an ellipsis or reach out of the
// window, and nothing in the Calendar's header lies over another part of it.
// A picture of each goes to /tmp/nova-shots/sizes, where CI keeps them.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string folder: home + "/.local/share/nova/calendar"
  readonly property string shots: "/tmp/nova-shots/sizes"

  readonly property var themes: ({
    light: "background = \"#ffffff\"\nforeground = \"#121212\"\naccent = \"#575757\"\nmuted = \"#8c8c8c\"\nred = \"#b3261e\"\ngreen = \"#2f7d32\"\nyellow = \"#9a6a00\"\nblue = \"#1f5fbf\"",
    dark: "background = \"#1a1b26\"\nforeground = \"#c0caf5\"\naccent = \"#7aa2f7\"\nmuted = \"#737aa2\"\nred = \"#f7768e\"\ngreen = \"#9ece6a\"\nyellow = \"#e0af68\"\nblue = \"#7aa2f7\""
  })

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; seconds: 10 }
  // For the colours that fade from one theme to the other.
  Waiter { id: beat; beatLooks: 4 }

  // ---- a week with everything in it

  function stamp(days, time) {
    const day = Model.dayKey(Model.addDays(Model.dayStart(Date.now()), days)).replace(/-/g, "")
    return time ? day + "T" + time + "00" : day
  }

  function event(uid, title, from, to, more) {
    const whole = from.length === 8 ? ";VALUE=DATE" : ""
    return ["BEGIN:VEVENT", "UID:" + uid, "DTSTAMP:20261001T000000Z", "DTSTART" + whole + ":" + from, "DTEND" + whole + ":" + to, "SUMMARY:" + title]
      .concat(more || [], "END:VEVENT").join("\r\n")
  }

  function task(uid, title, due) {
    return ["BEGIN:VTODO", "UID:" + uid, "DTSTAMP:20261001T000000Z", "SUMMARY:" + title].concat(due ? ["DUE;VALUE=DATE:" + due] : [], "END:VTODO").join("\r\n")
  }

  function ics(parts) {
    return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\n" + parts.join("\r\n") + "\r\nEND:VCALENDAR\r\n"
  }

  readonly property var config: ({
    version: 1,
    accounts: [{ id: "acc1", type: "caldav", name: "Work", user: "sam", url: "http://127.0.0.1:5232/" }],
    calendars: [
      { id: "aaaa1111", account: "acc1", kind: "caldav", name: "Team", color: "green", shown: true, events: true, tasks: true, file: "aaaa1111.ics" },
      { id: "bbbb2222", account: "acc1", kind: "caldav", name: "On call", color: "orange", shown: false, events: true, tasks: false, file: "bbbb2222.ics" },
      { id: "cccc3333", kind: "subscription", name: "Public holidays and school terms", color: "red", shown: true, readOnly: true, events: true, tasks: false, file: "cccc3333.ics" }]
  })

  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "$1" "$2/.config/nova" "$2/.local/state/nova/calendar-sync" "$3" && printf %s "$4" >"$2/.config/nova/calendars.json" && printf %s "$5" >"$2/.local/state/nova/calendar-sync/status.json" && printf %s "$6" >"$3/calendar.ics" && printf %s "$7" >"$3/aaaa1111.ics" && printf %s "$8" >"$3/cccc3333.ics"',
      "sh", test.shots, test.home, test.folder, JSON.stringify(test.config), JSON.stringify({ acc1: { state: "offline", pending: 2, at: 1 } }),
      test.ics([
        test.event("standup", "Standup", test.stamp(-21, "0915"), test.stamp(-21, "1000"), ["RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR"]),
        test.event("lunch", "Lunch with Sam", test.stamp(0, "1230"), test.stamp(0, "1330"), ["LOCATION:Corner café"]),
        test.event("call", "Call the bank", test.stamp(0, "1200"), test.stamp(0, "1300")),
        test.event("dentist", "Dentist", test.stamp(1, "1500"), test.stamp(1, "1630")),
        test.event("gym", "Gym", test.stamp(2, "1800"), test.stamp(2, "2000")),
        test.event("off", "Long weekend by the sea", test.stamp(-1), test.stamp(3)),
        test.task("rent", "Pay rent", test.stamp(0)), test.task("milk", "Buy milk"), test.task("passport", "Renew the passport", test.stamp(-3))]),
      test.ics([test.event("review", "Design review", test.stamp(1, "1000"), test.stamp(1, "1130")), test.event("offsite", "Offsite", test.stamp(1), test.stamp(3))]),
      test.ics([test.event("holiday", "Holiday", test.stamp(2), test.stamp(3))])]
    onExited: loader.active = true
  }

  Loader {
    id: loader
    active: false
    sourceComponent: Item {
      property alias calendar: calendarWindow
      property alias calculator: calculatorWindow
      Calendar.Panel { id: calendarWindow }
      Calculator.Panel { id: calculatorWindow }
    }
    onLoaded: waiter.when(() => item.calendar.store && item.calendar.store.loaded && item.calendar.store.items.length > 8, "the calendars are read", test.begin)
  }

  function windowOf(panel) {
    for (let i = 0; i < panel.data.length; i++)
      if (panel.data[i] && panel.data[i].contentItem !== undefined) return panel.data[i]
    return null
  }

  function find(item, ok) {
    if (ok(item)) return item
    for (let i = 0; i < item.children.length; i++) {
      const found = find(item.children[i], ok)
      if (found) return found
    }
    return null
  }

  // ---- the looks: [window, width, height, theme, name, how it is set]

  property var looks: []
  property var wrong: []
  property var panel: null
  property Item surface: null

  function begin() {
    const calendar = loader.item.calendar, calculator = loader.item.calculator
    const page = name => () => { calendar.page = name }
    const text = size => Commons.Color.loadShell("[font]\nbase-size = " + size)
    const keys = (mode, history) => () => {
      calculator.mode = mode
      calculator.showsHistory = history
    }
    calendar.open(JSON.stringify({}))
    calculator.history = [{ expression: "2×(3+4)", result: "14" }, { expression: "5 km in miles", result: "3.106855961 mi" },
      { expression: "1234567890×987654321+123456789÷3", result: "1.219326312E18" }]
    calculator.open(JSON.stringify({ expression: "2*(3+4" }))
    looks = [
      [calendar, 480, 440, "light", "week", page("week")],
      [calendar, 480, 1000, "dark", "week", page("week")],
      [calendar, 480, 1000, "light", "month", page("month")],
      [calendar, 480, 1000, "dark", "day", page("day")],
      [calendar, 480, 800, "light", "calendars", () => { calendar.page = "week"; calendar.toggleSidebar() }, () => calendar.sidebar],
      [calendar, 480, 800, "dark", "tasks", () => { calendar.toggleTasks() }, () => calendar.tasksShown],
      [calendar, 640, 700, "light", "week", () => { calendar.drawer = ""; calendar.page = "week" }],
      [calendar, 760, 1000, "dark", "month", page("month")],
      [calendar, 960, 1040, "light", "week", page("week")],
      [calendar, 960, 1040, "dark", "month", page("month")],
      [calendar, 1240, 720, "light", "week", page("week")],
      [calendar, 1240, 720, "dark", "week", page("week")],
      [calendar, 1240, 720, "light", "month", page("month")],
      [calendar, 1240, 720, "dark", "day", page("day")],
      [calendar, 1920, 1080, "light", "month", page("month")],
      [calendar, 1920, 1080, "dark", "week", page("week")],
      [calendar, 2560, 1440, "light", "week", page("week")],
      [calendar, 2560, 1440, "dark", "month", page("month")],
      [calendar, 1240, 720, "light", "search", () => { calendar.query = "a" }],
      [calendar, 480, 700, "dark", "search", () => { calendar.query = "a" }],
      [calendar, 1240, 720, "light", "editor", () => { calendar.query = ""; calendar.page = "week"; calendar.newEventNow() }],
      [calendar, 480, 440, "dark", "editor", () => {}],
      [calendar, 480, 700, "light", "account", () => { calendar.closeSheets(); calendar.addAccount() }],
      [calendar, 960, 1040, "light", "large-week", () => { calendar.closeSheets(); calendar.page = "week"; hoursStay(() => text(24)) }],
      [calendar, 1920, 1080, "dark", "large-month", page("month")],
      [calculator, 960, 1040, "dark", "large-scientific", keys("scientific", false)],
      [calculator, 600, 1040, "light", "large-basic", keys("basic", false)],
      [calculator, 284, 500, "light", "basic", () => { text(12); keys("basic", false)() }],
      [calculator, 284, 500, "dark", "basic", keys("basic", false)],
      [calculator, 482, 500, "light", "scientific", keys("scientific", false)],
      [calculator, 722, 500, "dark", "scientific-history", keys("scientific", true)],
      [calculator, 480, 440, "light", "scientific", keys("scientific", false)],
      [calculator, 480, 440, "dark", "basic-history", keys("basic", true)],
      [calculator, 480, 1000, "light", "scientific-history", keys("scientific", true)],
      [calculator, 960, 1040, "dark", "basic", keys("basic", false)],
      [calculator, 1920, 1080, "light", "scientific-history", keys("scientific", true)],
      [calculator, 2560, 1440, "dark", "basic-history", keys("basic", true)]
    ]
    next()
  }

  function next() {
    if (looks.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const [panel, width, height, theme, name, set, ready] = looks.shift()
    const window = windowOf(panel)
    Commons.Color.loadColors(themes[theme])
    // Nothing narrower or wider, as a tile is: a shown window takes no other
    // size by its implicit one.
    window.minimumSize = Qt.size(0, 0)
    window.maximumSize = Qt.size(width, height)
    window.minimumSize = Qt.size(width, height)
    test.panel = panel
    surface = window.contentItem.children[0]
    const what = (panel === loader.item.calendar ? "calendar" : "calculator") + "-" + name + "-" + width + "x" + height + "-" + theme
    waiter.when(() => surface.width === width && surface.height === height, what + " takes its size", () => {
      set()
      waiter.when(() => (!ready || ready()) && settled(surface), what + " settles",
        () => beat.stays(() => settled(surface), what + " stays so", () => look(window, what)))
    })
  }

  function hoursStay(change) {
    const week = find(surface, i => i.scrollTo !== undefined)
    const hours = find(week, i => i.contentY !== undefined && i.contentHeight === 24 * week.hourHeight)
    week.scrollTo(2 * week.hourHeight)
    change()
    check(Math.abs(hours.contentY / week.hourHeight - 2) < 0.1, "the hours in view stay there as the text grows (" + hours.contentY / week.hourHeight + ")")
  }

  // Nothing on its way in or out.
  function settled(item) {
    return !find(item, i => i.visible && ((i.open !== undefined && i.taken !== undefined && i.open > 0 && i.open < 1)
      || (i.opened !== undefined && i.cardWidth !== undefined && find(i, part => part.parent === i && part.opacity < 1))))
  }

  Rectangle {
    id: paper
    z: -1
    color: Commons.Color.background
  }

  function look(window, what) {
    paper.parent = surface
    paper.width = surface.width
    paper.height = surface.height
    surface.grabToImage(result => {
      result.saveToFile(shots + "/" + what + ".png")
      const off = []
      crowded(surface, off)
      const header = panel === loader.item.calendar ? find(surface, i => i.narrow !== undefined && i.titled !== undefined) : null
      if (header) overlaps(header, off)
      check(off.length === 0, what + ": every word whole, in the window and clear of the next" + (off.length ? " (" + off.slice(0, 4).join("; ") + ")" : ""))
      Qt.callLater(next)
    })
  }

  // The words in <item> that are cut with no ellipsis, or not in the window.
  function crowded(item, off) {
    if (!item.visible || item.opacity === 0) return
    if (item.textFormat !== undefined && item.elide !== undefined && item.text !== "") {
      const x = item.mapToItem(surface, 0, 0).x
      if (x < -1 || x + Math.min(item.width, item.contentWidth) > surface.width + 1) off.push("out of the window: " + item.text)
      if (item.elide === Text.ElideNone && item.fontSizeMode === Text.FixedSize && item.contentWidth > item.width + 1) off.push("cut: " + item.text)
    }
    for (let i = 0; i < item.children.length; i++) crowded(item.children[i], off)
  }

  function overlaps(header, off) {
    const parts = []
    for (let i = 0; i < header.children.length; i++) {
      const part = header.children[i]
      if (part.visible && part.width > 0 && part.height > 0) parts.push(part)
    }
    parts.forEach((a, i) => parts.slice(i + 1).forEach(b => {
      if (a.x + a.width > b.x + 1 && b.x + b.width > a.x + 1 && a.y + a.height > b.y + 1 && b.y + b.height > a.y + 1)
        off.push("over one another at " + Math.round(a.x) + " and " + Math.round(b.x))
    }))
  }
}
