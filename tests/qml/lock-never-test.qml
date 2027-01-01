import QtQuick
import Quickshell
import "plugins/settings" as Settings
import "lib"

// Settings → Lock screen: with "Lock when unused for" on Never it says that
// the screen stays on, which turns off only under the lock.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  property var ran: []

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 600

    Settings.LockView {
      id: page
      width: 560
      info: ({ seconds: 300, screenOff: 300, screenOffOnBattery: 60, fingerprint: false })
      run: (command, sets) => {
        test.ran = command
        info = Object.assign({}, info, sets)
      }
    }
  }

  function find(match) {
    const queue = [page]
    while (queue.length) {
      const item = queue.shift()
      if (match(item)) return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }
  function says() { return find(item => item.visible && item.text === "The screen stays on until you lock it.") !== null }
  // The one choice that goes from a minute to half an hour.
  function choice() { return find(item => Array.isArray(item.options) && ["1", "30"].every(value => item.options.some(option => option.value === value))) }

  Component.onCompleted: Qt.callLater(() => {
    waiter.when(() => choice() !== null && choice().value === "5", "five minutes are chosen", () => {
      check(!says(), "with a time, nothing more is said")
      choice().changed("never")
      check(test.ran.join(" ") === "nova-idle-lock never", "Never is set")
      waiter.when(says, "and the page says that the screen stays on", () => {
        choice().changed("10")
        check(test.ran.join(" ") === "nova-idle-lock 10", "ten minutes are set")
        waiter.when(() => !says(), "and the words go", finish)
      })
    })
  })
}
