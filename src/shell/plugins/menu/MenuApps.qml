import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

// The computer's apps, as nova-app-library (src/shell/app-library) reads
// them: read as the shell starts and again after each change of a folder apps
// come from, never as the menu opens. Quickshell's own list of entries is not
// used: it watches only the folders there as the shell starts, so that the
// first Flatpak installed would not show.
Item {
  id: library

  // The shell, whose OSD shows a launch slow to show.
  property var shell: null

  // By name: { id, name, line, icon, words, run }.
  property var apps: []
  // Icon name to file. Each change is a new object, so that every binding on
  // iconSource() reads it again.
  property var iconFiles: ({})
  // The entries that ask for the discrete GPU, as { id: true }.
  property var prefersDiscrete: ({})

  // What to draw for an entry's Icon: a URL as it is, a path as a URL, a name
  // as the file found for it, or "", which is drawn as the app's initial.
  function iconSource(icon) {
    const name = String(icon || "")
    if (/^(file|image):\/\//.test(name)) return name
    if (name[0] === "/") return Util.fileUrl(name)
    return Object.prototype.hasOwnProperty.call(iconFiles, name) ? Util.fileUrl(iconFiles[name]) : ""
  }

  function launch(app) {
    launched.begin(app.label)
    Quickshell.execDetached(app.run)
  }

  // Whether the app can be removed from here: one with a desktop entry. A game
  // is Steam's to remove, an AppImage a file.
  function removable(id) {
    return !String(id).includes(":")
  }

  function remove(id, name) {
    Util.execArgv(["nova-remove-launcher-entry", id, name])
  }

  // ------------------------------------------------------------- the reading

  // (A test sets its own.)
  property string scanner: Quickshell.env("NOVA_PATH") + "/shell/services/app-library"
  property string answer: ""
  property bool unread: true
  property var watched: []

  Process {
    id: scan
    // Asked for while it runs, it runs once more: it may have read the folder
    // before the change.
    property bool again: false
    running: true
    command: [library.scanner, [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP")].filter(Boolean).join(":")]
    stdout: StdioCollector {}
    onExited: code => {
      if (code === 0) library.take(stdout.text)
      if (again) Qt.callLater(() => scan.running = true)
      again = false
    }
    // A turn later: one that never started has no exit.
    onRunningChanged: if (!running) Qt.callLater(() => library.unread = false)
  }

  function take(text) {
    if (text === answer) return
    try {
      const read = JSON.parse(text)
      iconFiles = read.icons
      const discrete = {}
      for (const id of read.discrete) discrete[id] = true
      prefersDiscrete = discrete
      // The same paths keep their watches.
      if (JSON.stringify(read.watch) !== JSON.stringify(watched)) watched = read.watch
      apps = read.apps
      answer = text
    } catch (broken) {
      console.warn("nova-app-library gave no answer: " + broken)
    }
  }

  // An install changes many files at once, and writes the icons after the
  // entries: read a moment after the last change, and once more later.
  function changed() {
    soon.restart()
    later.restart()
  }

  function read() {
    if (scan.running) scan.again = true
    else scan.running = true
  }

  Timer { id: soon; interval: 400; onTriggered: library.read() }
  Timer { id: later; interval: 8000; onTriggered: library.read() }

  Variants {
    model: library.watched
    delegate: FileView {
      required property string modelData
      path: modelData
      preload: false
      watchChanges: true
      printErrors: false
      onFileChanged: library.changed()
    }
  }

  // --------------------------------------------------------- a slow launch

  // Says that an app is starting when two seconds have brought no window and
  // no focus, until one comes, or for a quarter of a minute.
  QtObject {
    id: launched

    property string name: ""
    property int windows: 0
    property var focus: null
    property bool shown: false

    function begin(name) {
      launched.name = name
      windows = ToplevelManager.toplevels.values.length
      focus = ToplevelManager.activeToplevel
      wait.restart()
    }

    function look() {
      if (!wait.running && !shown) return
      if (ToplevelManager.toplevels.values.length > windows || ToplevelManager.activeToplevel !== focus) end()
    }

    function end() {
      wait.stop()
      enough.stop()
      if (shown && library.shell) library.shell.hide("nova.osd")
      shown = false
    }
  }

  Timer {
    id: wait
    interval: 2000
    onTriggered: {
      if (!library.shell) return
      launched.shown = true
      library.shell.summon("nova.osd", JSON.stringify({ icon: "󱓞", message: "Opening " + launched.name + "…", duration: 0 }))
      enough.restart()
    }
  }

  Timer { id: enough; interval: 13000; onTriggered: launched.end() }

  Connections {
    target: ToplevelManager.toplevels
    function onValuesChanged() { launched.look() }
  }

  Connections {
    target: ToplevelManager
    function onActiveToplevelChanged() { launched.look() }
  }
}
