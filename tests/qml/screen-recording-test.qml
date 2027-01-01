import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/bar/widgets" as Widgets
import "plugins/menu" as Menu

// Whether a screen recording runs, as the indicators' service finds it, with
// a process of the test's own for the recorder: looked for as a bar holds
// the service, and when told; the light goes out as the recorder ends,
// however it does, with nobody telling. The menu's Stop Recording goes by
// the same answer.
ShellRoot {
  id: test

  property QtObject copy: QtObject {}
  property Widgets.RecorderSearch service: Widgets.RecorderSearch {
    finder: ["sh", "-c", 'echo look >>"$HOME/looks"; pid=$(cat "$HOME/pids") && grep -q sleep /proc/$pid/cmdline && echo $pid']
  }
  property Menu.MenuSource source: Menu.MenuSource {
    apps: null
    shell: ({ serviceFor: id => id === "nova.indicators" ? test.service : null })
  }

  Waiter {
    id: waiter
    seconds: 8
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function looks() {
    lookFile.reload()
    return lookFile.text().split("\n").length - 1
  }

  FileView {
    id: lookFile
    path: Quickshell.env("HOME") + "/looks"
    blockAllReads: true
    printErrors: false
  }

  Process {
    id: recorder
    command: ["sh", "-c", 'echo $$ >"$HOME/pids"; echo up; exec sleep 50']
    stdout: SplitParser { onRead: test.started() }
  }

  Component.onCompleted: Qt.callLater(begin)

  function begin() {
    same([service.looked, source.shellFacts().recording], [false, null], "with no bar to show it nothing is looked for, and the menu looks by itself")
    service.hold(copy)
    waiter.when(() => service.looked, "it looks", () => {
      same([service.found, source.shellFacts().recording], [false, false], "none runs, and the menu has no Stop Recording")
      recorder.running = true
    })
  }

  function started() {
    service.look()
    waiter.when(() => service.found, "a recorder is found", () => {
      same([source.shellFacts().recording, looks()], [true, 2], "told of a recorder, it finds it with one look, and the menu has Stop Recording")
      recorder.signal(9)
      waiter.when(() => !service.found, "the light goes out", () => {
        same(looks(), 3, "the recorder killed, the light goes out after one look more")
        service.release(copy)
        same([service.wanted, service.looked], [false, false], "with the last bar gone, it rests")
        finish()
      })
    })
  }
}
