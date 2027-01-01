import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// One calendar's file, read whole and written whole after each edit: this
// computer's, or an account's or a subscription's beside it, which
// nova-calendar-sync keeps in step with the server. A file that is there but
// cannot be read, or holds no calendar, takes no edits: the first would
// replace everything in it.
Item {
  id: store

  // The calendar's entry in the list (Calendars.qml).
  property var calendar: ({ id: "local", kind: "local", file: "calendar.ics", readOnly: false, tasks: true })
  readonly property string folder: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/nova/calendar"
  // The system's time zone, which new events are written in. The days and the
  // times with no zone are its own: read again when it is another.
  property string zone: ""
  property string placedIn: ""
  onZoneChanged: {
    var moved = placedIn !== ""
    placedIn = zone
    if (!loaded) return
    if (moved) place()
    else findLacking()
  }
  // The zones known from the system (Calendars.qml), and those the file names
  // that are in neither: an event is at its hour in its own zone, wherever
  // the computer is now.
  property var zones: ({})
  property var lacking: []
  onZonesChanged: if (lacking.length > 0) place()
  property var root: Model.parse("")
  property var items: []
  property bool loaded: false
  property bool unreadable: false
  readonly property bool writable: loaded && !unreadable && !calendar.readOnly
  // A subscription's reminders are its publisher's, and not said.
  readonly property var options: ({ id: calendar.id, readOnly: !!calendar.readOnly, tasks: calendar.tasks !== false,
    reminders: calendar.kind !== "subscription" })
  onOptionsChanged: if (loaded) items = Model.items(root, options)

  // An edit is in the file, for the sync to send; or it could not be written.
  signal edited()
  signal unsaved()

  // What the file is asked for: "read", "write", "check" (read back once it
  // is written) or nothing. One thing at a time: a FileView drops a read
  // asked for during another or a write, and a write asked for as it says the
  // last one is done; and it says "saved" too where the new file could not
  // take the old one's place.
  property string step: "read"
  // To do next: an edit to write, a change of the file to read.
  property bool dirty: false
  property bool changed: false
  // What the file had when last read; what this calendar wrote last; and
  // whether that got there.
  property string held: ""
  property string wrote: ""
  property bool kept: true
  // What waits to hear whether the file has an edit: now, and next.
  property var asking: []
  property var waiting: []

  function read(text) {
    unreadable = text.trim() !== "" && !Model.isCalendar(text)
    if (unreadable) return
    wrote = ""
    root = Model.parse(text)
    place()
    loaded = true
  }

  function place() {
    root.known = zones
    root.zones = null
    items = Model.items(root, options)
    findLacking()
  }

  function findLacking() {
    lacking = zone === "" ? [] : Model.lackingZones(root, zone)
  }

  function look() {
    changed = true
    next()
  }

  function commit(then) {
    items = Model.items(root, options)
    if (then) waiting = waiting.concat([then])
    dirty = true
    next()
  }

  function next() {
    if (step !== "") return
    if (dirty) write()
    else if (changed) ask("read")
  }

  function ask(what) {
    step = what
    changed = false
    file.reload()
  }

  function write() {
    dirty = false
    asking = waiting
    waiting = []
    wrote = Model.serialize(root)
    // A FileView does nothing, and says nothing, for the text it has.
    if (wrote === held) {
      landed(true)
      return next()
    }
    step = "write"
    file.setText(wrote)
  }

  function landed(saved) {
    var told = asking
    asking = []
    kept = saved
    if (saved) edited()
    else unsaved()
    told.forEach(function (then) { then(saved) })
  }

  function failed() {
    ask("read")
    landed(false)
  }

  // The file's <text>; none where there is no file (<missing>), or it cannot
  // be read.
  function found(text, missing) {
    var before = held
    var checked = step === "check"
    step = ""
    held = text || ""
    if (checked) landed(text !== null && text !== before)
    if (!loaded && text === null) {
      if (missing) read("")
      else unreadable = true
    }
    // An edit not in the file is newer than what the file has.
    if (text !== null && step === "" && !dirty && kept && !(loaded && text === wrote)) read(text)
    next()
  }

  // Makes <change> and writes it; what <change> gives, or false for none.
  function edit(change, then) {
    var made = writable && change(root)
    if (made) commit(then)
    return made
  }

  function addEvent(fields) {
    return edit(function (r) { return Model.addEvent(r, fields, Date.now(), zone) }) || ""
  }

  function updateEvent(uid, instance, fields, scope) {
    return edit(function (r) { return Model.updateEvent(r, uid, instance, fields, scope, Date.now(), zone) })
  }

  function deleteEvent(uid, instance, scope) {
    return edit(function (r) { return Model.deleteEvent(r, uid, instance, scope, Date.now(), zone) })
  }

  function addTask(fields) {
    return edit(function (r) { return Model.addTask(r, fields, Date.now(), zone) }) || ""
  }

  function updateTask(uid, fields) {
    return edit(function (r) { return Model.updateTask(r, uid, fields, Date.now(), zone) })
  }

  function moveTask(uid, day) {
    return edit(function (r) { return Model.moveTask(r, uid, day, Date.now(), zone) })
  }

  function deleteTask(uid) {
    return edit(function (r) { return Model.deleteTask(r, uid) })
  }

  // An item into <other>, every time of it. It leaves this file only once it
  // is in the other's: a crash between the two leaves it in both, not in none.
  function moveTo(other, uid) {
    if (!writable || !other.writable) return false
    var text = Model.take(root, uid)
    items = Model.items(root, options)
    return text !== "" && other.edit(function (r) { return Model.put(r, text) }, function (saved) {
      if (saved) {
        store.edit(function (r) { Model.take(r, uid); return true })
        return
      }
      Model.take(other.root, uid)
      other.items = Model.items(other.root, other.options)
      Model.put(store.root, text)
      store.items = Model.items(store.root, store.options)
    })
  }

  FileView {
    id: file
    path: store.folder + "/" + store.calendar.file
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onFileChanged: store.look()
    // Once the FileView is done with what it tells of.
    onLoaded: Qt.callLater(store.found, file.text(), false)
    onLoadFailed: function (error) { Qt.callLater(store.found, null, error === FileViewError.FileNotFound) }
    onSaved: Qt.callLater(store.ask, "check")
    onSaveFailed: Qt.callLater(store.failed)
  }
}
