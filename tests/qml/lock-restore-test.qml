// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock
import "lib"

// A shell that starts in a session another shell left locked takes the lock
// back before anything else, and shows nothing of the desktop on the way.
// hyprctl answers what $HOME/locked holds, and notes what it is asked.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  Component {
    id: maker
    Lock.Service {}
  }

  Process {
    id: sh
    property var after: null
    function run(script, then) {
      after = then
      command = ["sh", "-c", script]
      running = true
    }
    onExited: after()
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function called(what) {
    calls.reload()
    return calls.text().split("\n").filter(line => line.includes(what))
  }
  function delays() { return called("lockdead_screen_delay").map(line => /= (\d+) /.exec(line)[1]).join() }
  function hints() { return called("SetLockedHint").map(line => line.split(" ").pop()).join() }
  function drives() { return called("nova-automount").map(line => line.split(" ").pop()).join() }

  Component.onCompleted: Qt.callLater(() => {
    sh.run(`printf '#!/bin/sh\\necho "hyprctl $*" >>"$HOME/stub-calls"\\n[ "$1" != locked ] || cat "$HOME/locked" 2>/dev/null\\n' >"$(command -v hyprctl)"`, () => {
      service = maker.createObject(stage)
      waiter.when(() => called("hyprctl locked").length >= 2, "Hyprland is asked again until it answers", () => {
        check(!service.sessionOpen && !service.locked && drives() === "off", "until then the session is not taken for an open one")
        sh.run("echo true >\"$HOME/locked\"", left)
      })
    })
  })

  function left() {
    waiter.when(() => service.locked, "a lock left behind is taken back", () => {
      check(!service.sessionOpen, "and the session is never open on the way")
      waiter.when(() => service.secure && delays() === "0,1000", "the lock is secure", () => {
        check(delays() === "0,1000", "Hyprland covers the screens itself until it is, and only until then")
        check(hints() === "true" && drives() === "off", "logind hears of the lock, and no drive mounts")
        // As nova-sessiond writes it.
        sh.run(`cd "$XDG_RUNTIME_DIR/nova" && echo "1 0" >.logind && mv .logind logind`, () => {
          waiter.when(() => /^true(,true)+$/.test(hints()), "a logind started again hears of it too", opens)
        })
      })
    })
  }

  function opens() {
    service.unlock()
    waiter.when(() => service.sessionOpen && /^true(,true)+,false$/.test(hints()) && drives() === "off,on", "it opens, and both hear of it", again)
  }

  // A lock of an open session: nothing to cover, and nothing to ask first.
  function again() {
    service.previewing = true
    const from = Date.now()
    service.lock()
    check(!service.previewing, "a preview left open is not there to take the password after it")
    let took = 0
    const secure = () => { if (service.secure && !took) took = Date.now() - from }
    service.secureChanged.connect(secure)
    waiter.when(() => took > 0, "a lock is secure", () => {
      check(took < 400, `a lock is up at once (${took} ms)`)
      check(delays() === "0,1000", "and Hyprland is not told to cover the screens")
      service.unlock()
      check(service.lock() && !service.leaving, "asked for again while it opens, it stays")
      waiter.stays(() => service.secure && service.locked, "and is not let go", () => {
        service.unlock()
        waiter.when(() => service.sessionOpen, "it opens", another)
      })
    })
  }

  // hyprlock or swaylock takes the lock over and is opened, and Hyprland tells
  // the shell of neither.
  function another() {
    service.lock()
    waiter.when(() => service.secure, "the lock is secure", () => {
      service.doubt(false)
      waiter.stays(() => service.secure && service.locked, "Hyprland asked, a lock that holds stays", () => {
        sh.run("echo false >\"$HOME/locked\"", () => {
          service.doubt(false)
          waiter.when(() => service.sessionOpen, "one that another locker opened is over here too", () => {
            check(!service.secure, "and nothing takes the session for a locked one")
            service.lock()
            waiter.when(() => service.secure, "the lock is secure", lockedAgain)
          })
        })
      })
    })
  }

  function lockedAgain() {
    let lost = false
    service.secureChanged.connect(() => { if (!service.secure) lost = true })
    service.lock()
    waiter.when(() => lost && service.secure && service.locked, "and a lock asked for then is a new one", () => {
      service.unlock()
      waiter.when(() => service.sessionOpen, "it opens", finish)
    })
  }
}
