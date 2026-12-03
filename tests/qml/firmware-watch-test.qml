// stub: bin/nova-firmware-job nova-firmware-job
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings

// Settings' firmware section on the Software Update page, as it opens on a
// computer with fwupd: it checks once a boot, and follows the job's state
// file as the job writes it (whole, then moved into place), the first one
// included. Each step waits for what it checks: the check's end (the section
// no longer busy, which a second check would make it again at once), then the
// state file read.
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

  readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova"

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  function asked(words) {
    calls.reload()
    return String(calls.text()).split("\n").filter(function (l) { return l === words }).length
  }

  // A job's state, written as nova-firmware-job writes it.
  Process {
    id: job
    command: ["sh", "-c", "printf '%s' \"$2\" >\"$1/firmware.new\" && mv -f \"$1/firmware.new\" \"$1/firmware.json\"", "sh", test.runDir,
      '{"running":false,"checked":true,"action":"check","devices":[{"id":"abc","name":"System Firmware","current":"0.1.53","version":"0.1.55","summary":"","status":"available","progress":0}]}']
    onExited: test.when(() => loader.item.devices.length === 1 && loader.item.shown, "the job's first state file is read as it appears", () => {
      test.check(true, "the job's first state file is read as it appears")
      test.check(test.asked("nova-firmware-job check") === 1, "  and nothing checks again for it")
      test.finish()
    })
  }

  Process {
    id: clean
    command: ["rm", "-f", test.runDir + "/firmware.json"]
    onExited: loader.active = true
  }

  Loader {
    id: loader
    active: false
    sourceComponent: Settings.FirmwareView { monitor: true; width: 600 }
    onLoaded: test.when(() => test.asked("nova-firmware-job check") > 0 && !item.busy, "opened with no check this boot, it checks", () => {
      test.check(test.asked("nova-firmware-job check") === 1, "opened with no check this boot, it checks once")
      test.check(!loader.item.shown, "  and shows nothing before the job has said")
      job.running = true
    })
  }

  Component.onCompleted: clean.running = true
}
