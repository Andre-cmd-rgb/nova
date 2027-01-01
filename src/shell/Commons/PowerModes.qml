pragma Singleton
import QtQuick
import Quickshell.Io
import qs.Commons
import "PowerMode.js" as PowerMode

// The power modes on offer and the one in use, for the battery panel and
// Settings, from `nova-power-profile` (PowerMode.js names them). Read only while
// something holds this (hold, release or a ServiceHold), at the first hold and
// at refresh().
//
// A mode chosen shows at once, and an answer read before it was set does not
// take it back. An answer of none, as around a plug, keeps what is shown, but
// for one after a set that failed.
QtObject {
  id: modes

  // power-profiles-daemon's names, in its order.
  property var names: []
  property string active: ""
  property bool known: false

  property int holds: 0

  function name(mode) { return PowerMode.name(mode) }
  function icon(mode) { return PowerMode.icon(mode) }

  function hold(holder) {
    if (holds++ === 0) refresh()
  }

  function release(holder) {
    if (holds > 0) holds--
  }

  readonly property bool pluggedIn: !PowerSource.battery

  // Asked while a read runs, it reads once more after it.
  property bool askedAgain: false

  // The sets so far, and how many there were as the read under way began: one
  // begun before a set says the mode before it.
  property int sets: 0
  property int readFrom: 0
  // After a set that failed, an answer of none means none are on offer.
  property bool lostSet: false

  function refresh() {
    if (holds === 0) return
    if (reader.running) {
      askedAgain = true
    } else {
      readFrom = sets
      reader.running = true
    }
  }

  function take(text) {
    known = true
    var read = PowerMode.list(text)
    if (read.names.length === 0) {
      if (lostSet) {
        names = []
        active = ""
      }
      return
    }
    lostSet = false
    names = read.names
    if (!setting && readFrom === sets) active = read.active
  }

  property Process reader: Process {
    command: ["nova-power-profile", "list", "--active-state"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: modes.take(text)
    }
    onExited: {
      modes.known = true
      if (!modes.askedAgain) return
      modes.askedAgain = false
      Qt.callLater(modes.refresh)
    }
  }

  // The mode asked for and not set yet.
  property string wanted: ""
  readonly property bool setting: setter.running || wanted !== ""

  function set(name) {
    if (!name) return
    wanted = String(name)
    active = wanted
    sets++
    if (!setter.running) next()
  }

  function next() {
    setter.command = ["nova-power-profile", "set", wanted]
    wanted = ""
    setter.running = true
  }

  property Process setter: Process {
    onExited: (exitCode, exitStatus) => {
      if (exitCode !== 0) modes.lostSet = true
      if (modes.wanted !== "") modes.next()
      else modes.refresh()
    }
  }
}
