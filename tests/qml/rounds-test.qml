// stub: bin/curl weather-places
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons as Commons
import "plugins/panels/weather" as Weather

// Commons/Rounds.qml, the weather's and the calendar's every-so-often: the
// first round at once, the next a period on, none while the lock is up or
// the screens are dark, and after the unlock or a wake only the round owed,
// once. The lock is a stand-in with the lock service's locked and darkened;
// the wake is said as Commons/Wake says it. "No round" is read as the
// change is made, from the rounds' own timer, which is the only thing that
// would bring one later. Then the weather's service: its rounds a quarter of
// an hour apart, half an hour on battery, under the shell's lock; and a
// round whose tries all failed, offline (curl a stub that fails while
// $HOME/curl-down says so), done again as the network, a stand-in, comes
// back: at once, or under the lock once it goes.
ShellRoot {
  id: test

  property int count: 0
  property var times: []

  QtObject {
    id: lock
    property bool locked: false
    property bool darkened: false
  }

  Commons.Rounds {
    id: rounds
    period: 600
    lock: lock
    onDue: {
      test.count++
      test.times = test.times.concat([Date.now()])
    }
  }

  QtObject {
    id: network
    property int connectivity: NetworkConnectivity.None
  }

  property Weather.Forecast forecast: Weather.Forecast {
    networking: network
    shell: QtObject {
      function serviceFor(id) { return id === "nova.lock" ? lock : null }
    }
  }

  // A copy of the widget, as the service sees one.
  property QtObject holder: QtObject {
    property bool opened: false
    function setting(name, fallback) { return fallback }
  }

  // The answers the stub of curl gave, a line each.
  function answers() {
    answersFile.reload()
    return answersFile.text().split("\n").filter(line => line !== "").length
  }

  FileView {
    id: answersFile
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  // "down" while curl fails; what comes next once it is written.
  property var next: null
  FileView {
    id: down
    path: Quickshell.env("HOME") + "/curl-down"
    printErrors: false
    onSaved: test.next()
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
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

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("not wanted: no round, none waiting", [count, rounds.timer.running], [0, false])
    rounds.wanted = true
    check("wanted: the first round at once, and the next waited for", [count, rounds.timer.running], [1, true])
    when(() => count === 2, "a period on, the next round", periodOn)
  }

  function periodOn() {
    const gap = times[1] - times[0]
    check("it comes a period after the first, give or take the timer's twentieth: " + gap + " ms", gap >= 570 && gap < 3000, true)
    // Long enough that no round comes by itself from here on.
    rounds.period = 60000
    check("a longer period: nothing owed yet", [count, rounds.timer.running], [2, true])

    lock.locked = true
    check("locked: away, no round, none waiting", [rounds.away, count, rounds.timer.running], [true, 2, false])
    rounds.ran()
    rounds.missed()
    check("nor when one is missed meanwhile", [count, rounds.timer.running], [2, false])
    lock.locked = false
    check("unlocked after a round was missed: one at once", [count, rounds.timer.running], [3, true])

    lock.locked = true
    lock.locked = false
    check("unlocked with the last round fresh: none, the next waited for", [count, rounds.timer.running], [3, true])

    lock.darkened = true
    check("the screens dark alone: away too", [rounds.away, rounds.timer.running], [true, false])
    // As if the screens had been dark for longer than a period.
    rounds.last = Date.now() - 61000
    lock.darkened = false
    check("lit again, a period and more on: one round at once", count, 4)

    // A night's sleep: the timer, on the monotonic clock, has not run out.
    rounds.last = Date.now() - 10 * 60000
    Commons.Wake.woke()
    check("woken from sleep ten periods on: one round, not ten", count, 5)
    Commons.Wake.woke()
    check("woken again at once: none", count, 5)

    // The clock set back: the last round now seems an hour ahead.
    rounds.last = Date.now() + 3600000
    Commons.Wake.woke()
    check("the clock set back: no round, the next a period from now",
      [count, rounds.last <= Date.now(), rounds.timer.interval > 55000 && rounds.timer.interval <= 60000], [5, true, true])

    rounds.last = Date.now() - 40000
    rounds.period = 30000
    check("a shorter period the last round is older than: one at once", count, 6)

    rounds.missed()
    check("missed while going: one at once", count, 7)

    rounds.wanted = false
    check("no longer wanted: none waiting", rounds.timer.running, false)

    weather()
  }

  function weather() {
    check("the weather's rounds go by the shell's lock", forecast.rounds.lock === lock, true)
    check("a quarter of an hour apart", forecast.rounds.period, 15 * 60000)
    forecast.onBattery = true
    check("half an hour on battery", forecast.rounds.period, 30 * 60000)
    check("unheld, none", [forecast.rounds.going, forecast.rounds.timer.running], [false, false])
    forecast.retryAfter = 50
    next = offline
    down.setText("down")
  }

  function offline() {
    forecast.hold(holder)
    when(() => forecast.spent, "held offline: a round, its tries all spent", spent)
  }

  function spent() {
    check("offline: no answer", answers(), 0)
    network.connectivity = NetworkConnectivity.Limited
    check("online in part: nothing asked", forecast.spent, true)
    next = online
    down.setText("")
  }

  function online() {
    network.connectivity = NetworkConnectivity.Full
    check("online: the round is done again at once", forecast.spent, false)
    when(() => answers() >= 1, "online, the weather comes", () => {
      network.connectivity = NetworkConnectivity.None
      next = offlineAgain
      down.setText("down")
    })
  }

  function offlineAgain() {
    forecast.refresh()
    when(() => forecast.spent, "offline again: the next round's tries spent", spentAgain)
  }

  function spentAgain() {
    lock.locked = true
    next = lockedOnline
    down.setText("")
  }

  function lockedOnline() {
    const before = answers()
    network.connectivity = NetworkConnectivity.Full
    check("online under the lock: owed, not done", [forecast.spent, forecast.rounds.timer.running], [true, false])
    lock.locked = false
    check("unlocked: the round owed is done at once", forecast.spent, false)
    when(() => answers() > before, "unlocked, the weather comes", () => {
      forecast.release(holder)
      finish()
    })
  }
}
