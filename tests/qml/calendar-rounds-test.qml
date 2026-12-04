// stub: bin/nova-calendar-sync nova-calendar-sync
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons as Commons
import "plugins/calendar" as Calendar

// An account's calendar after the boot's first unlock, with the lock and
// NetworkManager's connectivity as stand-ins: it syncs every five minutes,
// fifteen on battery, and not while the lock is up. The network back under
// the lock is a sync owed, run as the lock goes; an unlock soon after a sync
// runs none. A sync starts as it is asked (its process set running, which
// reads true at once), so "no sync" is read as the change is made, with the
// rounds' timer, which would bring one later, stopped.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var calendars: null
  property Item stage: Item {}

  QtObject {
    id: lock
    property bool locked: false
    property bool darkened: false
  }

  QtObject {
    id: network
    property int connectivity: NetworkConnectivity.Limited
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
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
      Commons.BootLock.unlocked = true
      test.calendars = made.createObject(test.stage, { lock: lock, networking: network, onBattery: false })
      test.when(() => !test.calendars.atLogin.running && !test.calendars.syncer.running && test.syncs() === 1, "the login's sync runs and ends", test.loggedIn)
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
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function loggedIn() {
    const rounds = calendars.rounds
    check("plugged in, a sync every five minutes, the next waited for", [rounds.period, rounds.timer.running], [5 * 60000, true])
    calendars.onBattery = true
    check("on battery, every fifteen", rounds.period, 15 * 60000)

    lock.locked = true
    check("locked: none waiting", rounds.timer.running, false)
    network.connectivity = NetworkConnectivity.Full
    check("the network back under the lock: no sync", [calendars.syncer.running, syncs()], [false, 1])
    lock.locked = false
    check("unlocked: the sync owed runs at once", calendars.syncer.running, true)
    when(() => !calendars.syncer.running && syncs() === 2, "the sync owed ends", owed)
  }

  function owed() {
    lock.locked = true
    lock.locked = false
    check("unlocked soon after a sync: none", [calendars.syncer.running, syncs(), calendars.rounds.timer.running], [false, 2, true])
    network.connectivity = NetworkConnectivity.Limited
    network.connectivity = NetworkConnectivity.Full
    check("the network back, unlocked: a sync at once", calendars.syncer.running, true)
    when(() => !calendars.syncer.running && syncs() === 3, "that sync ends", finish)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => { seed.running = true })
}
