// platform: wayland
// warns: Module path contains invalid characters for a module name
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/image-picker" as Picker

// A request with no image to show, a folder with none in it, does not open
// the picker: it would hold the keyboard with nothing to take the keys. The
// one waiting is let go at once: its done file, made by a process of its
// own, is waited for.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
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
        test.check(false, what)
        test.finish()
      }
    }
  }

  Picker.ImagePicker { id: picker }

  FileView {
    id: done
    path: Quickshell.env("HOME") + "/done"
    printErrors: false
    blockAllReads: true
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    picker.start("/nowhere", "\n\t/t/orphan.jpg\n", "", "", Quickshell.env("HOME") + "/done", false, false)
    check(picker.opened && picker.waiting, "a request with rows opens the picker as it comes")
    when(() => !picker.opened && !picker.waiting, "rows with no image in them: the picker shuts", () => {
      check(true, "rows with no image in them: the picker shuts")
      when(() => { done.reload(); return done.loaded }, "and the one waiting is given its done file", () => {
        check(true, "and the one waiting is given its done file")
        finish()
      })
    })
  }
}
