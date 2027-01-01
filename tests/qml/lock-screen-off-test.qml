// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
// stub: bin/nova-brightness-display record
// stub: bin/nova-brightness-keyboard record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/lock" as Lock
import "plugins/osd/OsdModel.js" as Face
import "lib"

// How long the screens stay on under the lock after the last key: shell.json's
// idle.screenOff plugged in and idle.screenOffOnBattery on battery, 0 for
// never. The time is the behaviour, so it is measured.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}
  property var config: ({ idle: { screenOff: 2, screenOffOnBattery: 1 } })
  property QtObject fakeShell: QtObject {
    property var shellConfig: test.config
    property var panels: ({ itemOf: id => id === "nova.osd" ? test.osd : null })
  }
  property QtObject osd: QtObject { property var face: Face.parse({ value: 40 }) }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter {
    id: waiter
    seconds: 6
  }

  Component {
    id: maker
    Lock.Service {
      shell: test.fakeShell
      onBattery: false
    }
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function count(what) {
    calls.reload()
    return calls.text().split("\n").filter(line => line === what).length
  }

  Process {
    id: prepare
    command: ["sh", "-c", "printf '#!/bin/sh\\necho false\\n' >\"$(command -v hyprctl)\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => test.service.sessionOpen, "the session is open", test.pluggedIn)
    }
  }
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })

  // The screens go dark <ms> from now, a second late at most.
  function darkAfter(ms, what, then) {
    const from = Date.now()
    waiter.when(() => service.darkened, what, () => {
      const took = Date.now() - from
      check(took > ms - 150 && took < ms + 1000, `${what} (${took} ms)`)
      then()
    })
  }

  function pluggedIn() {
    service.lock()
    waiter.when(() => service.secure, "the lock is secure", () => {
      service.password.typed = "left here"
      service.stir()
      darkAfter(2000, "plugged in, the screens go dark two seconds after the last key", () => {
        check(Array.from(service.surfaces[0].contentItem.children).some(item => item.dark === true), "the lock screen knows")
        check(service.password.typed === "", "a password left in the field goes with them")
        waiter.when(() => count("nova-brightness-display off") === 1, "the screens are turned off", volume)
      })
    })
  }

  // A key that never reaches the lock screen, which the compositor hears all
  // the same. No key can be pressed here: the monitor let go says what one does.
  function volume() {
    const monitor = service.data.find(part => part && part.isIdle !== undefined)
    waiter.when(() => monitor.isIdle, "under dark screens any input is listened for", () => {
      monitor.enabled = false
      waiter.when(() => !service.darkened, "and one lights them", () => {
        Bottom.claim("osd", 1)
        check(service.level?.words === "40%", "the level it sets shows on the lock")
        osd.face = Face.parse({ message: "Launching" })
        check(service.level === null, "and no words of a program's do")
        Bottom.release("osd")
        darkAfter(2000, "for the time they always stay on", onBattery)
      })
    })
  }

  function onBattery() {
    service.onBattery = true
    check(service.darkened, "unplugged under a dark lock, they stay dark")
    const wakes = count("nova-system-wake")
    service.stir()
    check(!service.darkened, "a key lights them")
    darkAfter(1000, "on battery, they go dark after one second", () => {
      check(count("nova-system-wake") === wakes + 1, "and were lit by what lights everything else")
      unplugged()
    })
  }

  // The new time counts from the moment it is unplugged.
  function unplugged() {
    service.onBattery = false
    service.stir()
    service.onBattery = true
    darkAfter(1000, "unplugged under a lit lock, the battery's time counts", never)
  }

  function never() {
    config = { idle: { screenOff: 0, screenOffOnBattery: 1 } }
    service.onBattery = false
    service.stir()
    waiter.stays(() => !service.darkened, "set to never, they stay on", () => {
      service.onBattery = true
      darkAfter(1000, "and on battery they go dark all the same", checking)
    })
  }

  property int ran: 0
  function checking() {
    service.dark.triggered.connect(() => ran++)
    service.stir()
    service.password.checking = true
    waiter.when(() => ran > 0, "the time runs out", () => {
      check(!service.darkened, "they stay on while a password is checked")
      service.password.checking = false
      darkAfter(1000, "and go dark after the full time once it is", opened)
    })
  }

  function opened() {
    service.unlock()
    waiter.when(() => service.sessionOpen, "the lock opens", () => {
      check(!service.dark.running, "and nothing turns the screens off in an open session")
      finish()
    })
  }
}
