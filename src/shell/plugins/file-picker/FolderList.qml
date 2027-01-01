import QtQuick
import Quickshell.Io
import "FilePickerModel.js" as Model

// A folder's list for the file picker's window: its folders, then its files
// that pass the filter, in the order asked. A command reads it
// (FilePickerModel.js's LIST), and another says when something in it changes, so
// that nothing of the shell's waits for a disk. A line stays as it was read
// until a row shows it: 50,000 files are split into lines and no more.
Item {
  id: lister

  property string folder: "/"
  property var globs: []
  property bool hidden: false
  property int order: Model.BY_NAME
  property bool reversed: false
  // What was typed to find, in the names.
  property string typed: ""

  // Every line, and those that match.
  property var lines: []
  readonly property var rows: Model.matching(lines, typed)
  // "open"; "locked", one that may not be read; "gone"; "" until it is known.
  property string found: ""
  // It has more than was read.
  property bool cut: false

  signal read()

  // What the lines are of; another is read from nothing, a change in the same
  // one in its place.
  readonly property string wanted: JSON.stringify([folder, globs, hidden, order, reversed])
  onWantedChanged: Qt.callLater(start)
  Component.onCompleted: Qt.callLater(start)
  property string begun: ""
  property real since: 0

  function start() {
    if (begun === wanted) return
    begun = wanted
    lines = []
    found = ""
    refresh()
    watcher.running = false
    watcher.command = ["sh", "-c", Model.WATCH, "nova-folder-watch", folder]
    watcher.running = true
  }

  function refresh() {
    since = Date.now()
    reader.ask(Model.listing(folder, hidden, order, reversed, globs))
  }

  Asked {
    id: reader
    onAnswered: text => {
      const said = text.split("\0")
      said.pop()
      lister.found = said.shift() || "gone"
      lister.cut = said.length > Model.MOST
      lister.lines = lister.cut ? said.slice(0, Model.MOST) : said
      later.interval = Math.max(200, 4 * (Date.now() - lister.since))
      lister.read()
    }
  }

  Process {
    id: watcher
    stdout: SplitParser {
      // Not each write to a file that grows, but its end.
      onRead: line => { if (!/: changed$/.test(line)) later.start() }
    }
  }

  // Changes that come together are read once, and a large folder seldom.
  Timer {
    id: later
    onTriggered: lister.refresh()
  }
}
