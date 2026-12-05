import QtQuick
import Quickshell.Io
import "FilePickerModel.js" as Model

// A folder's list for the file picker's window (Picker.qml): its folders,
// then its files that pass the filter's globs, in the order asked, each
// with its size, its time and whether it is a link.
//
// The folder is read off the shell's thread, and nothing of the shell's
// waits for the read: a command reads it (Model.LIST: find, head and sort),
// and what it says is taken in here a few milliseconds at a time, the
// clock read after each step, so that the shell draws and answers in
// between. Qt's FolderListModel, the list before, read in a thread of its
// own holding a lock that its setters, its end and its watcher's word of a
// change, on the shell's thread, all wait for: a file made in the folder
// while it read held the shell as long as the read took (2.4 to 5.9 s on
// names made slow to match an app's globs), and a list ended as soon as it
// was made 3.7 to 9.7 s (recheck181).
//
// A new folder, filter, hidden-files switch or order is read anew, and the
// read before is killed with every command of it: one read at a time,
// ended with the window too. Another command (Model.WATCH) looks at the
// folder once a second and says when a file has been made, removed or
// renamed in it; the folder is then read again, and the rows that are the
// same are kept, so that the place in the list stays. A file whose size or
// time changes in place shows it at the next read. A folder with more than
// Model.MOST entries is read as far as that (cut).
Item {
  id: lister

  // The orders, as Qt's FolderListModel numbered them.
  enum Order {
    Name = 1,
    Time = 2,
    Size = 3
  }

  property string folder: "/"
  property var globs: []
  property bool hidden: false
  property int order: FolderList.Name
  property bool reversed: false

  // The rows, each with fileName, filePath, fileIsDir, fileIsLink,
  // fileSize, fileModified (milliseconds since 1970) and fileSuffix.
  readonly property ListModel rows: ListModel {}
  readonly property int count: rows.count
  // Read anew, and its rows not all there yet.
  property bool loading: true
  // The folder had more entries than were read.
  property bool cut: false
  // A command reading the folder, for a test to see.
  readonly property bool reading: reader.running

  // Every row of a read is in.
  signal read()

  // The number of the read under way, and of the watch: what an older one
  // says, killed or not, is not taken in.
  property int number: 0
  property int watchNumber: 0
  property string watched: ""
  property string settings: ""
  // The folder's stamp as the last read began, the watch's last word, and
  // that word as the read began.
  property string stamp: ""
  property string heard: ""
  property string heardBefore: ""
  // The read being taken in: its lines, how far, its rows that pass, and
  // how they go into <rows>.
  property var work: null
  property var test: null
  // The rows as the last read left them, each <rows>' own in order, kept
  // in step with it: what the next read's merge() compares with, rather
  // than asking <rows> for each.
  property var shown: []

  readonly property string wanted: JSON.stringify([folder, globs, hidden, order, reversed])
  onWantedChanged: Qt.callLater(start)
  Component.onCompleted: Qt.callLater(start)

  function start() {
    if (wanted === settings) return
    settings = wanted
    test = Model.globTest(globs)
    work = null
    rows.clear()
    shown = []
    cut = false
    loading = true
    if (watched !== folder) watch()
    readNow()
  }

  // Reads the folder again, keeping the rows that stay: after the window
  // made a folder in it.
  function refresh() {
    if (settings !== "") readNow()
  }

  function readNow() {
    number++
    // A read cut short leaves <rows> part new and part old.
    var w = work
    if (w !== null) shown = w.append ? w.out.slice(0, w.appended) : w.out.slice(0, w.i).concat(w.old.slice(w.o))
    work = null
    stepper.stop()
    heardBefore = heard
    reader.running = false
    reader.command = ["nice", "-n", "10", "sh", "-c", Model.LIST, "nova-folder-list", String(number), folder,
      hidden ? "1" : "0", Model.sortKeys(order, reversed), String(Model.MOST + 1)]
    reader.running = true
  }

  function watch() {
    watched = folder
    watchNumber++
    heard = ""
    watcher.running = false
    watcher.command = ["sh", "-c", Model.WATCH, "nova-folder-watch", String(watchNumber), folder]
    watcher.running = true
  }

  function changed(line) {
    var space = line.indexOf(" ")
    if (space < 0 || line.slice(0, space) !== String(watchNumber)) return
    heard = line.slice(space + 1)
    if (!reader.running && work === null && heard !== stamp) readNow()
  }

  function took(text) {
    var lines = String(text).split("\0")
    var first = lines[0]
    var space = first.indexOf(" ")
    if (space < 0 || first.slice(0, space) !== String(number)) return
    stamp = first.slice(space + 1)
    lines.pop()
    cut = lines.length - 1 > Model.MOST
    work = {
      lines: lines, at: 1, end: Math.min(lines.length, Model.MOST + 1), out: [],
      // Into an empty list the rows go at the end as they come; else the
      // list is brought to the new rows one change at a time (merge()).
      append: rows.count === 0, appended: 0,
      old: shown, index: Object.create(null), indexed: 0, i: 0, o: 0
    }
    step()
  }

  // A few milliseconds of taking a read in, then a turn for the rest of
  // the shell.
  Timer {
    id: stepper
    interval: 0
    onTriggered: lister.step()
  }

  function step() {
    var w = work
    if (w === null) return
    var until = Date.now() + 8
    while (w.at < w.end) {
      const row = Model.entry(w.lines[w.at++], folder)
      if (row !== null && (row.fileIsDir || test(row.fileName))) w.out.push(row)
      if (Date.now() > until) break
    }
    if (w.append && w.out.length > w.appended) {
      rows.append(w.out.slice(w.appended))
      w.appended = w.out.length
    }
    if (w.at < w.end || (!w.append && !merge(w, until))) {
      stepper.start()
      return
    }
    work = null
    shown = w.out
    loading = false
    read()
    if (heard !== heardBefore && heard !== stamp) readNow()
  }

  // Brings <rows> some way to the read's rows, in order: a row gone, or met
  // again after its new place, is removed; a new one is put in; the same
  // one is kept, its size and time made the new ones. True once done. The
  // rows from w.i on are still the old ones, w.old's from w.o on, so that
  // nothing is asked of <rows>. The read's paths are found in a plain
  // object, made a slice at a time: Qt's JavaScript looks a Map's keys up
  // one by one, and one of 60,000 paths held the shell 7 s (recheck193). A
  // path begins with "/", so none is "__proto__". The clock is read after
  // each step, a row passed over as gone too.
  function merge(w, until) {
    while (w.indexed < w.out.length) {
      w.index[w.out[w.indexed].filePath] = w.indexed
      w.indexed++
      if (Date.now() > until) return false
    }
    const old = w.old
    while (w.i < w.out.length) {
      let gone = 0
      let late = false
      while (w.o + gone < old.length) {
        const at = w.index[old[w.o + gone].filePath]
        if (at !== undefined && at >= w.i) break
        gone++
        if (Date.now() > until) {
          late = true
          break
        }
      }
      if (gone > 0) {
        rows.remove(w.i, gone)
        w.o += gone
      }
      if (late) return false
      const row = w.out[w.i]
      const was = w.o < old.length ? old[w.o] : null
      if (was !== null && was.filePath === row.filePath) {
        if (was.fileSize !== row.fileSize || was.fileModified !== row.fileModified
          || was.fileIsDir !== row.fileIsDir || was.fileIsLink !== row.fileIsLink)
          rows.set(w.i, row)
        w.o++
      } else {
        rows.insert(w.i, row)
      }
      w.i++
      if (Date.now() > until) return false
    }
    if (w.o < old.length) rows.remove(w.i, old.length - w.o)
    w.o = old.length
    return true
  }

  Process {
    id: reader
    stdout: StdioCollector {
      onStreamFinished: lister.took(text)
    }
  }

  Process {
    id: watcher
    stdout: SplitParser {
      onRead: data => lister.changed(data)
    }
  }
}
