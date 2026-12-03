import QtQuick
import Quickshell
import "Commons/IdleTimes.js" as IdleTimes

// How long the computer waits before the screensaver and the lock, and how
// long the screens stay on under the lock by the power source, from
// shell.json's idle, as the idle service, the lock and Settings read it, and
// as nova idle and nova settings state do: a number is that many whole
// seconds, 0 or less never, and anything else the default.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(IdleTimes.seconds(600, "lock") === 600 && IdleTimes.seconds(90.7, "screensaver") === 90, "a number, in whole seconds")
    check(IdleTimes.seconds(0, "lock") === 0 && IdleTimes.seconds(-5, "lock") === 0, "0 or less, never")
    check([undefined, null, "600", "", true, NaN, Infinity, {}].map(v => IdleTimes.seconds(v, "lock")).every(s => s === 300),
      "anything else, the lock's default: none, null (once never), a string, true (once a second)")
    check(IdleTimes.seconds(null, "screensaver") === 180 && IdleTimes.seconds(undefined, "screensaver") === 180, "and the screensaver's")

    // The screens under the lock: by the power source, for every lock alike.
    check(IdleTimes.screenOff({}, false) === 300 && IdleTimes.screenOff(undefined, false) === 300,
      "locked and plugged in, the screens stay on five minutes")
    check(IdleTimes.screenOff({}, true) === 60 && IdleTimes.screenOff(null, true) === 60, "and on battery, one")
    const mine = { screenOff: 0, screenOffOnBattery: 120.5 }
    check(IdleTimes.screenOff(mine, false) === 0 && IdleTimes.screenOff(mine, true) === 120,
      "each source's own time from shell.json, 0 for never")
    check(IdleTimes.screenOff({ screenOff: "600", screenOffOnBattery: null }, false) === 300
      && IdleTimes.screenOff({ screenOff: 600, screenOffOnBattery: true }, true) === 60,
      "anything else is that source's default, and one source's time is not the other's")

    // Settings → Lock Screen: the times on offer, and the one set among them
    // whatever it is.
    const values = options => options.map(o => o.value).join(" ")
    check(values(IdleTimes.choices([1, 2, 5, 10], 300)) === "1 2 5 10 never" && IdleTimes.chosen(300) === "5",
      "a time on offer is the one chosen")
    check(values(IdleTimes.choices([1, 2, 5, 10], 180)) === "1 2 3 5 10 never"
      && values(IdleTimes.choices([1, 2, 5, 10], 900)) === "1 2 5 10 15 never"
      && IdleTimes.choices([1, 2, 5, 10], 900)[4].label === "15 min",
      "one set from the command line (3, 15 min) is offered in its place, and chosen")
    check(values(IdleTimes.choices([1, 2, 5, 10], 0)) === "1 2 5 10 never" && IdleTimes.chosen(0) === "never",
      "never is never")

    console.log("DONE")
    Qt.quit()
  }
}
