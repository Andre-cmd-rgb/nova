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

// The lock against screens that come and go, sway's headless outputs: it is
// on every one, those plugged in under it too, and it holds with any pulled.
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
    onExited: code => {
      test.check(code === 0, command[2])
      after()
    }
  }

  function names() { return Quickshell.screens.map(screen => screen.name).sort() }
  function made() { return names().find(name => name !== "HEADLESS-1") }
  function covered(count) {
    return service.secure && names().length === count && JSON.stringify(service.coveredScreens()) === JSON.stringify(names())
  }

  Component.onCompleted: Qt.callLater(() => {
    sh.run("printf '#!/bin/sh\\necho false\\n' >\"$(command -v hyprctl)\" && swaymsg create_output >/dev/null", () => {
      service = maker.createObject(stage)
      waiter.when(() => service.sessionOpen && names().length === 2, "the session is open, on two screens", both)
    })
  })

  function both() {
    service.lock()
    waiter.when(() => covered(2), "the lock is on both screens", () => {
      sh.run(`swaymsg output ${made()} unplug >/dev/null`, () => {
        waiter.when(() => covered(1), "it holds with one pulled", () => {
          sh.run("swaymsg create_output >/dev/null", added)
        })
      })
    })
  }

  // Never a moment in which the lock is not held.
  property bool opened: false
  Connections {
    target: test.service
    function onSecureChanged() { if (!test.service.secure) test.opened = true }
  }

  function added() {
    waiter.when(() => covered(2), "one plugged in under it is covered", () => {
      check(!opened, "the lock held all along")
      sh.run(`swaymsg output ${made()} unplug >/dev/null`, () => {
        waiter.when(() => covered(1), "it goes", () => {
          service.unlock()
          waiter.when(() => service.sessionOpen && service.coveredScreens().length === 0, "the lock opens on all of them", finish)
        })
      })
    })
  }
}
