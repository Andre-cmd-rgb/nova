// platform: wayland
// warns: PeerClosedError
// warns: QWaylandTextInputv3
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"

// The file picker under load: a folder of 25,000 files, read, looked through
// and read again as files come and go, with a filter of 512 globs on it; and a
// folder on a drive that does not answer, left for another and closed on. The
// shell is never held: its longest gap is counted, and no command is left
// behind.
ShellRoot {
  id: test

  property string heard: ""

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Loader {
    id: loader
    source: "file://" + Quickshell.env("TEST_PLUGINS") + "/file-picker/FilePicker.qml"
  }
  readonly property var win: loader.item ? loader.item.window : null
  readonly property string home: Quickshell.env("HOME")

  Socket {
    id: app
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/file-picker.sock"
    parser: SplitParser { onRead: data => test.heard = data }
  }

  Waiter {
    id: waiter
    seconds: 20
    beatLooks: 40
  }

  Process {
    id: sh
    property var then: null
    stdout: StdioCollector { id: said }
    onExited: then(said.text.trim())
  }
  function run(script, then) {
    sh.then = then
    sh.command = ["sh", "-c", script, "sh", home]
    sh.running = true
  }

  // The longest the shell went without a turn: this timer's ticks come late by
  // as much.
  property real last: 0
  property real gap: 0
  Timer {
    interval: 10
    repeat: true
    running: true
    onTriggered: {
      const now = Date.now()
      test.gap = Math.max(test.gap, now - test.last)
      test.last = now
    }
  }
  property real since: 0
  function start() {
    since = last = Date.now()
    gap = 0
  }

  function pick(folder, filters, then) {
    app.connected = true
    waiter.when(() => app.connected && !win, "the picker listens", () => {
      app.write(JSON.stringify({ type: "pick", mode: "open", multiple: true, folder: folder, filters: filters }) + "\n")
      app.flush()
      waiter.when(() => win, "a window", then)
    })
  }

  // The commands still reading or watching for a window: this test's, by its
  // runtime folder in their environment.
  function left(then) {
    run("sleep 0.3; for e in $(grep -lxzF \"XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR\" /proc/[0-9]*/environ 2>/dev/null); do "
      + "cat ${e%environ}comm 2>/dev/null; done | grep -xE 'find|head|sort|setpriv|gio|sleep'", then)
  }

  // A find that never ends in a folder named so, as on a drive that is gone,
  // and one that is slow to.
  Component.onCompleted: run("cd \"$1\"; mkdir -p huge hang; : >later.txt; seq -f 'huge/Scan %g.jpg' 25000 | tr '\\n' '\\0' | xargs -0 touch; : >huge/notes.txt; : >'huge/The one.png'; "
    + "printf '#!/bin/sh\\ncase \"$*\" in *hang*) exec sleep 1000 ;; *later*) sleep 1 ;; esac; exec /usr/bin/find \"$@\"\\n' >\"${PATH%%:*}/find\"; chmod +x \"${PATH%%:*}/find\"", huge)

  function huge() {
    const globs = ["*.jpg", "*.png"]
    for (let i = 0; i < 510; i++) globs.push("*a*.x" + i)
    // The window is up first: how long it takes to come is not the folder's.
    pick(home, [{ name: "Images", globs: globs }], () => waiter.when(() => win.count() === 2, "the folder above", () => {
      start()
      win.navigate(home + "/huge")
      waiter.when(() => win.count() === 25001, "all of 25,000 files", () => {
        const took = Date.now() - since
        check(took < 3000, "25,000 files are there in " + took + " ms, sorted and by a filter of 512 globs")
        check(gap < 150, "the shell went on meanwhile: " + gap + " ms at most")
        check(win.nameAt(24999) === "Scan 25000.jpg", "in the order a person counts")
        win.fileList.contentY = 20000
        start()
        win.findInput.text = "the one"
        check(Date.now() - since < 150 && win.count() === 1, "one of them is found in " + (Date.now() - since) + " ms")
        win.findInput.text = ""
        win.fileList.contentY = 20000
        start()
        run("cd \"$1/huge\"; for i in 1 2 3 4 5; do : >new$i.png; sleep 0.2; done; rm new1.png", () =>
          waiter.when(() => win.count() === 25005, "files that come and go are followed", () => {
            check(gap < 150, "and the shell goes on: " + gap + " ms at most")
            check(win.fileList.contentY === 20000, "the list where it was")
            win.cancel()
            all()
          }))
      })
    }))
  }

  // More than a command's words may be.
  function all() {
    const deep = home + "/" + "long ".repeat(40).trim()
    run("mv \"$1/huge\" \"$1/" + deep.slice(home.length + 1) + "\"", () => pick(deep, [], () => waiter.when(() => win.count() === 25006, "the same files, at a long path", () => {
      heard = ""
      win.selectAll()
      win.accept()
      waiter.when(() => heard !== "", "all of them are answered", () => {
        const paths = JSON.parse(heard).paths
        check(paths.length === 25006 && paths.includes(deep + "/The one.png"), "all of them chosen are answered with: " + paths.length)
        run("mv \"$1/" + deep.slice(home.length + 1) + "\" \"$1/huge\"", hang)
      })
    })))
  }

  function hang() {
    pick(home, [], () => waiter.when(() => win.count() === 3, "a folder", () => {
      // A path typed, and given up for another place before it was found.
      win.openLocation(home + "/later.txt")
      win.locationInput.accepted()
      win.navigate(home + "/huge")
      waiter.stays(() => win && !win.done && win.folder === home + "/huge", "a file looked for is not answered with once another folder is gone to", () => {
        win.cancel()
        hanging()
      })
    }))
  }

  function hanging() {
    pick(home + "/hang", [], () => waiter.when(() => win.waited === 1, "a folder that does not answer says it is opening", () => {
      win.navigate(home)
      waiter.when(() => win.count() === 3, "and another can be gone to meanwhile", () => {
        win.navigate(home + "/hang")
        waiter.when(() => win.waited === 2, "after a while it says what may be wrong", () =>
          run("grim /tmp/nova-shots/capture/picker-hang.png", () => {
            win.cancel()
            waiter.when(() => !win, "the window goes at once", () => left(names => {
              check(names === "", "and leaves nothing behind" + (names ? ": " + names : ""))
              run("rm \"${PATH%%:*}/find\"", () => {
                console.log("DONE")
                Qt.quit()
              })
            }))
          }))
      })
    }))
  }
}
