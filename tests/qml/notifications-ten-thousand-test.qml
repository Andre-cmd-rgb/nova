// platform: wayland
// bus: session
// stub: bin/dbus-app dbus-app
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/notifications" as Notifications
import "plugins/notifications/NotificationLogic.js" as Notes

// Floods of critical notifications from one app, each sent as soon as the
// server has answered the one before, against the service as the shell runs
// it, on a bus of the test's own with a stand-in app (stubs/dbus-app). A
// critical one never runs out, so all but the newest fifty-five go to the
// history as newer ones come (Service.qml's trim):
//
//   - three hundred: once the files are written, the toasts' folder holds
//     the files of the fifty-five on screen and no other, and the history
//     the newest ten of those trimmed. A toast trimmed while its file still
//     waits to be written goes straight into the history in that write's
//     place (ToastFiles.retire), so this is what such writes come to;
//   - ten thousand: the server answers them all within 40 s, the shell holds
//     fifty-five toasts at most all the while and never stalls for 2 s, and
//     the files' jobs waiting are never more than one a notification. Each
//     toast cost the toasts before it once (about two minutes for ten
//     thousand), and a toast trimmed before its file was written cost a
//     write and then a move, two runs of files.sh. The service's files are
//     still being written as the test ends; tests/qml/run ends a test at
//     60 s.
//
// A crash, or a hang, ends the run before DONE, which fails it.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  property bool finished: false
  function finish() {
    finished = true
    beat.running = false
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 30
  }

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({})
    function serviceFor(id) { return null }
  }
  property var service: null
  property Item stage: Item {}

  Component {
    id: maker
    Notifications.Service {}
  }

  function idle() {
    return !service.files.busy && service.files.waiting.length === 0
  }

  // The stand-in app, run once for each flood.
  property bool appDone: false
  Process {
    id: app
    stderr: StdioCollector { id: appErrors }
    onExited: code => {
      if (code !== 0 && !test.finished) {
        test.check(false, "the app sends its notifications (" + appErrors.text.trim() + ")")
        test.finish()
      }
      test.appDone = true
    }
  }
  function flood(times) {
    appDone = false
    app.exec(["dbus-app", "notify", String(times), "critical", "1x1:4:4:ff0000ff"])
  }

  // The toasts' file names, then a line, then the history's files, a line
  // each.
  Process {
    id: disk
    property string said: ""
    stdout: StdioCollector { onStreamFinished: disk.said = text }
    function look() {
      said = ""
      exec(["sh", "-c", 'cd "$1" && ls -1 | grep "json$"; echo --; cat history/*.json', "sh", test.service.files.folder])
    }
  }

  // How long the shell went without a beat at most, the most toasts it held
  // and the most file jobs that waited, as a flood goes.
  property real longestGap: 0
  property int mostToasts: 0
  property int mostWaiting: 0
  Timer {
    id: beat
    property real lastBeat: 0
    interval: 100
    repeat: true
    onTriggered: {
      const now = Date.now()
      test.longestGap = Math.max(test.longestGap, now - lastBeat)
      test.mostToasts = Math.max(test.mostToasts, test.service.toasts.count)
      test.mostWaiting = Math.max(test.mostWaiting, test.service.files.waiting.length)
      lastBeat = now
    }
  }

  property real floodFrom: 0
  property int step: 0
  readonly property var steps: [
    () => {
      service = maker.createObject(stage, { shell: fakeShell })
      // Once its sweep is done.
      waiter.when(() => test.idle(), "the service starts", next)
    },
    () => {
      flood(300)
      waiter.when(() => appDone && service.toasts.count === 55 && service.toasts.get(0).summary === "critical 299" && idle(),
        "three hundred critical notifications come, and their files are written", next)
    },
    () => {
      disk.look()
      waiter.when(() => disk.said !== "", "the files are read", next)
    },
    () => {
      const parts = disk.said.split("--\n")
      const onDisk = parts[0].split("\n").filter(name => name !== "").sort()
      const shown = []
      for (let i = 0; i < service.toasts.count; i++) shown.push(Notes.fileName(service.toasts.get(i)))
      check(onDisk.join() === shown.sort().join(),
        "of three hundred critical toasts, the files of the fifty-five on screen are there, and no other: " + onDisk.length)
      const history = Notes.parseFiles(parts[1] || "").map(row => row.summary).sort((a, b) => Number(a.split(" ")[1]) - Number(b.split(" ")[1]))
      const newest = Array.from({ length: 10 }, (_, i) => "critical " + (235 + i))
      check(history.join() === newest.join(), "and the history holds the newest ten of those trimmed: " + history.join())
      floodFrom = Date.now()
      longestGap = 0
      mostToasts = 0
      mostWaiting = 0
      beat.lastBeat = Date.now()
      beat.running = true
      flood(10000)
      waiter.seconds = 45
      waiter.when(() => appDone, "ten thousand critical notifications are answered", () => {
        const took = Date.now() - floodFrom
        check(took < 40000, "ten thousand critical notifications are answered within 40 s: " + took + " ms")
        check(mostToasts <= 55 && service.toasts.count === 55, "the shell holds 55 toasts at most all the while: " + mostToasts)
        check(longestGap < 2000, "and never stalls for 2 s: " + longestGap + " ms at most")
        check(mostWaiting <= 10000 + 200, "the files' jobs waiting are never more than one a notification: " + mostWaiting + " at most")
        finish()
      })
    },
  ]

  function next() {
    steps[step++]()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(next)
}
