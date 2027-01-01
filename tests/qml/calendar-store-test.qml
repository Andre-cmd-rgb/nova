// The folder of one is a file, which cannot be watched:
// warns: inotify_add_watch
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/calendar" as Calendar

// A calendar's file never loses what is in it: one that cannot be read, or
// holds something else, takes no edit, which would replace all of it, and
// does not keep the other calendars from being read; an edit made while the
// file is being read stays; one that could not be written is said, kept, and
// written with the next; and an item moved to another calendar leaves its own
// only once the other has it.
ShellRoot {
  id: test

  readonly property string folder: Quickshell.env("HOME") + "/.local/share/nova/calendar"
  property var unsaved: []
  // Whether the calendar moved from still had the item as the other got it.
  property var had: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  function hour(h) { return new Date(2026, 10, 30, h).getTime() }
  function titles(store) { return store.items.map(i => i.title).sort().join(",") }

  function event(title) {
    return "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\nBEGIN:VEVENT\r\nUID:" + title + "@test\r\nDTSTAMP:20261001T000000Z\r\nDTSTART:20261130T090000\r\nDTEND:20261130T100000\r\nSUMMARY:"
      + title + "\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
  }

  Component {
    id: reader
    FileView { blockLoading: true; printErrors: false }
  }

  function fileOf(name) {
    const view = reader.createObject(test, { path: folder + "/" + name })
    const text = view.text()
    view.destroy()
    return text
  }

  component Kept: Calendar.Store {
    id: kept
    required property string name
    calendar: ({ id: name, kind: "caldav", file: name + ".ics", readOnly: false, tasks: true })
    zone: "Europe/Rome"
    onUnsaved: test.unsaved = test.unsaved.concat([name])
  }

  Process {
    id: prepare
    running: true
    command: ["sh", "-c", 'mkdir -p "$1/folder.ics" "$2" && printf "Not a calendar at all" >"$1/other.ics" && printf %s "$3" >"$1/work.ics" && printf %s "$3" >"$1/home.ics" && : >"$1/missing"'
      + ' && printf \'{"version":1,"accounts":[],"calendars":[{"id":"folder","kind":"caldav","name":"Broken","file":"folder.ics"},{"id":"work","kind":"caldav","name":"Work","file":"work.ics"}]}\' >"$2/calendars.json"',
      "sh", test.folder, Quickshell.env("HOME") + "/.config/nova", test.event("Planning")]
    onExited: loader.active = true
  }

  Loader {
    id: loader
    active: false
    sourceComponent: Item {
      property alias all: all
      property alias folder: folderStore
      property alias other: otherStore
      property alias work: workStore
      property alias lost: lostStore
      Calendar.Calendars { id: all }
      Kept { id: folderStore; name: "folder" }
      Kept { id: otherStore; name: "other" }
      Kept { id: workStore; name: "home" }
      Kept { id: lostStore; name: "missing/lost" }
    }
    onLoaded: waiter.when(() => item.folder.unreadable && item.other.unreadable && item.work.loaded && item.lost.loaded, "each file is read, or found not to read", test.refused)
  }

  function refused() {
    const { folder, other, all } = loader.item
    check(folder.addEvent({ title: "New", start: hour(9), end: hour(10) }) === "" && other.addEvent({ title: "New", start: hour(9), end: hour(10) }) === "",
      "a file that cannot be read, or holds no calendar, takes no edit")
    check(fileOf("other.ics") === "Not a calendar at all", "and keeps what is in it")
    waiter.when(() => all.loaded, "the other calendars are read all the same, and their reminders said", () => {
      check(all.unreadable && all.items.map(i => i.title).join(",") === "Planning" && all.stateWords("folder") === "Its file cannot be read" && all.stateWords("work") === "",
        "the one that cannot be read says so, the others are there")
      stale()
    })
  }

  function stale() {
    const store = loader.item.work
    store.addEvent({ title: "First", start: hour(11), end: hour(12) })
    store.look()
    store.addEvent({ title: "Second", start: hour(12), end: hour(13) })
    store.look()
    store.addEvent({ title: "Third", start: hour(13), end: hour(14) })
    waiter.when(() => store.step === "" && ["First", "Second", "Third"].every(t => fileOf("home.ics").indexOf("SUMMARY:" + t) > 0), "three edits while the file is read and written are all in it", () => {
      waiter.stays(() => titles(store) === "First,Planning,Second,Third", "and in the calendar, whatever was read meanwhile", () => {
        let told = null
        store.edit(() => true, saved => { told = saved })
        check(told === true, "an edit that leaves the file as it is is done at once, and holds up no other")
        failing()
      })
    })
  }

  // A file is where the folder should be.
  function failing() {
    const { work, lost } = loader.item
    lost.addEvent({ title: "Kept", start: hour(9), end: hour(10) })
    waiter.when(() => unsaved.length === 1, "an edit that cannot be written is said", () => {
      check(unsaved[0] === "missing/lost" && titles(lost) === "Kept", "and stays in the calendar")
      work.moveTo(lost, "Planning@test")
      waiter.when(() => unsaved.length === 2, "nor can an item moved there", () => {
        check(titles(work) === "First,Planning,Second,Third" && fileOf("home.ics").indexOf("SUMMARY:Planning") > 0 && titles(lost) === "Kept",
          "which stays in the calendar it was in")
        making.running = true
      })
    })
  }

  Process {
    id: making
    command: ["sh", "-c", 'rm "$1" && mkdir "$1"', "sh", test.folder + "/missing"]
    onExited: test.saved()
  }

  function saved() {
    const { work, lost } = loader.item
    lost.edited.connect(() => { had = had.concat([fileOf("home.ics").indexOf("SUMMARY:Planning") > 0]) })
    lost.addEvent({ title: "Next", start: hour(10), end: hour(11) })
    waiter.when(() => fileOf("missing/lost.ics").indexOf("SUMMARY:Next") > 0, "the next edit is written", () => {
      check(fileOf("missing/lost.ics").indexOf("SUMMARY:Kept") > 0, "with the one that could not be")
      had = []
      work.moveTo(lost, "Planning@test")
      waiter.when(() => fileOf("home.ics").indexOf("SUMMARY:Planning") < 0 && fileOf("home.ics") !== "", "an item moved leaves its calendar's file", () => {
        check(had.length === 1 && had[0] && fileOf("missing/lost.ics").indexOf("SUMMARY:Planning") > 0, "once it is in the other's")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
