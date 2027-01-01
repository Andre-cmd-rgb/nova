// stub: bin/nova-settings nova-settings
// warns: Process failed to start, likely because the binary could not be found. Command: QList("nova-no-such-command")
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "lib"

// What Settings shows while a change runs: what the change sets, at once,
// over what was read, and what was read again once its command is done; of
// one that failed the state as it was, why, and where it was asked from; a
// change still shown when a read begun before its command was done comes
// back; a command that cannot start, or hangs; a read that fails, which
// keeps the last values known. Then that only the sections named are read,
// and that the last answer is there at once the next time.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter; seconds: 5 }

  FileView { id: stateFile; path: test.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: readsFile; path: test.home + "/state-reads"; printErrors: false; blockAllReads: true }

  Settings.SettingsState { id: state }

  Component {
    id: another
    Settings.SettingsState { keep: test.home + "/kept.json" }
  }

  function write(bar, seconds) {
    return "printf '%s' '" + JSON.stringify({ bar: bar, lock: { seconds: seconds }, apps: {} }) + "' >\"$HOME/settings-state.json\""
  }

  function reads() {
    readsFile.reload()
    return (readsFile.text() || "").split("\n").filter(Boolean)
  }

  // Nothing running and nothing waiting.
  function idle() {
    return !state.actionProc.running && !state.stateProc.running && state.queue.length === 0
  }

  function begin() {
    stateFile.setText(JSON.stringify({ bar: { transparent: false, tray: "a" }, lock: { seconds: 300 }, apps: {} }))
    state.load()
    waiter.when(() => state.loaded, "the state is read", shownAtOnce)
  }

  function shownAtOnce() {
    const lock = state.read.lock
    state.run(["sleep", "0.3"], { "bar.transparent": true })
    same([state.info.bar.transparent, state.info.bar.tray], [true, "a"], "a change shows at once, before its command has run")
    same(state.info.lock === lock, true, "the rest is the very object read")
    waiter.when(() => idle() && !state.info.bar.transparent, "read again, what is set shows: this command set nothing", failed)
  }

  function failed() {
    state.run(["sh", "-c", "echo 'nova-idle-lock: the lock could not be set' >&2; exit 1"], { "lock.seconds": 0 }, test)
    same(state.info.lock.seconds, 0, "a change that will fail shows at once too")
    waiter.when(() => idle() && state.info.lock.seconds === 300, "it goes back as it was", () => {
      same(state.failure, "The lock could not be set.", "and says why, as a sentence, without the program's name")
      same(state.failedAt === test, true, "where it was asked")
      took()
    })
  }

  function took() {
    state.run(["sh", "-c", write({ transparent: true, tray: "a" }, 300)], { "bar.transparent": true })
    same(state.failure, "", "the next change takes the failure away")
    waiter.when(() => idle() && state.asked.length === 0, "the change is done and read", () => {
      same(state.info.bar.transparent, true, "a change that took stays")
      midway()
    })
  }

  // A read begun while a change's command runs comes back without it.
  function midway() {
    state.run(["sleep", "0.8"], { "bar.tray": "b" })
    state.load()
    waiter.when(() => !state.stateProc.running && state.actionProc.running, "a read during a change comes back", () => {
      same([state.read.bar.tray, state.info.bar.tray], ["a", "b"], "the change still shows over it")
      waiter.when(() => idle() && state.info.bar.tray === "a", "until a read after it", cannotStart)
    })
  }

  function cannotStart() {
    state.run(["nova-no-such-command"], { "bar.transparent": false })
    state.run(["sh", "-c", write({ transparent: true, tray: "c" }, 300)], { "bar.tray": "c" })
    waiter.when(() => idle() && state.asked.length === 0, "a command that cannot start holds up none after it", () => {
      same([state.info.bar.transparent, state.info.bar.tray], [true, "c"], "the state as it was, and the change after it")
      same(state.failure, "Could not run nova-no-such-command.", "and that is said")
      hangs()
    })
  }

  function hangs() {
    state.patience = 300
    state.run(["sleep", "60"], { "bar.transparent": false })
    state.run(["sh", "-c", write({ transparent: true, tray: "c" }, 300)], { "bar.tray": "c" })
    same(state.busy, true, "Settings is busy with them")
    waiter.when(() => idle() && state.asked.length === 0, "a command that hangs is stopped, and the one after it run", () => {
      same([state.failure, state.info.bar.transparent, state.busy], ["That took too long, and was stopped. Try again.", true, false], "which is said, and the change shown goes back")
      state.patience = 5000
      unread()
    })
  }

  // ---- what could not be read

  function unread() {
    state.sections = ["bar", "lock"]
    const before = reads().length
    stateFile.setText("{broken")
    state.load()
    waiter.when(() => idle() && Object.keys(state.unread).length > 0, "a read that fails is said, by section", () => {
      same(Object.keys(state.unread), ["bar", "lock"], "of each section asked")
      same(reads().slice(before), ["state bar lock"], "and only those are read")
      same(state.info.bar.tray, "c", "the last values known stay")
      state.readEnded(JSON.stringify({ bar: { tray: "d" }, lock: null, failed: { lock: "the lock: no answer" } }))
      same([state.info.bar.tray, state.info.lock.seconds, state.unread], ["d", 300, { lock: "the lock: no answer" }], "one section that fails takes nothing from another")
      kept()
    })
  }

  function kept() {
    stateFile.setText(JSON.stringify({ bar: { tray: "e" } }))
    const first = another.createObject(test)
    same(first.info, {}, "with nothing kept, nothing shows")
    first.load()
    waiter.when(() => first.loaded, "it is read", () => {
      waiter.when(() => {
        const next = another.createObject(test)
        return !next.loaded && next.info.bar && next.info.bar.tray === "e"
      }, "the next time the last answer shows before any read", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
