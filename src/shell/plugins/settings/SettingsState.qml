import QtQuick
import Quickshell.Io
import qs.Commons
import "Asked.js" as Asked

// What Settings shows, and how it changes it. `nova-settings state` fills
// <info>; a change is a command run() is given, run one at a time and in
// order, and the state is read again once the last is done, so that what is
// shown is what is set.
//
// A change shows at once: what it sets is laid over what was read until a
// read begun after its command has it as it is. One that fails goes at once,
// and says why in <failure>.
QtObject {
  id: settings

  // The sections of the state to read; null for every one.
  property var sections: null
  // A file that keeps the last answer, shown until the first read is done;
  // "" for none.
  property string keep: ""

  // `info`, not `data`, which is an Item's own.
  readonly property var info: Asked.over(read, asked)
  // Whether a read has come back, with an answer or without.
  property bool loaded: false
  // Why the last change failed, and what run() was told asked for it.
  property string failure: ""
  property var failedAt: null
  // Why a section could not be read, by its name.
  property var unread: ({})

  property var read: ({})
  // The changes not read back yet: {number, path, value}, as they were asked.
  property var asked: []
  property var queue: []
  // The number of the last change asked, of the last whose command is done,
  // and of that one as the read under way began.
  property int numbered: 0
  property int done: 0
  property int readFrom: 0
  property bool again: false
  // When the last read began.
  property real readAt: 0
  // How long a change's command may take, in ms: it may ask for a password.
  property int patience: 120000
  // A change is still to be made, or a read to end. Cut off, half of it
  // would be made, and those behind it lost.
  readonly property bool changing: actionProc.change !== null || queue.length > 0
  readonly property bool busy: changing || stateProc.running

  onKeepChanged: {
    try {
      const kept = JSON.parse(keptFile.text())
      if (!loaded && kept && typeof kept === "object") read = kept
    } catch (none) {}
  }

  // Reads the sections, or reads them once more after the read under way,
  // which may have begun before what this is for.
  function load() {
    if (stateProc.running) {
      again = true
      return
    }
    again = false
    readAt = Date.now()
    readFrom = done
    stateProc.sections = sections
    stateProc.command = ["nova-settings", "state"].concat(sections || [])
    stateProc.heard = false
    stateProc.running = true
  }

  // The read is done; <text> is null where it never started.
  function readEnded(text) {
    const wanted = stateProc.sections
    let answer = null
    try {
      answer = JSON.parse(text)
    } catch (broken) {}
    const why = {}
    if (answer && typeof answer === "object") {
      Object.assign(why, answer.failed)
      delete answer.failed
      const now = Object.assign({}, read)
      for (const name in answer) if (answer[name] !== null) now[name] = answer[name]
      for (const name of wanted || []) if (answer[name] === undefined) why[name] = "nova-settings gave no answer"
      const has = path => answer[String(path).split(".")[0]] !== undefined
      asked = asked.filter(change => change.number > readFrom || !has(change.path))
      read = now
      if (keep !== "") keptFile.setText(JSON.stringify(now))
    } else {
      for (const name of wanted || ["settings"]) why[name] = "nova-settings gave no answer"
    }
    unread = why
    loaded = true
    if (again) load()
  }

  // Runs <argv>. <changes> is what it sets, by path in the state
  // ("bar.transparent"); <from>, what to say a failure at.
  function run(argv, changes, from) {
    failure = ""
    failedAt = null
    numbered += 1
    const more = []
    for (const path in changes || {}) more.push({ number: numbered, path: path, value: changes[path] })
    if (more.length) asked = asked.concat(more)
    queue = queue.concat([{ argv: argv, number: numbered, from: from || null }])
    pump()
  }

  function pump() {
    if (actionProc.running || queue.length === 0) return
    actionProc.change = queue[0]
    queue = queue.slice(1)
    actionProc.command = actionProc.change.argv
    actionProc.late = false
    waiting.restart()
    actionProc.running = true
  }

  // The change running is done; <why> it failed, "" when it did not.
  function finished(why) {
    const change = actionProc.change
    actionProc.change = null
    waiting.stop()
    done = change.number
    if (why !== "") {
      failedAt = change.from
      failure = why
      asked = asked.filter(one => one.number !== change.number)
    }
    if (queue.length > 0) pump()
    else load()
  }

  // One that hangs holds up every change behind it.
  property Timer waiting: Timer {
    interval: settings.patience
    onTriggered: {
      settings.actionProc.late = true
      settings.actionProc.signal(9)
    }
  }

  property FileView keptFile: FileView {
    path: settings.keep
    blockLoading: true
    printErrors: false
  }

  // A command that cannot start is never heard to exit, only to stop
  // running, here and below.
  property Process stateProc: Process {
    property bool heard: true
    property var sections: null
    stdout: StdioCollector { id: stateOutput }
    onExited: {
      heard = true
      settings.readEnded(stateOutput.text)
    }
    onRunningChanged: if (!running && !heard) {
      heard = true
      settings.readEnded(null)
    }
  }

  property Process actionProc: Process {
    property var change: null
    property bool late: false
    stderr: StdioCollector { id: actionErrors }
    onExited: code => settings.finished(late ? "That took too long, and was stopped. Try again."
      : code === 0 ? ""
      : Util.failureText(actionErrors.text, "That did not work. Try again."))
    onRunningChanged: if (!running && change) settings.finished("Could not run " + command[0] + ".")
  }
}
