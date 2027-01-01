// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "plugins/lock" as Lock
import "lib"

// The keyboard's layouts under the lock: the first one as it comes, the one in
// use named, and the one before it back after.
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

  TestCase {
    id: keys
    when: false
  }

  // hyprctl has one keyboard of two layouts, the second in use.
  function keyboard(at, layout) {
    return JSON.stringify({ keyboards: [{ name: "laptop", layout: layout || "us,de", active_layout_index: at, active_keymap: at ? "German" : "English (US)" }] })
  }
  Process {
    id: prepare
    command: ["sh", "-c", `printf '%s' '${test.keyboard(1)}' >"$HOME/devices.json"
      printf '#!/bin/sh\\necho "hyprctl $*" >>"$HOME/stub-calls"\\ncase $* in locked) echo false ;; "-j devices") cat "$HOME/devices.json" ;; esac\\n' >"$(command -v hyprctl)"`]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => service.sessionOpen && service.layouts.at === 1, "the session is open, and types German", test.locked)
    }
  }
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function switches() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.includes("switchxkblayout")).map(line => line.split(" ").pop()).join()
  }

  function mark() {
    const queue = [service.surfaces[0].contentItem]
    while (queue.length) {
      const item = queue.shift()
      if (item.iconText === "\u{F030C}") return item
      for (const child of item.children) queue.push(child)
    }
    return null
  }

  function locked() {
    service.lock()
    waiter.when(() => service.secure && switches() === "0", "the lock takes the first layout, the password's", () => {
      service.layouts.take(keyboard(0))
      check(mark().visible && mark().text === "US", "and names it")
      keys.parent = service.surfaces[0].contentItem
      keys.mouseClick(mark())
      waiter.when(() => switches() === "0,1", "a click takes the next", () => {
        service.layouts.take(keyboard(1))
        check(mark().text === "DE", "and that one is named")
        keys.keyClick("a")
        check(service.password.typed === "a", "the keys still go to the field")
        service.layouts.take(keyboard(0))
        service.unlock()
        waiter.when(() => service.sessionOpen && switches() === "0,1,1", "the lock opens, and the layout from before is back", one)
      })
    })
  }

  function one() {
    service.layouts.take(keyboard(0, "us"))
    service.lock()
    waiter.when(() => service.secure, "the lock is secure", () => {
      check(!mark().visible, "with one layout nothing is named")
      service.unlock()
      waiter.when(() => service.sessionOpen, "it opens", finish)
    })
  }
}
