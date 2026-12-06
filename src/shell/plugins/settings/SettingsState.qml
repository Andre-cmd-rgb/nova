import QtQuick
import Quickshell.Io
import qs.Commons
import "Asked.js" as Asked
import "StateSections.js" as Sections

// What Settings' window and the welcome show, and how they change it.
// `nova-settings state` fills <info>; a change is the same command the CLI
// offers (nova-theme set, nova battery limit, ...), run one at a time and in
// order, and the state is read again once the last is done, so what the
// window shows is what is set. A command that fails leaves its last line in
// <failure>. The whole state is read as the window opens; after a change,
// the sections of it the change can alter (StateSections.js), each
// command's together, in one read once the last is done.
//
// A change shows at once: what it sets (run's <changes>, by path in the
// state, "bar.transparent": true) is laid over what was read, so that a
// switch moves as it is clicked, not a command and a read later. It stays
// laid over until a read begun after its command was done comes back, which
// has it as it is; a read that fails keeps what is on screen, and says it
// could not read the settings, unless a change's failure is being said. A
// change whose command failed, or could not start, goes at once, with its
// failure said, and the read after has it as it is.
//
// The displays alone are read again (loadDisplays: `nova monitor list
// --json`) as Hyprland says they changed (DisplaysWatch), and when the
// Displays page asks. Between that and a read of the whole, the displays
// shown are the ones of the read begun last.
QtObject {
  id: settings

  // `info`, not `data`: `data` is QQuickItem's default property.
  readonly property var info: Asked.over(read, asked)
  property bool loaded: false
  property string failure: ""
  property bool reloadWanted: false
  property var queue: []

  // What the last read gave.
  property var read: ({})
  // The changes not read back yet: {number, path, value}, in the order asked.
  property var asked: []
  // The number of the last change asked, and of the last whose command is
  // done; and that, as the read under way began.
  property int numbered: 0
  property int done: 0
  property int readFrom: 0

  // The sections owed a read, as StateSections.js names them: [] none,
  // null the whole; and those the read under way reads.
  property var owed: []
  property var reading: null

  function load() {
    reread(null)
  }

  // Reads <sections> again (null: the whole), with any owed, or, while a
  // read runs, once it is done: that one may have begun before the change.
  function reread(sections) {
    owed = Sections.union(owed, sections)
    if (stateProc.running) reloadWanted = true
    else startRead()
  }

  // The reads of the displays alone begun; the one whose displays <read>
  // has; that count as the read of the whole under way began, and as the
  // one <read> has began. The read begun last wins.
  property int displaysAsked: 0
  property int displaysHad: 0
  property int wholeFrom: 0
  property int wholeHad: 0

  // Until the whole has been read once, a read is of the whole.
  function startRead() {
    reading = loaded ? owed : null
    if (reading !== null && reading.length === 0) return
    owed = []
    readFrom = done
    wholeFrom = displaysAsked
    stateProc.command = ["nova-settings", "state"].concat(reading || [])
    stateProc.heard = false
    stateProc.running = true
  }

  // Reads the displays again, or, while a read of them runs, once more after
  // it: that one may have begun before the change.
  function loadDisplays() {
    if (displaysProc.running) {
      displaysProc.owed = true
      return
    }
    displaysAsked += 1
    displaysProc.number = displaysAsked
    displaysProc.heard = false
    displaysProc.running = true
  }

  // A read of the displays is done: <text> is what it printed, null for one
  // that never started. One that gives nothing usable keeps what is shown.
  function displaysEnded(text, number) {
    var parsed = null
    try {
      parsed = JSON.parse(String(text))
    } catch (e) {
      // Kept as it was.
    }
    // A read of the whole begun after this one began has newer displays.
    if (parsed && typeof parsed === "object" && Array.isArray(parsed.displays) && number > wholeHad) {
      var next = {}
      for (var key in read) next[key] = read[key]
      next.displays = parsed
      read = next
      displaysHad = number
    }
    if (displaysProc.owed) {
      displaysProc.owed = false
      Qt.callLater(loadDisplays)
    }
  }

  readonly property string readFailure: "Could not read the settings."

  // The read is done: <text> is what it printed, null for one that never
  // started. A read of some sections lays them over the rest as last read.
  // Every change done before it began is in what it read, or in a read
  // before it: each one's sections are owed from its end to the next read.
  function readEnded(text) {
    var parsed = null
    try {
      parsed = JSON.parse(String(text))
    } catch (e) {
      // A truncated or empty read keeps what is on screen.
    }
    if (parsed && typeof parsed === "object") {
      asked = asked.filter(function (change) { return change.number > readFrom })
      if (reading === null || parsed.displays !== undefined) {
        // A read of the displays begun after this one began is newer.
        if (displaysHad > wholeFrom && read.displays !== undefined) parsed.displays = read.displays
        wholeHad = wholeFrom
      }
      read = reading === null ? parsed : Object.assign({}, read, parsed)
      loaded = true
      if (failure === readFailure) failure = ""
    } else {
      // Owed again, to be read with the next.
      owed = Sections.union(owed, reading)
      if (failure === "") failure = readFailure
    }
    if (reloadWanted) {
      reloadWanted = false
      startRead()
    }
  }

  // Runs <argv>; <changes>, if given, are what it sets, shown at once.
  function run(argv, changes) {
    failure = ""
    numbered += 1
    if (changes) {
      var more = asked.slice()
      for (var path in changes) more.push({ number: numbered, path: path, value: changes[path] })
      asked = more
    }
    var next = queue.slice()
    next.push({ argv: argv, number: numbered, sections: Sections.after(argv, changes) })
    queue = next
    pump()
  }

  function pump() {
    if (actionProc.running || queue.length === 0) return
    var next = queue.slice()
    var change = next.shift()
    actionProc.command = change.argv
    actionProc.number = change.number
    actionProc.sections = change.sections
    actionProc.over = false
    queue = next
    actionProc.running = true
  }

  // The change running is done: exited with <code>, or never started, with
  // <message> then.
  function finished(code, message) {
    var number = actionProc.number
    actionProc.over = true
    done = number
    if (code !== 0) {
      failure = message
      asked = asked.filter(function (change) { return change.number !== number })
    }
    owed = Sections.union(owed, actionProc.sections)
    if (queue.length > 0) pump()
    else reread([])
  }

  property Process stateProc: Process {
    // Whether this read was heard to exit: one that cannot start only
    // stops running.
    property bool heard: false
    command: ["nova-settings", "state"]
    stdout: StdioCollector {
      id: stateOutput
      waitForEnd: true
    }
    onExited: {
      heard = true
      settings.readEnded(stateOutput.text)
    }
    onRunningChanged: if (!running && !heard) {
      heard = true
      settings.readEnded(null)
    }
  }

  property Process displaysProc: Process {
    property int number: 0
    // Whether this read was heard to exit, and whether another is owed
    // after it.
    property bool heard: false
    property bool owed: false
    command: ["nova-monitor", "list", "--json"]
    stdout: StdioCollector {
      id: displaysOutput
      waitForEnd: true
    }
    onExited: {
      heard = true
      settings.displaysEnded(displaysOutput.text, number)
    }
    onRunningChanged: if (!running && !heard) {
      heard = true
      settings.displaysEnded(null, number)
    }
  }

  property Process actionProc: Process {
    property int number: 0
    // What it can alter, to read again once it is done (StateSections.js).
    property var sections: null
    // Whether the change running is done with: a command that cannot start
    // is never heard to exit, only to stop running.
    property bool over: true
    stderr: StdioCollector {
      id: actionErrors
      waitForEnd: true
    }
    onExited: function (exitCode) {
      settings.finished(exitCode, Util.failureText(actionErrors.text, "That did not work (exit " + exitCode + ")."))
    }
    onRunningChanged: {
      if (!running && !over) settings.finished(-1, "Could not run " + command[0] + ".")
    }
  }
}
