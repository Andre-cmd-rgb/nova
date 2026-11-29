// stub: bin/nova-battery-limit nova-battery-limit
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Commons/ChargeRule.js" as ChargeRule

// The battery's charge as the shell shows it. ChargeRule's cases, as UPower's
// device cannot be faked: a battery plugged in and resting full after its
// charge reads 100%, a limit or a charge short of 95% leaves it as it is.
// Then Charge itself, with no UPower on the bus, as on a desktop: no battery,
// so no limit is read of itself; and the limit read from nova battery limit
// (a stub) as `nova-shell battery limitChanged` asks. And where the battery
// runs out: the charge from there, low and the hibernate by it, and Battery
// Life's file read as it changes.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  FileView { id: limitFile; path: Quickshell.env("HOME") + "/battery-limit.json"; printErrors: false }
  // Battery Life's file, where the test's state is: its home's.
  FileView { id: learnedFile; path: Quickshell.env("HOME") + "/.local/state/nova-batterylife/empty"; printErrors: false }
  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockLoading: true; printErrors: false }

  function calls() {
    callsFile.reload()
    var text = callsFile.text().trim()
    return text === "" ? [] : text.split("\n")
  }

  function rules() {
    // fraction, plugged, fully-charged, limited
    check(ChargeRule.level(0.99, true, true, false) === 1, "plugged in, charged and no limit, 99% reads full")
    check(ChargeRule.level(0.9896, true, true, false) === 1 && ChargeRule.level(0.949, true, true, false) === 1,
      "as shown in whole percent: 98.96% and 94.9% are 99% and 95%")
    check(ChargeRule.level(0.944, true, true, false) === 0.944, "short of 95% a stopped charge reads as it is")
    check(ChargeRule.level(0.96, true, true, true) === 0.96, "a battery a limit holds reads what it holds")
    check(ChargeRule.level(0.99, true, false, false) === 0.99, "a charge still under way reads as it is")
    check(ChargeRule.level(0.99, false, true, false) === 0.99, "unplugged, the battery's own")
    check(ChargeRule.resting(0.97, true, true, false) && !ChargeRule.resting(0.97, true, true, true),
      "resting is the same rule")
    check(ChargeRule.level(1.2, false, false, false) === 1 && ChargeRule.level(-1, false, false, false) === 0
      && ChargeRule.level(undefined, true, true, false) === 0, "out of range or nothing, kept to 0..1")

    // Where the battery runs out, as Battery Life's file says it.
    var found = ChargeRule.learned("battery\tSMP 5B11B79217 2895 90090000\nfull\t91120000\nempty\t11.18\nruns\t2\nhibernate\t12.96\n")
    check(Math.abs(found.empty - 0.1118) < 1e-9 && Math.abs(found.hibernate - 0.1296) < 1e-9,
      "the point learned and where Nova hibernates, as fractions of the gauge")
    check(JSON.stringify(ChargeRule.learned("battery\tx\nfull\t1\n")) === '{"empty":0,"hibernate":0}'
      && JSON.stringify(ChargeRule.learned("")) === '{"empty":0,"hibernate":0}', "nothing learned: the gauge's own zero")
    check(ChargeRule.learned("empty\t11\n").hibernate === 0, "  and with no hibernate (UPower's Ignore), none")
    check(ChargeRule.learned("hibernate\t13\n").hibernate === 0 && ChargeRule.learned("empty\tbanana\n").empty === 0
      && ChargeRule.learned("empty\t140\n").empty === 0, "a hibernate with no empty point, or a number out of range, is none")
    check(Math.round(ChargeRule.level(0.1118, false, false, false, 0.1118) * 100) === 0
      && Math.round(ChargeRule.level(0.32, false, false, false, 0.1118) * 100) === 23
      && ChargeRule.level(1, false, false, false, 0.1118) === 1, "the charge runs from it: 11% of the gauge is 0%, 32% is 23%, full is full")
    check(ChargeRule.level(0.05, false, false, false, 0.1118) === 0, "below it, 0%")
    check(ChargeRule.level(0.97, true, true, false, 0.1118) === 1, "resting full is full on it too")
    check(ChargeRule.low(10, true) && !ChargeRule.low(11, true) && !ChargeRule.low(5, false), "low: 10% shown or under, draining")
    check(ChargeRule.critical(0.1296, true, 0.1296) && !ChargeRule.critical(0.13, true, 0.1296)
      && !ChargeRule.critical(0.12, false, 0.1296), "hibernate: draining, down to where Nova hibernates")
    check(!ChargeRule.critical(0.01, true, 0), "  never where nothing is learned: UPower's own is the one")
  }

  property int step: 0
  property int tries: 0

  // Each step waits up to 5 s for what it asked to land.
  Timer {
    id: poll
    interval: 50
    repeat: true
    onTriggered: test.go()
  }

  function waitFor(ok) {
    if (ok || ++tries >= 100) {
      tries = 0
      return true
    }
    return false
  }

  function go() {
    if (step === 0) {
      // Half a second for a read that should not come.
      if (++tries < 10) return
      tries = 0
      check(!Charge.present && Charge.level === 0 && Charge.percent === 0 && !Charge.resting,
        "with no battery, nothing to show")
      check(calls().length === 0 && !Charge.limited, "nor any limit read")
      Charge.ipc.limitChanged()
      step = 1
    } else if (step === 1) {
      if (!waitFor(calls().length >= 1 && Charge.limited)) return
      check(Charge.limited, "asked, a limit on is read")
      check(JSON.stringify(calls()) === JSON.stringify(["nova-battery-limit --json"]), "from nova battery limit --json")
      limitFile.setText('{"kind":"threshold","limit":100,"on":false}\n')
      Charge.ipc.limitChanged()
      Charge.ipc.limitChanged()
      step = 2
    } else if (step === 2) {
      if (!waitFor(calls().length >= 3 && !Charge.limited)) return
      check(!Charge.limited, "asked again, read again: none")
      check(calls().length === 3, "asked twice while it reads, it reads once more after")
      limitFile.setText("not json\n")
      Charge.readLimit()
      step = 3
    } else if (step === 3) {
      if (!waitFor(calls().length >= 4)) return
      check(!Charge.limited, "an answer it cannot read is no limit")
      check(Charge.empty === 0 && Charge.hibernateAt === 0, "nothing learned: none")
      learnedFile.setText("empty\t11.18\nhibernate\t12.96\n")
      step = 4
    } else if (step === 4) {
      if (!waitFor(Charge.empty > 0)) return
      check(Math.abs(Charge.empty - 0.1118) < 1e-9 && Math.abs(Charge.hibernateAt - 0.1296) < 1e-9,
        "Battery Life's file, read as it is written")
      check(Charge.percent === 0 && !Charge.low && !Charge.critical, "  with no battery, still nothing to show or do")
      learnedFile.setText("battery\tx\n")
      step = 5
    } else if (step === 5) {
      if (!waitFor(Charge.empty === 0)) return
      check(Charge.empty === 0 && Charge.hibernateAt === 0, "forgotten: the gauge's zero again")
      poll.stop()
      console.log("DONE")
      Qt.quit()
    }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(() => {
    rules()
    limitFile.setText('{"kind":"threshold","limit":80,"on":true}\n')
    // Charge starts here, at its first use.
    Charge.limited
    poll.start()
  })
}
