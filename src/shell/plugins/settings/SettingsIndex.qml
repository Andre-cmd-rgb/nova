import QtQuick
import Quickshell
import Quickshell.Io
import "SettingsSearch.js" as Search

// What Settings' search looks through, read at the first search:
// search-index.json, which the build makes of the pages' QML
// (tools/settings-index), or that QML itself where there is none. The rows a
// view's command lists (Keyboard shortcuts') are added as it answers.
QtObject {
  id: settingsIndex

  // pages.json.
  property var pages: []

  readonly property string folder: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, ""))
  property var read: null
  property var asking: []

  // A command answered, and its rows were added.
  signal grew()

  // {pages, forms}, as SettingsSearch.find() takes it.
  function get() {
    if (read) return read
    let found = null
    try {
      found = JSON.parse(text("search-index.json"))
    } catch (none) {
      found = Search.index(pages, type => text(type + ".qml"))
    }
    file.path = ""
    const said = pages.map(page => page.label)
    for (const id in found.pages) for (const entry of found.pages[id]) said.push(entry.label, ...entry.words)
    read = { pages: found.pages, forms: Search.capitalised(said) }
    for (const id in found.commands) for (const command of found.commands[id]) asking.push({ page: id, command: command })
    ask()
    return read
  }

  // The text of a file of Settings' own, "" where it is not there.
  function text(name) {
    file.path = folder + name
    return file.text() || ""
  }

  function ask() {
    if (asking.length === 0) return
    lister.page = asking[0].page
    lister.command = ["timeout", "5"].concat(asking[0].command)
    asking = asking.slice(1)
    lister.running = true
  }

  property FileView file: FileView {
    blockAllReads: true
    printErrors: false
  }

  property Process lister: Process {
    property string page: ""
    stdout: StdioCollector { id: listed }
    onExited: {
      const rows = Search.rowsOf(listed.text)
      settingsIndex.read.pages[page] = (settingsIndex.read.pages[page] || []).concat(rows)
      settingsIndex.grew()
      settingsIndex.ask()
    }
  }
}
