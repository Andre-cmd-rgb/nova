// stub: bin/nova-calendar-sync nova-calendar-sync
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "plugins/calendar" as Calendar

// An autologin boot, the lock up: the calendar of an account does not sync
// before the boot's first unlock, neither at login nor when a sync is asked
// for, since a sync reads the account's password from the login keyring,
// still locked then, and the keyring would ask for its password behind the
// lock. Once the first unlock is done, the sync asked for runs at once.
// A sync starts as it is asked (its process set running, which reads true
// at once), so "no sync" is checked as the login's timer has fired and as
// sync() returns.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var calendars: null
  property Item stage: Item {}

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  function syncs() {
    callsFile.reload()
    return String(callsFile.text() || "").split("\n").filter(line => line === "nova-calendar-sync sync").length
  }

  Process {
    id: seed
    command: ["sh", "-c", 'mkdir -p "$1/.config/nova" && printf "%s" "$2" >"$1/.config/nova/calendars.json"', "sh", test.home,
      JSON.stringify({ accounts: [{ id: "acc1", type: "icloud", name: "iCloud", user: "alice" }],
        calendars: [{ id: "home", account: "acc1", kind: "caldav", name: "Home", color: "green", shown: true, readOnly: false, events: true, tasks: false, file: "home.ics" }] })]
    onExited: {
      test.check(!Commons.BootLock.unlocked, "an autologin session starts before the boot's first unlock")
      test.calendars = made.createObject(test.stage, {})
      test.when(() => !test.calendars.atLogin.running, "the login's sync is asked", test.atLogin)
    }
  }

  Component {
    id: made
    Calendar.Calendars {}
  }

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 5 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 100
    waiter.restart()
  }
  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(false, what)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // The login's sync asked, 3 s after the start: kept for the unlock.
  function atLogin() {
    check(calendars.synced, "the account's calendar is read from the list")
    check(syncs() === 0 && !calendars.syncer.running && calendars.syncUnlocked, "no sync at login while the lock is up")
    calendars.sync()
    check(syncs() === 0 && !calendars.syncer.running, "nor when one is asked for")
    Commons.BootLock.unlocked = true
    check(calendars.syncer.running, "the first unlock done, the sync asked for runs")
    when(() => syncs() >= 1 && !calendars.syncer.running, "the sync run on the unlock ends", unlocked)
  }

  function unlocked() {
    check(syncs() === 1, "once")
    calendars.sync()
    when(() => syncs() >= 2 && !calendars.syncer.running, "a sync asked for after the unlock ends", after)
  }

  function after() {
    check(syncs() === 2, "and from then on a sync runs when asked for")
    finish()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { seed.running = true })
}
