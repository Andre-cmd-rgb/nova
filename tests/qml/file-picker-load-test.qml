// platform: wayland
// warns: PeerClosedError
// warns: QWaylandTextInputv3
import QtQuick
import Quickshell
import Quickshell.Io

// The file picker's list under the load an app can put on it, apart from
// file-picker-test.qml so that each stays well within its minute:
//   - a filter of 512 globs that each look along a name, on 100 names of
//     255 characters made for them (recheck193 H1: 56 ms a name, the shell
//     held 1.8 s at a time).
// The shell's longest gap is counted from the moment the window, already
// drawn, is sent to the folder, and the read is timed.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Loader {
    id: loader
    source: "file://" + Quickshell.env("TEST_PLUGINS") + "/file-picker/FilePicker.qml"
  }
  readonly property var picker: loader.item
  readonly property string home: Quickshell.env("HOME")

  Socket {
    id: app
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/file-picker.sock"
    parser: SplitParser { onRead: data => {} }
  }

  function say(object) {
    app.write(JSON.stringify(object) + "\n")
    app.flush()
  }

  function pick(extra) {
    return Object.assign({
      type: "pick", mode: "open", multiple: false, title: "", app: "", accept: "", folder: test.home, name: "", select: "",
      files: [], filters: [], filter: 0, choices: [], places: [], hidden: false
    }, extra)
  }

  function win() { return picker.window }
  function lister() { return picker && picker.window ? picker.window.folderList : null }
  function idle() { var l = lister(); return !!l && !l.loading && !l.reading && l.work === null }

  // The folders, made as each part begins.
  Process {
    id: maker
    workingDirectory: test.home
  }
  function make(script) {
    maker.command = ["sh", "-c", script]
    maker.running = true
  }

  // 512 globs of one "*" inside and one at the end, 32 characters each,
  // within every rule nova-sessiond holds an app's globs to, and names that
  // each glob must be looked for along.
  readonly property var craftGlobs: {
    var letters = "cdefghijkl", globs = []
    for (var x = 0; x < 10; x++) for (var y = 0; y < 10; y++) for (var z = 0; z < 10; z++)
      if (globs.length < 512) globs.push("a*" + "b".repeat(26) + letters[x] + letters[y] + letters[z] + "*")
    return globs
  }

  // The longest the shell's thread went without a turn, from gapStart() on:
  // this timer's ticks come late by as much.
  property real gapLast: 0
  property real gapWorst: 0
  Timer {
    id: gapTimer
    interval: 20
    repeat: true
    onTriggered: {
      var now = Date.now()
      test.gapWorst = Math.max(test.gapWorst, now - test.gapLast)
      test.gapLast = now
    }
  }
  function gapStart() {
    test.gapLast = Date.now()
    test.gapWorst = 0
    gapTimer.running = true
  }

  property real t0: 0
  property var steps: []
  property int tries: 0
  Timer {
    id: next
    interval: 50
    onTriggered: {
      if (test.steps.length === 0) {
        console.log("DONE")
        Qt.quit()
        return
      }
      if (test.steps[0]() === false && test.tries < 300) {
        test.tries++
      } else {
        if (test.tries >= 300) check(false, "a step that never came true (" + test.steps.length + " left)")
        test.tries = 0
        test.steps.shift()
      }
      next.restart()
    }
  }

  Component.onCompleted: {
    steps = [
      // ---- recheck193 H1: 512 globs that look along 100 long names ----
      function () {
        make("mkdir -p empty craft && cd craft && b=$(printf 'b%.0s' $(seq 250)) && i=1000 && "
          + "while [ $i -lt 1100 ]; do : > \"a$b$i\"; i=$((i + 1)); done")
      },
      function () { return !maker.running },
      function () { app.connected = true },
      function () { return app.connected },
      function () { say(pick({ folder: test.home + "/empty", filters: [{ name: "Crafted", globs: test.craftGlobs }] })) },
      function () { return idle() },
      function () { test.t0 = Date.now() },
      // The window drawn, and the shell at rest.
      function () { return Date.now() - test.t0 > 500 },
      function () {
        test.gapStart()
        test.t0 = Date.now()
        win().navigate(test.home + "/craft")
      },
      function () { return win().folder === test.home + "/craft" && idle() },
      function () {
        var took = Date.now() - test.t0
        gapTimer.running = false
        check(took < 2000, "100 names of 255 characters, each looked for by 512 globs along it, are read in "
          + took + " ms, under 2 s (16.8 s for 300, recheck193)")
        check(test.gapWorst < 100, "and the shell's longest gap is " + test.gapWorst + " ms, under 100 (1851 ms, recheck193)")
        win().cancel()
      },
      function () { return !picker.window && !app.connected }
    ]
    next.start()
  }
}
