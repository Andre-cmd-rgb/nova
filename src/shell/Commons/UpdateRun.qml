import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Updates.js" as Updates

// A run of nova update started from a window (nova-update-run), which goes
// on as a user service of its own: how far it is, from the file nova update
// --status writes, which this only reads. Closed and opened again, a window
// finds the run where it is. Nova's runs keep status.json, which Software
// Update follows; the apps' keep apps.json (<name> "apps"), which the App
// Center's Updates and the welcome's apps follow. Both are one service,
// nova-update: one at a time, so each window follows both.
QtObject {
  id: run

  // Whose runs: "status" for Nova's, "apps" for the apps'.
  property string name: "status"
  readonly property string dir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/update"
  property var status: ({})
  // Whether the service runs, asked once a status says "running".
  property bool alive: true
  property bool aliveAsked: false
  // Watched once it exists: Quickshell sees a file appear in a folder that
  // is there, not in one made after it started looking.
  property bool watching: false

  readonly property string state: Updates.runState(status, alive)
  readonly property bool running: state === "running"
  readonly property real fraction: Updates.fraction(status)

  function start(args) {
    alive = true
    aliveAsked = false
    Util.execArgv(["nova-update-run"].concat(args))
  }

  property Process folder: Process {
    command: ["mkdir", "-p", run.dir]
    running: true
    onExited: run.watching = true
  }

  property FileView file: WatchedFile {
    path: run.watching ? run.dir + "/" + run.name + ".json" : ""
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        if (parsed && typeof parsed === "object") run.status = parsed
      } catch (e) {
        // Written whole, then moved into place: a bad read is someone else's.
      }
      // One stopped from outside left "running" behind it.
      if (run.status.state === "running" && !run.aliveAsked) {
        run.aliveAsked = true
        aliveProc.running = true
      }
    }
    onLoadFailed: run.status = ({})
  }

  property Process aliveProc: Process {
    command: ["systemctl", "--user", "--quiet", "is-active", "nova-update.service"]
    onExited: function (exitCode) { run.alive = exitCode === 0 }
  }
}
