import QtQuick
import Quickshell
import Quickshell.Io
import "SettingsSearch.js" as Search
import "../menu/MenuModel.js" as MenuModel

// What Settings' search looks through (SettingsSearch.js): every page's
// sections and rows, and each page's other words, from the menu's files. The
// pages' sections and rows are read from Settings' own QML ahead of time,
// not as Settings runs: tools/settings-index writes them to
// search-index.json, committed beside this file, which is read here. Read
// once, the first time it is asked for (a moment after Settings opens, or at
// a search's first key), and kept while Settings is: nothing is read while
// Settings is closed, when it is not loaded. A page that names a command for
// its rows (searchCommand) has it run then, once, and its rows added as it
// answers (grew()), unless its view has run it already and handed its answer
// over (told(): Keyboard Shortcuts' list). It runs under coreutils' timeout,
// in a process group of its own: one that has not answered in <patience> is
// stopped, with whatever it started, and so is one still running when
// Settings unloads.
//
// Should the pages not read (search-index.json missing or broken), the
// search finds the pages by their names and other words alone, and says
// so once.
QtObject {
  id: settingsIndex

  // Settings' QML: this file's folder.
  readonly property string folder: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, ""))
  // Nova's menu file, and the user's laid over it, as the menu reads them.
  property string menuFile: Quickshell.env("NOVA_PATH") + "/default/menu.jsonc"
  property string userMenuFile: Quickshell.env("HOME") + "/.config/nova/menu.jsonc"
  // What reads the pages, { pages, commands } as SettingsSearch.index()
  // gives them: search-index.json, read; a test swaps it for one that
  // fails.
  property var reader: () => JSON.parse(settingsIndex.text(settingsIndex.folder + "search-index.json"))

  // How long the reading took, in milliseconds; 0 until it is read.
  property int took: 0
  // Why the pages did not read, "" when they did.
  property string failure: ""

  // { pages, keywords, forms }, as SettingsSearch.find() takes it; null
  // until it is asked for.
  property var read: null

  // How long a page's command may take to answer, in milliseconds.
  property int patience: 5000

  // A page's command answered, and its rows were added.
  signal grew()

  // Settings unloading stops a command still running, with whatever it
  // started: TERM to its process group (timeout's), as Quickshell's own
  // stop of a Process it destroys reaches the one process alone.
  Component.onDestruction: {
    if (lister.running && lister.processId) Quickshell.execDetached(["kill", "-TERM", "--", "-" + lister.processId])
  }

  function get() {
    if (read) return read
    const started = Date.now()
    let catalog = null
    try {
      catalog = MenuModel.catalogOf(MenuModel.readMenuFile(text(menuFile)), MenuModel.readMenuFile(text(userMenuFile)))
    } catch (notRead) {
      catalog = null
    }
    let found = { pages: {}, commands: {} }
    try {
      found = reader()
      if (!found || typeof found.pages !== "object" || !found.pages) throw new Error("no pages in " + folder + "search-index.json")
    } catch (error) {
      found = { pages: {}, commands: {} }
      failure = String(error)
      console.warn("Settings' search could not read the pages, and finds them by their names alone: " + failure)
    }
    file.path = ""
    const labels = catalog ? Array.from(catalog.items.values()).map(item => item.label) : []
    for (const id in found.pages) for (const entry of found.pages[id]) labels.push(entry.label, ...entry.words)
    read = { pages: found.pages, keywords: catalog ? Search.keywordsOf(catalog) : {}, forms: Search.capitalised(labels) }
    took = Math.max(1, Date.now() - started)
    // A command a view has answered already is not run again: its rows
    // are there from the start.
    for (const id in found.commands || {}) for (const command of found.commands[id]) {
      const answer = answers[JSON.stringify(command)]
      if (answer === undefined) asking.push({ page: id, command: command })
      else read.pages[id] = (read.pages[id] || []).concat(Search.rowsOf(answer))
    }
    ask()
    return read
  }

  // What the views heard their commands answer, by the command (as JSON).
  property var answers: ({})

  // A view that runs its page's command itself (searchCommand: Keyboard
  // Shortcuts' list, as the page shows it) hands its answer here: the
  // search takes its rows from it, rather than run the command again. One
  // running already for the search is left to answer for itself, and a
  // view's later answers (the list read again after a change) are not
  // taken: a shortcut added on the page is searchable from the next open,
  // as it was when the search ran once per open.
  function told(command, answer) {
    const key = JSON.stringify(command)
    if (answers[key] !== undefined) return
    answers[key] = String(answer)
    const waiting = asking.findIndex(next => JSON.stringify(next.command) === key)
    if (waiting >= 0) add(asking.splice(waiting, 1)[0].page, answers[key])
  }

  // <answer>'s rows (SettingsSearch.rowsOf()) added to <page>.
  function add(page, answer) {
    const rows = Search.rowsOf(answer)
    if (rows.length > 0 && read) {
      read.pages[page] = (read.pages[page] || []).concat(rows)
      grew()
    }
  }

  // A file's text, "" for one that is not there.
  function text(path) {
    file.path = path
    return file.text() || ""
  }

  property FileView file: FileView {
    blockAllReads: true
    printErrors: false
  }

  // The pages' commands still to run, one at a time.
  property var asking: []

  function ask() {
    if (lister.running || asking.length === 0) return
    const next = asking.shift()
    lister.page = next.page
    lister.heard = false
    // timeout leads a process group of its own, the command and whatever it
    // starts in it: TERM to the whole group at <patience>, KILL a second
    // later. Settings unloading sends TERM to that group itself
    // (onDestruction), as Quickshell stops timeout alone.
    lister.command = ["timeout", "-k", "1", String(patience / 1000)].concat(next.command)
    lister.running = true
  }

  property Process lister: Process {
    property string page: ""
    // Whether it was heard to exit: one that cannot start only stops
    // running, and the next is asked all the same.
    property bool heard: true
    stdout: StdioCollector {
      id: listed
      waitForEnd: true
    }
    onExited: function (code) {
      heard = true
      if (code === 0) settingsIndex.add(page, listed.text)
      settingsIndex.ask()
    }
    onRunningChanged: if (!running && !heard) {
      heard = true
      settingsIndex.ask()
    }
  }
}
