// stub: bin/nova-battery-limit nova-battery-limit
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import "Commons/ChargeRule.js" as ChargeRule
import "lib"

// The battery's charge as the shell shows it: ChargeRule's cases, then Charge
// itself with no UPower on the bus: no battery, and the limit read when
// `nova-shell battery limitChanged` asks.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // What the stand-in for nova-battery-limit answers.
  FileView { id: limitFile; path: Quickshell.env("HOME") + "/battery-limit.json"; blockWrites: true; printErrors: false }
  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  Waiter { id: waiter }

  function calls() {
    callsFile.reload()
    return callsFile.text().split("\n").filter(Boolean)
  }

  function rules() {
    // fraction, plugged, fully charged, limited
    check(ChargeRule.level(0.99, true, true, false) === 1, "plugged in, charged and no limit, 99% reads full")
    check(ChargeRule.level(0.9896, true, true, false) === 1 && ChargeRule.level(0.949, true, true, false) === 1,
      "as shown in whole percent: 98.96% and 94.9% are 99% and 95%")
    check(ChargeRule.level(0.944, true, true, false) === 0.944, "short of 95% a stopped charge reads as it is")
    check(ChargeRule.level(0.96, true, true, true) === 0.96, "a battery a limit holds reads what it holds")
    check(ChargeRule.level(0.99, true, false, false) === 0.99, "a charge still under way reads as it is")
    check(ChargeRule.level(0.99, false, true, false) === 0.99, "unplugged, the battery's own")
    check(ChargeRule.level(1.2, false, false, false) === 1 && ChargeRule.level(-1, false, false, false) === 0
      && ChargeRule.level(undefined, true, true, false) === 0, "out of range or nothing, kept to 0..1")
    check(ChargeRule.low(10, true) && !ChargeRule.low(11, true) && !ChargeRule.low(5, false), "low: 10% shown or under, draining")
  }

  function asked() {
    check(!Charge.present && Charge.level === 0 && Charge.percent === 0 && !Charge.low, "with no battery, nothing to show")
    check(!Charge.limitRead.running && calls().length === 0 && !Charge.limited, "nor any limit read")
    Charge.ipc.limitChanged()
    waiter.when(() => Charge.limited, "a limit on, once asked", again)
  }

  function again() {
    check(JSON.stringify(calls()) === JSON.stringify(["nova-battery-limit --json"]), "asked, a limit on is read from nova battery limit --json")
    limitFile.setText('{"kind":"threshold","limit":100,"on":false}\n')
    Charge.ipc.limitChanged()
    Charge.ipc.limitChanged()
    waiter.when(() => calls().length >= 3 && !Charge.limitRead.running, "another read after the one under way", () => {
      check(!Charge.limited && calls().length === 3, "asked twice while it reads, it reads once more after, and finds none")
      limitFile.setText('{"kind":"threshold","limit":80,"on":true}\n')
      Charge.readLimit()
      waiter.when(() => Charge.limited, "a limit on again", garbled)
    })
  }

  function garbled() {
    limitFile.setText("not json\n")
    Charge.readLimit()
    waiter.when(() => !Charge.limited, "no limit, by an answer that is not JSON", () => {
      check(calls().length === 5, "an answer it cannot read is no limit, not the one before")
      weak()
    })
  }

  // UPower's word alone: no charger's being in makes it less empty.
  function weak() {
    Charge.device = { isPresent: true, state: UPowerDeviceState.Discharging, percentage: 0.03 }
    check(Charge.plugged && Charge.draining && Charge.low && Charge.percent === 3, "drained with a weak charger in, it is low all the same")
    Charge.device = { isPresent: true, state: UPowerDeviceState.Charging, percentage: 0.03 }
    check(!Charge.draining && !Charge.low, "  and charging it is not")
    console.log("DONE")
    Qt.quit()
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    rules()
    limitFile.setText('{"kind":"threshold","limit":80,"on":true}\n')
    // Charge starts here, at its first use.
    Charge.limited
    Qt.callLater(asked)
  })
}
