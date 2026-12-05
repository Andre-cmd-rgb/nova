// platform: wayland
// stub: bin/stat stat-hang
// warns: PeerClosedError
// warns: QWaylandTextInputv3
import QtQuick
import Quickshell
import Quickshell.Io

// The file picker's list under the load an app can put on it, apart from
// file-picker-test.qml so that each stays well within its minute:
//   - a filter of 512 globs that each look along a name, on 100 names of
//     255 characters made for them (recheck193 H1: 56 ms a name, the shell
//     held 1.8 s at a time);
//   - a folder of 25,000 files, one made or removed each second while the
//     window is open (recheck193 H2: Qt's JS Map looks its keys up one by
//     one, and the shell was held 7 s at a time on 60,000);
//   - a folder whose mount never answers, the window closed on it: nothing
//     of its reading or watching may be left waiting.
// The shell's longest gap is counted from the moment the window, already
// drawn, is sent to the folder, and each read is timed.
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
  readonly property int huge: 25000

  // How many of the commands that read or watch a folder for a window are
  // alive, found by this test's runtime folder in their environment (as
  // file-picker-test.qml counts them); a stat that hangs is a sleep here.
  property int listers: -1
  Process {
    id: listerCount
    command: ["sh", "-c", "n=0; for e in $(grep -lxzF \"XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR\" /proc/[0-9]*/environ 2>/dev/null); do "
      + "p=${e%/environ}; p=${p#/proc/}; [ \"$p\" = $$ ] && continue; "
      + "case $(cat /proc/$p/comm 2>/dev/null) in find|head|sort|setpriv|sleep|stat) n=$((n + 1)) ;; "
      + "sh) case $(tr '\\0' '\\n' < /proc/$p/cmdline 2>/dev/null | sed -n 4p) in nova-folder*) n=$((n + 1)) ;; esac ;; esac; done; echo $n"]
    stdout: StdioCollector { onStreamFinished: test.listers = Number(this.text.trim()) }
  }
  function countListers() {
    test.listers = -1
    listerCount.running = true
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

  // Each read of the window's list, timed from its command's start to its
  // last row in.
  property real readFrom: 0
  property var reads: []
  Connections {
    target: test.picker && test.picker.window ? test.picker.window.folderList : null
    function onReadingChanged() {
      if (test.lister().reading) test.readFrom = Date.now()
    }
    function onRead() {
      test.reads = test.reads.concat([Date.now() - test.readFrom])
    }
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
      function () { return !picker.window && !app.connected },
      // ---- recheck193 H2: 25,000 files, one made or removed each second ----
      function () {
        make("mkdir -p huge && cd huge && i=100000 && while [ $i -lt " + (100000 + test.huge) + " ]; do : > \"IMG_$i.jpg\"; i=$((i + 1)); done")
      },
      function () { return !maker.running },
      function () { app.connected = true },
      function () { return app.connected },
      function () { say(pick({ folder: test.home + "/huge", filters: [{ name: "Images", globs: ["*.jpg", "*.png"] }] })) },
      function () { return idle() && win().count() === test.huge },
      function () { test.t0 = Date.now() },
      function () { return Date.now() - test.t0 > 500 },
      function () {
        test.reads = []
        test.gapStart()
        test.t0 = Date.now()
        make(": > huge/new1.jpg; sleep 1; : > huge/new2.jpg; rm huge/new1.jpg; sleep 1; : > huge/new3.jpg")
      },
      // Each change heard (the folder is looked at once a second) and read.
      function () { return !maker.running && Date.now() - test.t0 > 3500 && idle() },
      function () {
        gapTimer.running = false
        var slowest = Math.max.apply(null, test.reads.concat([0]))
        check(test.reads.length >= 2 && slowest < 2000, "a folder of 25,000 files, a file made or removed in it each second, is read again "
          + test.reads.length + " times, each in under 2 s: " + test.reads.join(", ") + " ms (15 and 35 s on 60,000, recheck193)")
        check(test.gapWorst < 200, "and the shell's longest gap is " + test.gapWorst + " ms, under 200 (7407 ms on 60,000, recheck193)")
        var w = win(), names = []
        for (var i = 0; i < w.count(); i++) if (w.nameAt(i).indexOf("new") === 0) names.push(w.nameAt(i))
        check(w.count() === test.huge + 2 && names.join() === "new2.jpg,new3.jpg", "the list ends with the folder's files: "
          + w.count() + " rows, " + names.join())
        w.cancel()
      },
      function () { return !picker.window && !app.connected },
      // ---- a folder whose mount does not answer, the window closed on it ----
      function () { make("mkdir -p hang") },
      function () { return !maker.running },
      function () { app.connected = true },
      function () { return app.connected },
      function () { say(pick({ folder: test.home + "/hang" })) },
      function () { return !!win() },
      function () { test.t0 = Date.now() },
      function () { return Date.now() - test.t0 > 1500 },
      function () { test.countListers() },
      function () { return test.listers >= 0 },
      function () {
        check(test.listers >= 2, "a folder whose mount does not answer holds its reading and watching: " + test.listers + " commands")
        win().cancel()
      },
      function () { return !picker.window && !app.connected },
      function () { test.t0 = Date.now() },
      function () { return Date.now() - test.t0 > 500 },
      function () { test.countListers() },
      function () { return test.listers >= 0 },
      function () {
        check(test.listers === 0, "the window closed, nothing of them is left waiting on it: " + test.listers
          + " commands (2 sh and 2 stat, recheck193)")
      }
    ]
    next.start()
  }
}
