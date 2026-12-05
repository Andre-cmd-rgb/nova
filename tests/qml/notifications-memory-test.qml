// quickshell: pixel-data-sizes.patch
// bus: session
// stub: bin/dbus-app dbus-app
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import "lib"

// What a notification's picture costs the shell, whatever size its app
// sends: Quickshell 0.3.2 kept the bytes sent, up to 64 MiB for a picture of
// 4096 by 4096 pixels, and gave every Image showing it the picture whole,
// another 64 MiB, whatever size the Image asked for. A critical
// notification stays until it is closed, so an app sending a few dozen of
// them could have the shell killed for its memory. Nova's Quickshell keeps
// a picture at most 256 pixels a side, scaled down to that, its shape kept,
// and gives an Image no more than the size it asks for
// (packaging/quickshell/pixel-data-sizes.patch). Checked, on a bus of the
// test's own, with a stand-in app (stubs/dbus-app):
//
//   - a picture of 2048 by 1024 is 256 by 128 shown at its own size, and 40
//     by 20 in an Image that asks for 40 by 40, as a toast's badge does;
//   - ten notifications of 2048 by 2048 pixels, each shown and drawn at 40
//     by 40, add less than 32 MiB to what the shell holds (some 3 MiB):
//     0.3.2 and the patch before this cap held 322 to 396 MiB more (the
//     bytes sent, the pictures given to the Images and what was drawn from
//     them), the cap without the scaling to the size asked for 8 MiB (which
//     the check before this one finds), and pictures that are dropped
//     16 MiB, for their way through the bus.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  property bool finished: false
  function finish() {
    finished = true
    console.log("DONE")
    Qt.quit()
  }

  // Ten pictures of 16 MiB through the bus take a moment on a busy machine.
  Waiter {
    id: waiter
    seconds: 30
  }

  // What the server got, by summary.
  property var notes: ({})
  property int count: 0
  NotificationServer {
    imageSupported: true
    onNotification: note => {
      note.tracked = true
      test.notes[note.summary] = note
      test.count++
    }
  }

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
  function run(args) {
    appDone = false
    app.exec(["dbus-app"].concat(args))
  }

  // The memory the shell holds, in MiB: its resident set, counted page by
  // page (status's VmRSS is the kernel's running count, which lags).
  FileView {
    id: status
    path: "/proc/self/smaps_rollup"
    blockAllReads: true
    printErrors: false
  }
  function resident() {
    status.reload()
    const found = /\nRss:\s*(\d+)\s*kB/.exec(String(status.text() || ""))
    return found ? Number(found[1]) / 1024 : NaN
  }

  FloatingWindow {
    implicitWidth: 120
    implicitHeight: 60
    color: "black"

    Image { id: whole; width: 16; height: 16 }
    Image { id: badge; x: 20; width: 40; height: 40; sourceSize: Qt.size(40, 40) }

    // The ten, each as a toast shows it.
    Item {
      id: shown
      x: 64
      width: 40
      height: 40

      Repeater {
        id: toasts
        model: 0
        Image {
          required property int index
          width: 40
          height: 40
          sourceSize: Qt.size(40, 40)
          source: test.notes["critical " + index]?.image ?? ""
        }
      }
    }
  }

  property real before: 0

  property int step: 0
  readonly property var steps: [
    () => {
      run(["notify", "1", "normal", "2048x1024:8192:4:4080c0ff"])
      waiter.when(() => appDone && notes["normal 0"], "a notification of 2048 by 1024 pixels comes", next)
    },
    () => {
      whole.source = notes["normal 0"].image
      badge.source = notes["normal 0"].image
      waiter.when(() => whole.status === Image.Ready && badge.status === Image.Ready, "its picture loads", next)
    },
    () => {
      check(whole.implicitWidth === 256 && whole.implicitHeight === 128,
        "a picture of 2048 by 1024 is kept at 256 by 128: " + whole.implicitWidth + "x" + whole.implicitHeight)
      check(badge.implicitWidth === 40 && badge.implicitHeight === 20,
        "and given at 40 by 20 to an Image that asks for 40 by 40: " + badge.implicitWidth + "x" + badge.implicitHeight)
      before = resident()
      check(before > 0, "the shell's memory is read: " + Math.round(before) + " MiB")
      run(["notify", "10", "critical", "2048x2048:8192:4:4080c0ff"])
      waiter.when(() => appDone && count === 11, "ten notifications of 2048 by 2048 pixels come", next)
    },
    () => {
      toasts.model = 10
      waiter.when(() => {
        for (let i = 0; i < toasts.count; i++) if (toasts.itemAt(i)?.status !== Image.Ready) return false
        return toasts.count === 10
      }, "their pictures load", next)
    },
    () => {
      // Drawn, so that what is drawn from them counts too.
      let drawn = false
      shown.grabToImage(() => { drawn = true })
      waiter.when(() => drawn, "they are drawn", next)
    },
    () => {
      const added = resident() - before
      check(added < 32, "ten notifications of 2048 by 2048 pixels, each shown at 40 by 40, add under 32 MiB: " + Math.round(added) + " MiB")
      finish()
    },
  ]

  function next() {
    steps[step++]()
  }

  Component.onCompleted: next()
}
