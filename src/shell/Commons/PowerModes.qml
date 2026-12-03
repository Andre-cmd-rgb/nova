pragma Singleton
import QtQuick
import Quickshell.Io
import qs.Commons
import "PowerMode.js" as PowerMode

// The power modes on offer and the one in use, as the bar's battery panel,
// Battery Life and Settings → Performance show them: read here alone, once
// for them all, from `nova-power-profile list --active-state`
// (PowerMode.list), and set here alone, through `nova-power-profile set`. Each
// read them itself before, and parsed them its own way.
//
// Read only while something that shows them holds this (hold and release, or
// a ServiceHold): at the first hold, when one of them asks (refresh: as it
// opens, on its clock), after the battery service has put the mode back for
// a new power source, and after a mode is set. A mode chosen shows as chosen
// at once, in every place, and an answer read before it was set does not
// take it back; asked to set another while one is set, the last asked for
// is set after it.
//
// Each is named, and given its icon, by PowerMode.js, which name() and
// icon() hand on to a plugin that cannot import it beside its own file.
//
// Each power source has its mode (nova-power-profile), so the same modes are
// on offer plugged in and on battery, and the one in use changes sides with
// the power policy (PowerSource): the battery service puts the side's mode
// back, then has them read again. A computer without a battery is always at
// full power, and nova-power-profile offers it none. An answer of none, as
// one can be around a plug or while power-profiles-daemon starts again,
// keeps what is shown, but for one after a set that failed.
//
// `pluggedIn` says which side's mode the one in use is, for the words beside
// the choice.
QtObject {
  id: modes

  // power-profiles-daemon's names, in its order, and the one in use.
  property var names: []
  property string active: ""
  // Whether an answer has come since the first hold: until then, what is
  // offered is not known (Settings offers its Performance page meanwhile).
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

  // Asked while a read runs, it reads once more after it: the one running
  // may have begun before what it is asked for.
  property bool askedAgain: false

  // The sets asked for so far, and how many there were as the read running
  // began: a read begun before a set says the mode before it, and is not
  // taken for the one in use, however late it ends.
  property int sets: 0
  property int readFrom: 0
  // A set that failed: power-profiles-daemon gone, say. A read of nothing
  // after it means none are on offer, not one about to come back.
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

  // The mode asked for and not set yet, and whether one is being set.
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
