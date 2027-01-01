import QtQuick
import Quickshell.Io
import "KeysModel.js" as Model

// A monitor's brightness, over DDC/CI. A command takes a monitor 0.1 to 0.5 s
// and it takes one at a time, so a key never waits for one: with the level
// known a press moves it at once, and the last level asked for is set as the
// command before it ends. A held key is two or three commands, not forty.
//
// The level is the monitor's own answer. Its buttons can move it too, so a
// press a minute after the last reads it first; up to four presses wait for
// that, so that a key held through a slow answer does not jump.
QtObject {
  id: ddc

  // The monitor, as Hyprland names it (DP-5).
  property string monitor: ""
  property int level: -1
  // Whether it can be set from here, as far as is known.
  readonly property bool reachable: failed === 0

  signal shown(int percent)
  signal unavailable()

  // The programs, which the tests stand in for.
  property string helper: "nova-brightness-display-ddc"
  property string ddcutil: "ddcutil"

  // Its bus, its range and whether that runs backwards, once it has answered.
  property var found: null
  property real answered: 0
  property real failed: 0
  property int wanted: -1
  property var pending: []
  property bool busy: false

  // A monitor with no DDC/CI is left alone for a minute, as finding that out
  // can take ten seconds; one that has answered, for a moment. Times ahead of
  // now are from before the clock was set back, and long ago.
  readonly property int quiet: found ? 2000 : 60000

  function press(key) {
    const now = Date.now()
    if (level >= 0 && (busy || Math.abs(now - answered) < 60000)) {
      set(Model.brightnessStep(level, key))
      shown(level)
      return Model.brightnessMore(level, key)
    }
    if (failed > 0 && Math.abs(now - failed) < quiet) {
      unavailable()
      return false
    }
    if (pending.length < 4) pending = pending.concat([key])
    read()
    return key !== "max" && key !== "min"
  }

  function set(percent) {
    level = percent
    wanted = percent
    if (found) next()
    else read()
  }

  function read() {
    if (busy || failed > 0 && Math.abs(Date.now() - failed) < quiet) return
    begin([helper, monitor].concat(found ? [String(found.bus)] : []), takeReading)
  }

  function next() {
    if (busy || wanted < 0 || !found) return
    const raw = Math.round(wanted * found.max / 100)
    wanted = -1
    begin(["timeout", "-k", "1", "5", ddcutil, "--skip-ddc-checks", "--bus", String(found.bus), "--noverify",
      "setvcp", "10", String(found.reversed ? found.max - raw : raw)], takeSet)
  }

  function takeReading(ok, text) {
    const answer = ok ? Model.ddcAnswer(text) : null
    const keys = pending
    pending = []
    if (!answer) {
      level = wanted = -1
      failed = Date.now()
      if (keys.length > 0) unavailable()
      return
    }
    found = answer
    failed = 0
    answered = Date.now()
    level = wanted >= 0 ? wanted : answer.percent
    if (keys.length > 0) {
      wanted = level = keys.reduce(Model.brightnessStep, level)
      shown(level)
    }
    next()
  }

  // A change that was lost (a busy bus, a monitor waking): read afresh at the
  // next press.
  function takeSet(ok) {
    answered = ok ? Date.now() : 0
    if (!ok && wanted < 0) level = -1
    next()
  }

  // <then>(ok, text) once the command has ended, or could not start, which
  // onExited never hears of.
  function begin(command, then) {
    busy = true
    proc.done = then
    proc.ok = false
    proc.command = command
    proc.running = true
  }

  property Process proc: Process {
    property var done: null
    property bool ok: false
    stdout: StdioCollector { id: said }
    onExited: code => ok = code === 0
    onRunningChanged: if (!running && ddc.busy) Qt.callLater(ended)

    function ended() {
      ddc.busy = false
      done(ok, said.text)
    }
  }
}
