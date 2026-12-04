// stub: bin/batterylife record
// stub: bin/batterylife-full sample-fails
// stub: bin/nova-power-profile nova-power-profile
// warns: Battery Life: nova-battery: could not record a sample
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/batterylife" as BatteryLife

// Battery Life's service, against a stub of its CLI that notes each call: a
// sample as it starts, and the record read after a sample only while
// something holds the service (the bar's widget, the Settings page), at
// once as the first comes; and the sampling
// intervals from the CLI's config file, read as it is made, written and
// removed, with no process. A read after a sample is asked as the sample
// ends, and settles first: "no read" is checked as the sample has ended,
// with no read settling or running. And a sample that cannot be recorded:
// the first line it says goes to the shell's log, the journal (the warning
// this test expects); a second does not, and would fail the run.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string config: home + "/.config/nova-batterylife/config"
  readonly property string read: "batterylife json --days 7 --sessions 12"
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

  FileView { id: callsFile; path: test.home + "/stub-calls"; blockAllReads: true; printErrors: false }
  FileView { id: configFile; path: test.config; printErrors: false; onSaved: test.saved() }

  // The calls of the CLI, or of <command>.
  function calls(command) {
    callsFile.reload()
    const of = (command || "batterylife") + " "
    return String(callsFile.text()).trim().split("\n").filter(line => line.startsWith(of))
  }

  property var then: null
  function write(text, next) {
    then = next
    configFile.setText(text)
  }
  function saved() {
    const next = then
    then = null
    if (next) next()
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

  // No sample, read or read to come under way.
  function quiet() {
    return !service.sampler.running && !service.readSettle.running && !service.reader.running
  }

  // What reads there are after a sample that has ended: the settling and the
  // read, then the calls from <from> on.
  function afterSample(from) {
    return [service.readSettle.running, service.reader.running, calls().slice(from)]
  }

  Component {
    id: made
    BatteryLife.Service {}
  }

  Component.onCompleted: Qt.callLater(() => {
    service = made.createObject(stage, { helper: "batterylife" })
    when(() => calls().length > 0 && service.configWatched && !service.sampler.running, unheld, "a sample as it starts")
  })

  function unheld() {
    check("a sample as it starts, and with nothing showing it, no read", afterSample(0), [false, false, ["batterylife sample"]])
    service.hold()
    when(() => calls().length >= 2 && quiet(), held, "the first to hold it reads at once")
  }

  function held() {
    check("the first to hold it reads at once", calls().slice(1), [read])
    service.hold()
    service.sample()
    when(() => calls().length >= 4 && quiet(), () => {
      check("held, a sample is read", calls().slice(2), ["batterylife sample", read])
      service.release()
      check("released once of twice, still held", service.holds, 1)
      service.release()
      service.release()
      check("released by both, and once too often, held by none", service.holds, 0)
      service.sample()
      when(() => calls().length >= 5 && !service.sampler.running, () => {
        check("held by none, a sample is not read", afterSample(4), [false, false, ["batterylife sample"]])
        check("no power modes: the bar's panel holds those itself (Commons/PowerModes)", calls("nova-power-profile"), [])
        settings()
      }, "the sample")
    }, "the sample and its read")
  }

  function settings() {
    check("no config file: the defaults", [service.batteryInterval, service.acInterval], [60, 300])
    write("# by hand\n  SAMPLE_INTERVAL = 90\r\nAC_INTERVAL=5\nSAMPLE_INTERVAL=120 \n", () => {
      when(() => service.batteryInterval !== 60, () => {
        check("the file made: the last of a key, and the default for one under ten seconds", [service.batteryInterval, service.acInterval], [120, 300])
        write("AC_INTERVAL=600\n", () => {
          when(() => service.acInterval === 600, () => {
            check("written again: read again, a key gone back to its default", [service.batteryInterval, service.acInterval], [60, 600])
            removeConfig.running = true
          }, "the file written again is read")
        })
      }, "the file made is read")
    })
  }

  function failing() {
    check("a sample recorded says nothing", service.sampler.said, false)
    const failed = made.createObject(stage, { helper: "batterylife-full" })
    when(() => calls("batterylife-full").length > 0 && !failed.sampler.running && failed.sampler.said, () => {
      check("a sample not recorded says why, its first line", failed.sampler.said, true)
      finish()
    }, "a sample not recorded says why")
  }

  Process {
    id: removeConfig
    command: ["rm", "-f", test.config]
    onExited: test.when(() => test.service.acInterval === 300, () => {
      test.check("removed: the defaults", [test.service.batteryInterval, test.service.acInterval], [60, 300])
      test.check("and not one process for the settings", test.calls().filter(line => line.indexOf("config") >= 0), [])
      test.failing()
    }, "the file removed is read")
  }
}
