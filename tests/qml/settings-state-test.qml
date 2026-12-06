// stub: bin/nova-settings nova-settings
// stub: bin/nova-hyprland-toggle record
// stub: bin/nova-battery-limit record
// stub: bin/nova-screentime record
// stub: bin/nova-locale record
// warns: Process failed to start, likely because the binary could not be found. Command: QList("nova-no-such-command")
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings

// What Settings shows while a change runs: what the change sets, at once,
// laid over what was read, and the rest of the state the very objects read;
// what was read again once its command is done, which for a command that
// failed is the state as it was, its failure said; a change still shown
// when a read that began before its command was done comes back; a command
// that cannot start, said, and the changes after it run all the same; and
// a read that fails, which keeps a change that took and not one that failed,
// and says so unless a change's failure is said. Then by section: the whole
// is read as Settings opens; after a change, the sections it can alter
// (StateSections.js), those of changes run one after another together, in
// one read; Screen Time switched on reads the bar again, which it is put on;
// a command not known there reads the whole; and a read that fails leaves
// its sections owed, read with the next.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Waits for <done> to hold, then calls <then>; fails <what> after 5 s.
  function when(done, then, what) {
    waiter.done = done
    waiter.then = then
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }

  Timer {
    id: waiter
    property var done: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  FileView {
    id: stateFile
    path: test.home + "/settings-state.json"
    printErrors: false
    blockWrites: true
  }

  Settings.SettingsState { id: state }

  readonly property string first: JSON.stringify({ bar: { transparent: false, centerAnchor: "nova.clock" }, lock: { seconds: 300 } })

  // Nothing running, nothing waiting, nothing laid over.
  function settled() {
    return !state.actionProc.running && !state.stateProc.running && state.queue.length === 0 && state.asked.length === 0
  }

  function begin() {
    stateFile.setText(first)
    state.load()
    when(() => state.loaded, shownAtOnce, "the state is read")
  }

  function shownAtOnce() {
    same(state.info.bar.transparent, false, "read: the bar is solid")
    const lock = state.read.lock
    state.run(["sh", "-c", "sleep 0.3"], { "bar.transparent": true })
    same(state.info.bar.transparent, true, "a change is shown at once, before its command has run")
    same(state.info.bar.centerAnchor, "nova.clock", "what it does not set is as read")
    check(state.info.lock === lock, "the rest of the state is the very object read")
    same(state.read.bar.transparent, false, "what was read stays as read")
    when(settled, readBack, "the change runs and the state is read again")
  }

  function readBack() {
    // The command set nothing: what is shown is the state as read.
    same(state.info.bar.transparent, false, "once read again, what is shown is what is set")
    same(state.failure, "", "no failure")
    state.run(["sh", "-c", "echo 'nova-idle-lock: the lock could not be set' >&2; exit 1"], { "lock.seconds": 0 })
    same(state.info.lock.seconds, 0, "a change that will fail is shown at once too")
    when(settled, failed, "the failing change runs and the state is read again")
  }

  function failed() {
    same(state.info.lock.seconds, 300, "a change that failed goes back to the state as it was")
    same(state.failure, "The lock could not be set.", "and its failure is said, as a sentence, without the program's name")
    const set = JSON.stringify({ bar: { transparent: true, centerAnchor: "nova.clock" }, lock: { seconds: 300 } })
    state.run(["sh", "-c", "printf '%s' '" + set + "' >\"$HOME/settings-state.json\""], { "bar.transparent": true })
    when(settled, kept, "the setting change runs and the state is read again")
  }

  function kept() {
    same(state.info.bar.transparent, true, "a change that took is shown as read")
    // A read begun while a change's command still runs comes back without it:
    // the command starts as the change is asked.
    state.run(["sh", "-c", "sleep 0.8"], { "bar.centerAnchor": "nova.weather" })
    same(state.actionProc.running, true, "the change's command runs")
    state.load()
    when(() => !state.stateProc.running && state.actionProc.running, readMidway, "a read during the change comes back")
  }

  function readMidway() {
    same(state.read.bar.centerAnchor, "nova.clock", "the read during the change has it as it was")
    same(state.info.bar.centerAnchor, "nova.weather", "and the change is still shown over it")
    when(settled, () => {
      same(state.info.bar.centerAnchor, "nova.clock", "once its command is done and read again, what is set is shown")
      cannotStart()
    }, "the change runs and the state is read again")
  }

  function cannotStart() {
    state.run(["nova-no-such-command"], { "bar.transparent": false })
    state.run(["sh", "-c", "printf '%s' '" + JSON.stringify({ bar: { transparent: true, centerAnchor: "nova.media" }, lock: { seconds: 300 } })
      + "' >\"$HOME/settings-state.json\""], { "bar.centerAnchor": "nova.media" })
    same(state.info.bar.transparent, false, "a change whose command cannot start is shown at once too")
    when(settled, () => {
      same(state.info.bar.transparent, true, "a command that cannot start: the state as it was")
      same(state.failure, "Could not run nova-no-such-command.", "and that it could not run is said")
      same(state.info.bar.centerAnchor, "nova.media", "the change after it runs all the same")
      failedRead()
    }, "a command that cannot start does not hold up the ones after it")
  }

  // Nothing running and nothing waiting; something may still be laid over.
  function idle() {
    return !state.actionProc.running && !state.stateProc.running && state.queue.length === 0
  }

  function failedRead() {
    stateFile.setText("{broken")
    state.run(["sh", "-c", "exit 1"], { "lock.seconds": 60 })
    when(() => idle() && state.done === state.numbered, () => {
      same(state.info.lock.seconds, 300, "a change that failed, read back broken: the state as last read")
      same(state.failure, "That did not work (exit 1).", "and its failure is said")
      state.run(["sh", "-c", "true"], { "lock.seconds": 120 })
      when(() => idle() && state.done === state.numbered, () => {
        same(state.info.lock.seconds, 120, "a change that took, read back broken: still shown")
        same(state.failure, "Could not read the settings.", "and the read that failed is said")
        stateFile.setText(first)
        state.load()
        when(settled, () => {
          same(state.info.lock.seconds, 300, "read again: what is set is shown")
          same(state.failure, "", "and the failed read is no longer said")
          sections()
        }, "the state is read again")
      }, "the change that takes runs")
    }, "the failing change runs")
  }

  // ------------------------------------------------------------ by section

  // The reads of the state since forget(), as the stub notes them:
  // "state", "state bar lock".
  FileView {
    id: readsFile
    path: test.home + "/state-reads"
    printErrors: false
    blockAllReads: true
  }

  property int readsBefore: 0

  function allReads() {
    readsFile.reload()
    return (readsFile.text() || "").split("\n").filter(Boolean)
  }

  function reads() {
    return allReads().slice(readsBefore)
  }

  function forget() {
    readsBefore = allReads().length
  }

  // A state of more sections, with <over> laid on it, by section.
  function sectioned(over) {
    const whole = {
      appearance: { windowBorders: false }, battery: { limit: { on: false } }, nightlight: { schedule: "off" },
      doNotDisturb: { schedule: "off" }, screenTime: false, bar: { transparent: false, shown: ["nova.clock"] },
      lock: { seconds: 300 }, locale: { language: "en_US.UTF-8" }, clock: { hours: 24 }
    }
    return JSON.stringify(Object.assign(whole, over || {}))
  }

  function sections() {
    stateFile.setText(sectioned())
    forget()
    state.load()
    when(settled, () => {
      same(reads(), ["state"], "Settings opening reads the whole state")
      // Set elsewhere: the borders, which the change sets, and the charge
      // limit, which it cannot alter.
      stateFile.setText(sectioned({ appearance: { windowBorders: true }, battery: { limit: { on: true } } }))
      forget()
      const bar = state.info.bar
      state.run(["nova-hyprland-toggle", "window-no-borders", "off"], { "appearance.windowBorders": true })
      when(settled, () => {
        same(reads(), ["state appearance"], "a change reads again the sections it can alter alone")
        same(state.info.appearance.windowBorders, true, "and shows what they are")
        same(state.info.battery.limit.on, false, "the others are as read before")
        check(state.info.bar === bar, "the very objects")
        screenTimeOn()
      }, "the change runs and its section is read again")
    }, "the state is read")
  }

  // Screen Time switched on is put on the bar: the bar is read again too.
  function screenTimeOn() {
    stateFile.setText(sectioned({ screenTime: true, bar: { transparent: false, shown: ["nova.clock", "nova.screentime"] } }))
    forget()
    state.run(["nova-screentime", "on"], { screenTime: true })
    when(settled, () => {
      same(reads(), ["state nightlight doNotDisturb screenTime bar lock clock"], "Screen Time switched on reads again all shell.json gives")
      same(state.info.screenTime, true, "Screen Time is on")
      same(state.info.bar.shown, ["nova.clock", "nova.screentime"], "and on the bar")
      together()
    }, "Screen Time is switched on")
  }

  // Changes run one after another: one read, once the last is done, of
  // what any of them can alter; and of what each says it sets.
  function together() {
    forget()
    state.run(["nova-hyprland-toggle", "window-no-borders", "on"], { "appearance.windowBorders": false })
    state.run(["nova-battery-limit", "off"], { "battery.limit.on": false })
    state.run(["nova-locale", "time", "C"], { "clock.hours": 12 })
    when(settled, () => {
      same(reads(), ["state appearance battery locale clock"], "changes one after another are read again together, once the last is done")
      unknown()
    }, "the changes run")
  }

  // A command StateSections.js does not name reads the whole.
  function unknown() {
    forget()
    state.run(["sh", "-c", "true"], { "bar.transparent": true })
    when(settled, () => {
      same(reads(), ["state"], "a command not known there reads the whole state again")
      owedAgain()
    }, "the change runs")
  }

  // A read of some sections that fails: they are owed, and read with the
  // next.
  function owedAgain() {
    stateFile.setText("{broken")
    forget()
    state.run(["nova-hyprland-toggle", "window-no-borders", "off"], { "appearance.windowBorders": true })
    when(() => idle() && state.done === state.numbered, () => {
      same(state.failure, "Could not read the settings.", "a read of a section that fails is said")
      stateFile.setText(sectioned({ appearance: { windowBorders: true }, battery: { limit: { on: true } } }))
      state.run(["nova-battery-limit", "on"], { "battery.limit.on": true })
      when(settled, () => {
        same(reads(), ["state appearance", "state appearance battery"], "its sections are read with the next")
        same([state.info.appearance.windowBorders, state.info.battery.limit.on, state.failure], [true, true, ""], "and shown, the failure no longer said")
        finish()
      }, "the next change runs")
    }, "the change runs, its read fails")
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
