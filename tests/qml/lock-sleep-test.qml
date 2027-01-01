// platform: wayland
// stub: bin/hyprctl record
// stub: bin/busctl record
// stub: bin/nova-automount record
// stub: bin/nova-system-wake record
// stub: bin/nova-brightness-display record
// stub: bin/nova-brightness-keyboard record
// stub: bin/nova-system-sleep record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/lock" as Lock
import "lib"

// Locked, dark and on battery for shell.json's idle.sleepOnBattery, the
// computer sleeps, unless nova-system-sleep finds something at work: then it is
// asked again after the same time. Plugged in, lit or set to never, it is not.
ShellRoot {
  id: test

  property var service: null
  property Item stage: Item {}
  property var config: ({ idle: { screenOff: 1, screenOffOnBattery: 1, sleepOnBattery: 2 } })
  property QtObject fakeShell: QtObject { property var shellConfig: test.config }

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter {
    id: waiter
    seconds: 6
  }

  Component {
    id: maker
    Lock.Service {
      shell: test.fakeShell
      onBattery: true
    }
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function asked() {
    calls.reload()
    return calls.text().split("\n").filter(line => line === "nova-system-sleep unused").length
  }

  // With ~/at-work something is.
  Process {
    id: prepare
    command: ["sh", "-c", "printf '#!/bin/sh\\necho false\\n' >\"$(command -v hyprctl)\"; "
      + "printf '[ ! -e \"$HOME/at-work\" ] || { echo \"An app: Copying\"; exit 1; }\\n' >>\"$(command -v nova-system-sleep)\"; touch \"$HOME/at-work\""]
    onExited: {
      test.service = maker.createObject(test.stage)
      waiter.when(() => test.service.sessionOpen, "the session is open", test.locked)
    }
  }
  Component.onCompleted: Qt.callLater(() => { prepare.running = true })

  Process {
    id: finished
    command: ["sh", "-c", "rm \"$HOME/at-work\""]
    onExited: test.slept()
  }

  property double since: 0
  function locked() {
    service.lock()
    waiter.when(() => service.darkened, "the screens go dark", () => {
      since = Date.now()
      check(asked() === 0, "the computer does not sleep with them")
      waiter.when(() => asked() === 1, "it does two seconds after", kept)
    })
  }

  function kept() {
    const took = Date.now() - since
    check(took > 1850 && took < 3000, `and no sooner (${took} ms)`)
    waiter.when(() => asked() === 2 && !service.asleep, "kept awake by an app at work, it asks again", () => {
      check(Date.now() - since > 3850, "after the same time")
      Wake.woke()
      check(service.darkened, "a clock that is set lights nothing meanwhile")
      finished.running = true
    })
  }

  function slept() {
    const before = asked()
    waiter.when(() => asked() === before + 1, "nothing at work any more, it sleeps", () => {
      waiter.stays(() => service.darkened, "dark", () => {
        Wake.woke()
        check(!service.darkened, "and is lit as it wakes, whatever woke it")
        waiter.when(() => service.darkened, "nobody there, it goes dark again", stirred)
      })
    })
  }

  function stirred() {
    service.stir()
    check(!service.darkened && service.sleepAfter === 0, "a key, and no sleep is on its way")
    service.onBattery = false
    waiter.when(() => service.darkened, "plugged in, the screens go dark", () => {
      check(service.sleepAfter === 0, "and the computer stays awake")
      service.onBattery = true
      check(service.sleepAfter === 2000, "until it is unplugged")
      config = { idle: { screenOffOnBattery: 1, sleepOnBattery: 0 } }
      check(service.sleepAfter === 0, "set to never, it stays awake on battery too")
      config = { idle: { screenOffOnBattery: 1 } }
      check(service.sleepAfter === 900000, "and with nothing set it has fifteen minutes")
      service.unlock()
      waiter.when(() => service.sessionOpen, "the lock opens", () => {
        check(service.sleepAfter === 0, "and an open session does not sleep")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
