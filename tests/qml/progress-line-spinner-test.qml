import QtQuick
import Quickshell
import qs.Ui
import "lib"

// The Spinner comes only once the work has taken 300 ms, is gone as it ends,
// and waits anew for the next.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter; beatLooks: 4 }

  FloatingWindow {
    implicitWidth: 100
    implicitHeight: 100
    Spinner { id: spinner; running: false }
  }

  Component.onCompleted: Qt.callLater(() => {
    spinner.running = true
    waiter.stays(() => !spinner.shown, "work that is quick shows nothing",
      () => waiter.when(() => spinner.shown, "work that takes longer does", () => {
        check(true, "work that takes longer does")
        spinner.running = false
        check(!spinner.shown, "gone as the work ends")
        spinner.running = true
        check(!spinner.shown, "and the next waits again")
        console.log("DONE")
        Qt.quit()
      }))
  })
}
