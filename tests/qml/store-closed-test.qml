// platform: wayland
// stub: bin/nova-apps-catalog apps
// stub: bin/nova-apps-installed record
// stub: bin/nova-apps-refresh apps
// stub: bin/nova-apps-behind apps
// stub: bin/nova-apps-autoupdate apps
// warns: nova-apps-installed
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/store" as Store

// The App Center with its window shut does not look at what is installed
// (pacman and flatpak, a few processes) because a job ended: at login the
// status of an earlier run is there, and a job can end under the CLI's own
// hand. Opening the window reads it, once. Each step waits for the moment
// a read would start: the job's status read (a read for it would be asked
// there and then, and asking sets installedAt), then the read the window
// asked for ended, with none running after it.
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

  readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/apps"

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    printErrors: false
    blockAllReads: true
  }

  function asked() {
    calls.reload()
    return String(calls.text()).split("\n").filter(function (l) { return l.indexOf("nova-apps-installed") === 0 }).length
  }

  Process {
    id: prepare
    command: ["sh", "-c", "mkdir -p \"$1\" && printf '{\"org.gimp.GIMP\":{\"action\":\"install\",\"state\":\"done\",\"progress\":100,\"time\":%s}}\\n' \"$(date +%s)\" >\"$1/status.json\"", "sh", test.runDir]
    onExited: loader.active = true
  }

  Loader {
    id: loader
    active: false
    sourceComponent: Store.Panel {}
    onLoaded: test.when(() => item.allJobs["org.gimp.GIMP"] !== undefined, "the job's status is read", () => {
      test.check(loader.item.installedAt === 0 && !loader.item.installedProc.running && test.asked() === 0,
        "a job ended while the window is shut: nothing is read")
      loader.item.open("{}")
      test.when(() => test.asked() > 0 && !loader.item.installedProc.running, "opening the window reads what is installed", () => {
        test.check(test.asked() === 1, "opening the window reads what is installed, once")
        test.finish()
      })
    })
  }

  Component.onCompleted: prepare.running = true
}
