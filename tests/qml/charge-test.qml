// stub: bin/nova-battery-limit nova-battery-limit
// stub: bin/nova-battery nova-battery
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
// runs out: the charge from there, a charge limit fixed on it, low and the
// hibernate by it, the bounds on what is read, and Battery Life's file
// followed as it changes, read through `nova battery empty --json` (a stub),
// which checks that it is the battery's in now.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // What the stub of nova battery limit --json answers, written before
  // setText returns: written on a thread of its own, it was not always there
  // yet for the read asked next, which found the file before.
  FileView { id: limitFile; path: Quickshell.env("HOME") + "/battery-limit.json"; blockWrites: true; printErrors: false }
  // What the stub of nova battery empty --json answers.
  FileView { id: answerFile; path: Quickshell.env("HOME") + "/battery-empty.json"; blockWrites: true; printErrors: false }
  // Battery Life's file, where the test's state is: its home's. Written
  // before setText returns too: Quickshell writes on its thread to a copy it
  // syncs to disk and then renames into place, which could land after the
  // test had removed the file (Forget while a read runs, below).
  FileView { id: learnedFile; path: Quickshell.env("HOME") + "/.local/state/nova-batterylife/empty"; blockWrites: true; printErrors: false }
  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  // While it is there, the stub of nova battery empty waits.
  FileView { id: holdFile; path: Quickshell.env("HOME") + "/battery-empty.hold"; blockWrites: true; printErrors: false }
  Process { id: remover }
  property int asked: 0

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

    // Where the battery runs out, as nova battery empty --json says it.
    var found = ChargeRule.learned('{"percent":11.18,"runs":2,"hibernate":14.4}')
    check(Math.abs(found.empty - 0.1118) < 1e-9 && Math.abs(found.hibernate - 0.144) < 1e-9,
      "the point learned and where Nova hibernates, as fractions of the gauge")
    check(JSON.stringify(ChargeRule.learned('{"percent":0,"runs":0,"hibernate":0}')) === '{"empty":0,"hibernate":0}'
      && JSON.stringify(ChargeRule.learned("")) === '{"empty":0,"hibernate":0}'
      && JSON.stringify(ChargeRule.learned("empty\t11.18\n")) === '{"empty":0,"hibernate":0}', "nothing learned, or nothing to read: the gauge's own zero")
    check(ChargeRule.learned('{"percent":11,"runs":2,"hibernate":0}').hibernate === 0, "  and with no hibernate (UPower's Ignore), none")
    found = ChargeRule.learned('{"percent":0,"runs":0,"hibernate":16}')
    check(found.empty === 0 && found.hibernate === 0, "a hibernate with no empty point: none, as Battery Life gives none")
    check(ChargeRule.learned('{"percent":"banana","hibernate":13}').empty === 0
      && ChargeRule.learned('{"percent":11,"hibernate":99}').hibernate === 0
      && ChargeRule.learned('{"percent":30,"hibernate":31}').empty === 0
      && ChargeRule.learned('{"percent":-5}').empty === 0, "bounded: nothing above 25% of the gauge, nothing below 0, no word for a number")
    check(ChargeRule.learned('{"percent":12,"hibernate":11}').hibernate === 0, "  and no hibernate below the empty point")
    check(Math.round(ChargeRule.level(0.1118, false, false, false, 0.1118) * 100) === 0
      && Math.round(ChargeRule.level(0.32, false, false, false, 0.1118) * 100) === 23
      && ChargeRule.level(1, false, false, false, 0.1118) === 1, "the charge runs from it: 11% of the gauge is 0%, 32% is 23%, full is full")
    check(ChargeRule.level(0.05, false, false, false, 0.1118) === 0, "below it, 0%")
    // fraction, plugged, fully-charged, limited, empty, limit
    check(Math.abs(ChargeRule.level(0.8, true, false, true, 0.1118, 0.8) - 0.8) < 1e-9
      && Math.abs(ChargeRule.level(0.85, true, false, true, 0.1118, 0.8) - 0.85) < 1e-9,
      "under an 80% limit, 80% reads 80%, as the limit says, and above it the gauge's")
    check(Math.round(ChargeRule.level(0.5, false, false, true, 0.1118, 0.8) * 100) === 45
      && Math.round(ChargeRule.level(0.1118, false, false, true, 0.1118, 0.8) * 100) === 0,
      "  below it, from the empty point to the limit: 50% is 45%, the point 0%")
    check(Math.abs(ChargeRule.level(0.5, false, false, true, 0, 0.8) - 0.5) < 1e-9, "  nothing learned: the gauge's own, limit or not")
    check(Math.abs(ChargeRule.level(0.5, false, false, true, 0.1118, 0) - ChargeRule.level(0.5, false, false, false, 0.1118)) < 1e-9
      && Math.abs(ChargeRule.level(0.5, false, false, true, 0.1118, 0.1) - ChargeRule.level(0.5, false, false, false, 0.1118)) < 1e-9,
      "  a firmware's own limit, with no number, or one below the point: from the point to full")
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
      // A read of the limit would have begun as Charge was made, or once it
      // watches Battery Life's folder: none is running, and none has run.
      if (!waitFor(Charge.learnedWatched)) return
      check(!Charge.present && Charge.level === 0 && Charge.percent === 0 && !Charge.resting,
        "with no battery, nothing to show")
      check(!Charge.limitRead.running && calls().length === 0 && !Charge.limited, "nor any limit read")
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
      limitFile.setText('{"kind":"threshold","limit":80,"on":true}\n')
      Charge.readLimit()
      step = 3
    } else if (step === 3) {
      if (!waitFor(calls().length >= 4 && Charge.limited)) return
      check(Charge.limited, "a limit on again is read")
      limitFile.setText("not json\n")
      Charge.readLimit()
      step = 4
    } else if (step === 4) {
      // Its read ended: what it read is taken by then.
      if (!waitFor(calls().length >= 5 && !Charge.limitRead.running)) return
      check(!Charge.limited, "an answer it cannot read is no limit, not the one before")
      check(Charge.empty === 0 && Charge.hibernateAt === 0, "nothing learned: none")
      check(calls().filter(line => line.startsWith("nova-battery ")).length === 0, "  with no file, nothing asked")
      answerFile.setText('{"percent":11.18,"runs":2,"hibernate":14.4}\n')
      learnedFile.setText("battery\tMaker Pack_1 2895 90090000\nfull\t91120000\nempty\t11.18\nruns\t2\nhibernate\t14.40\n")
      step = 5
    } else if (step === 5) {
      if (!waitFor(Charge.empty > 0 && calls().indexOf("nova-battery empty --json") >= 0)) return
      check(Math.abs(Charge.empty - 0.1118) < 1e-9 && Math.abs(Charge.hibernateAt - 0.144) < 1e-9,
        "Battery Life's file, followed as it is written, and read through nova battery empty --json")
      check(calls().indexOf("nova-battery empty --json") >= 0, "  asked of nova battery empty")
      check(Charge.percent === 0 && !Charge.low && !Charge.critical, "  with no battery, still nothing to show or do")
      // A file nova battery empty no longer stands by (another battery's):
      // nothing.
      answerFile.setText('{"percent":0,"runs":0,"hibernate":0}\n')
      learnedFile.setText("battery\tOther 1 2 3\nfull\t1\nempty\t11.18\nhibernate\t99\n")
      step = 6
    } else if (step === 6) {
      if (!waitFor(Charge.empty === 0)) return
      check(Charge.empty === 0 && Charge.hibernateAt === 0, "a file not this battery's: the gauge's zero, whatever it says")
      answerFile.setText('{"percent":11.18,"runs":2,"hibernate":14.4}\n')
      learnedFile.setText("battery\tMaker Pack_1 2895 90090000\nfull\t91120000\nempty\t11.18\n")
      step = 7
    } else if (step === 7) {
      if (!waitFor(Charge.empty > 0)) return
      answerFile.setText('{"percent":0,"runs":0,"hibernate":0}\n')
      learnedFile.setText("")
      step = 8
    } else if (step === 8) {
      if (!waitFor(Charge.empty === 0)) return
      check(Charge.empty === 0 && Charge.hibernateAt === 0, "forgotten: the gauge's zero again")
      // Forget while a read runs: the file goes, and what the read brings
      // after is of a file gone.
      answerFile.setText('{"percent":11.18,"runs":2,"hibernate":14.4}\n')
      holdFile.setText("1\n")
      asked = calls().filter(line => line === "nova-battery empty --json").length
      learnedFile.setText("battery\tMaker Pack_1 2895 90090000\nfull\t91120000\nempty\t11.18\nruns\t3\n")
      step = 9
    } else if (step === 9) {
      if (!waitFor(Charge.learnedRead.running && calls().filter(line => line === "nova-battery empty --json").length > asked)) return
      remover.command = ["rm", "-f", learnedFile.path]
      remover.running = true
      step = 10
    } else if (step === 10) {
      if (remover.running || !waitFor(!Charge.learnedThere)) return
      step = 11
    } else if (step === 11) {
      // Past the second look WatchedFile takes after a change: every change
      // it heard answered, and its timer for one more look run out.
      const watched = Charge.learnedFile
      if (!waitFor(watched.answered === watched.heard && !watched.again.running)) return
      check(Charge.learnedRead.running, "  (the read still running well after the file went)")
      remover.command = ["rm", "-f", holdFile.path]
      remover.running = true
      step = 12
    } else if (step === 12) {
      // The read ended once the stub saw its hold go: what it read would
      // have been taken by then.
      if (remover.running || !waitFor(!Charge.learnedRead.running)) return
      check(!Charge.learnedThere && Charge.empty === 0 && Charge.hibernateAt === 0,
        "forgotten while a read ran: what it read after is not taken")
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
