import QtQuick
import Quickshell.Io
import "KeysModel.js" as Model

// One external display's brightness, set over DDC/CI through
// nova-brightness-display-ddc. DDC/CI is slow: a reading or a change takes
// 0.1 to 0.5 s, and a display takes one command at a time. So one command
// runs at a time for a display, and a key never waits for it. While the level
// is known, a press moves it at once and the OSD shows it; the last level
// asked for is set as soon as the command before it has ended, however many
// presses came in between (a held key's steps too), so a burst of presses is
// one or two changes, never a queue of them.
//
// The level is known from the display's own answer, and trusted for ten
// seconds after it, as the display's buttons can move it too. After that,
// and before any answer, a press reads the display and steps from what it
// says, in one command; presses while that runs are taken once it answers,
// up to four of them, so that a key held through a slow first reading does
// not jump the level when it comes. A display that does not answer (no
// DDC/CI, or turned off in its menu) says so through unavailable(), and
// presses in the two seconds after start nothing. One that has answered has
// DDC/CI: a failure of its (a command lost on a busy bus, a monitor waking)
// is let pass once, and the next press reads it afresh; two in a row say so.
// What a command begun before a replug (forget()) says is the old monitor's,
// and is let go: its failure keeps no key off the new one.
// The helper gives a hung display five seconds; a command that runs past
// <limit> all the same is stopped with everything it started, and fails, so
// that a display is never left busy for good, nor its bus held.
QtObject {
  id: ddc

  // The display, as Hyprland names it (DP-5).
  property string monitor: ""
  // The level in percent: as the display last said or was set to, or as
  // last asked for; -1 while it is not known.
  property int level: -1
  // When the display last answered, in ms.
  property real answered: 0
  // A level asked for that no command has taken yet; -1 for none.
  property int wanted: -1
  // Keys pressed while the level is read, taken once it is.
  property var pending: []
  // When a command last failed, in ms, if that kept the keys off.
  property real failed: 0
  // Whether the display has answered since it was last forgotten, and the
  // failures since its last answer.
  property bool reached: false
  property int failures: 0
  // Which monitor the commands are for: forget() starts another, as a monitor
  // is replugged, and what a command begun before it says is the old
  // monitor's, no answer of this one's.
  property int era: 0
  // The most presses kept while the level is read.
  readonly property int most: 4
  readonly property int trusted: 10000
  readonly property int quiet: 2000
  // Longer than any command takes that ends: the helper's ten seconds for a
  // detect on NVIDIA's path, and five for a hung display after it.
  property int limit: 20000
  // Whether a command runs, or its answer is still to be taken. It is set
  // as the command is begun: a Process says it runs only once it has
  // started, a turn later, and presses can come before that.
  readonly property bool busy: proc.working

  // The level to show in the OSD.
  signal shown(int percent)
  // The display's brightness cannot be set from here.
  signal unavailable()

  // A brightness key (KeysModel.brightnessStep's names): whether a held one
  // has further to go.
  function press(key) {
    var now = Date.now()
    if (failed > 0 && now - failed < quiet) {
      unavailable()
      return false
    }
    if (level >= 0 && (busy || wanted >= 0 || now - answered < trusted)) {
      level = Model.brightnessStep(level, key)
      shown(level)
      set(level)
      return Model.brightnessMore(level, key)
    }
    if (busy) {
      if (pending.length < most) pending = pending.concat([key])
      return true
    }
    level = -1
    pending = []
    proc.begin("step", Model.ddcStep(key))
    return key !== "max" && key !== "min"
  }

  // What was known of the display goes, as it comes or goes: the next press
  // reads it afresh.
  function forget() {
    era++
    level = -1
    wanted = -1
    pending = []
    answered = 0
    failed = 0
    reached = false
    failures = 0
  }

  function set(percent) {
    wanted = percent
    if (!busy) next()
  }

  function next() {
    if (wanted < 0) return
    var percent = wanted
    wanted = -1
    proc.begin("set", percent + "%")
  }

  function ended(kind, code, printed, of) {
    if (of !== era) {
      // The old monitor's answer, a failure as it went most of all: it says
      // nothing and keeps no key off. Presses since are read afresh.
      var waiting = pending
      pending = []
      if (waiting.length > 0) {
        pending = waiting.slice(1)
        proc.begin("step", Model.ddcStep(waiting[0]))
      }
      return
    }
    var percent = parseInt(String(printed).trim(), 10)
    if (code !== 0 || isNaN(percent)) {
      level = -1
      wanted = -1
      pending = []
      failures++
      if (reached && failures < 2) return
      failed = Date.now()
      unavailable()
      return
    }
    failed = 0
    failures = 0
    reached = true
    answered = Date.now()
    if (kind === "step") {
      level = percent
      var keys = pending
      pending = []
      for (var i = 0; i < keys.length; i++) level = Model.brightnessStep(level, keys[i])
      shown(level)
      if (keys.length > 0) set(level)
      return
    }
    // A level asked for while this one was set is next.
    next()
  }

  // Its exit is read a turn after it stops running, once the exit has had
  // its say; one that never started (no helper) is a failure. Within it,
  // `command` is its own command line, so it is reached by its id.
  property Process command: Process {
    id: proc

    property string kind: ""
    property int era: 0
    property string printed: ""
    property int code: -1
    // From begin() until ended() has the answer.
    property bool working: false

    // Under timeout, which leads a process group of its own: at <limit> the
    // helper and all it started (its own timeout and ddcutil, kept in that
    // group) get TERM, and the helper KILL a second later. The helper's
    // timeout kills a ddcutil that does not end at the TERM. A KILL to the
    // helper alone would leave ddcutil holding the display's bus.
    function begin(kind, step) {
      proc.working = true
      proc.kind = kind
      proc.era = ddc.era
      proc.printed = ""
      proc.code = -1
      proc.command = ["timeout", "-k", "1", String(ddc.limit / 1000), "nova-brightness-display-ddc", ddc.monitor, step]
      proc.running = true
    }

    stdout: SplitParser {
      onRead: line => proc.printed += line + "\n"
    }
    onExited: function (code, status) {
      proc.code = status === 0 ? code : -1
    }
    onRunningChanged: if (!proc.running && proc.working) {
      Qt.callLater(function () {
        proc.working = false
        ddc.ended(proc.kind, proc.code, proc.printed, proc.era)
      })
    }
  }
}
