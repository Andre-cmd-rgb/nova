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
  // The system's time zone, which new events are written in.
  property string zone: ""
  property var root: Model.parse("")
  property var items: []
  property bool loaded: false
  property bool unreadable: false
  readonly property bool writable: loaded && !calendar.readOnly
  // A subscription's reminders are its publisher's, and not said.
  readonly property var options: ({ id: calendar.id, readOnly: !!calendar.readOnly, tasks: calendar.tasks !== false,
    reminders: calendar.kind !== "subscription" })
  onOptionsChanged: if (loaded) items = Model.items(root, options)

  // An edit is in the file, for the sync to send; or it could not be written.
  signal edited()
  signal unsaved()

  // The edits made, those made when the file was last asked for, and what was
  // last written: what is read before an edit has landed must not undo it.
  property int edits: 0
  property int seen: 0
  property string wrote: ""
  property bool writing: false
  property bool again: false
  property bool kept: true
  // What waits to hear whether the file has an edit: now, and next.
  property var asking: []
  property var waiting: []

  function read(text) {
    unreadable = text.trim() !== "" && !Model.isCalendar(text)
    if (unreadable) return
    wrote = ""
    root = Model.parse(text)
    items = Model.items(root, options)
    loaded = true
  }

  function look() {
    seen = edits
    file.reload()
  }

  function commit(then) {
    edits++
    items = Model.items(root, options)
    if (then) waiting = waiting.concat([then])
    if (writing) again = true
    else write()
  }

  function write() {
    writing = true
    again = false
    asking = waiting
    waiting = []
    wrote = Model.serialize(root)
    file.setText(wrote)
  }

  function written(saved) {
    var told = asking
    asking = []
    writing = false
    kept = saved
    if (saved) edited()
    else unsaved()
    told.forEach(function (then) { then(saved) })
    if (again && !writing) write()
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
    onLoaded: {
      var text = file.text()
      // While a change is not in the file, what the calendar has is newer.
      if (store.writing || !store.kept || (store.loaded && text === store.wrote)) return
      if (store.seen !== store.edits) store.look()
      else store.read(text)
    }
    // No file yet is an empty calendar, written at its first edit.
    onLoadFailed: function (error) {
      if (store.loaded) return
      if (error === FileViewError.FileNotFound) store.read("")
      else store.unreadable = true
    }
    onSaved: store.written(true)
    onSaveFailed: store.written(false)
  }
}
