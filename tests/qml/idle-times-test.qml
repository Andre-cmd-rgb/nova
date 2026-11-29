import QtQuick
import Quickshell
import "Commons/IdleTimes.js" as IdleTimes

// How long the computer waits before the screensaver and the lock, from
// shell.json's idle, as the idle service and Settings read it, and as
// nova idle lock and nova settings state do: a number is that many whole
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

    console.log("DONE")
    Qt.quit()
  }
}
