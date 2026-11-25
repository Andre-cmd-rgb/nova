// stub: bin/batterylife record
// stub: bin/nova-power-profile nova-power-profile
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/batterylife" as BatteryLife

// Battery Life's live draw (nova battery live on): the battery's power_now,
// read every two seconds while a bar entry holds liveDraw and the computer
// is on battery, and nothing read and nothing shown otherwise. The battery is
// a folder of the scratch home, in /sys/class/power_supply's place.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string supplies: home + "/supplies"
  property var service: null
  property Item stage: Item {}

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  // Waits for <done> to hold, then calls <next>; fails <what> after 5 s.
  function when(done, next, what) {
    waiter.done = done
    waiter.next = next
    waiter.what = what
    waiter.left = 100
    waiter.start()
  }
  Timer {
    id: waiter
    property var done: null
    property var next: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (done()) {
        stop()
        next()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  // <next> after <ms>, for what must not come.
  function later(ms, next) {
    pause.next = next
    pause.interval = ms
    pause.restart()
  }
  Timer {
    id: pause
    property var next: null
    onTriggered: next()
  }

  // The battery's reading, in µW.
  property var then: null
  function draw(microwatts, next) {
    then = next
    powerFile.setText(microwatts + "\n")
  }
  FileView {
    id: powerFile
    path: test.supplies + "/BAT0/power_now"
    printErrors: false
    onSaved: {
      const next = test.then
      test.then = null
      if (next) next()
    }
  }

  Process {
    id: makeSupplies
    command: ["mkdir", "-p", test.supplies + "/BAT0"]
    onExited: test.draw(12345678, test.begin)
  }

  Component {
    id: made
    BatteryLife.Service {}
  }

  Component.onCompleted: makeSupplies.running = true

  function begin() {
    service = made.createObject(stage, {
      helper: "batterylife", powerSupplies: test.supplies, liveBattery: "BAT0", onBattery: true
    })
    later(2500, () => {
      check("with nothing holding it, no reading", service.liveWatts, 0)
      service.liveDraw.hold()
      when(() => service.liveWatts > 0, first, "held on battery, the battery's reading")
    })
  }

  function first() {
    check("held on battery, the battery's reading, in watts", service.liveWatts, 12.345678)
    draw(-20500000, () => when(() => service.liveWatts !== 12.345678, second, "the next reading, two seconds on"))
  }

  function second() {
    check("the next reading, a negative one as its size", service.liveWatts, 20.5)
    service.onBattery = false
    check("plugged in, none", service.liveWatts, 0)
    draw(7000000, () => later(2500, () => {
      check("plugged in, none read", service.liveWatts, 0)
      service.onBattery = true
      when(() => service.liveWatts > 0, () => {
        check("on battery again, read at once", service.liveWatts, 7)
        service.liveDraw.release()
        service.liveDraw.release()
        check("released, and once too often, held by none", service.liveDraw.holds, 0)
        check("and none shown", service.liveWatts, 0)
        draw(9000000, () => later(2500, () => {
          check("held by none, none read", service.liveWatts, 0)
          finish()
        }))
      }, "on battery again, a reading")
    }))
  }
}
