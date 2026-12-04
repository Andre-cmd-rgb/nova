// stub: bin/nova-power-profile record
// stub: bin/nova-battery-low record
// stub: bin/nova-battery-critical record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/services/battery" as Battery

// The battery service. First with no UPower on the bus, as on a desktop: it
// puts the power mode back once as it starts, warns of nothing, and keeps no
// clock running; UPower's own changes are what it looks at. Then with the
// charge set by hand, as UPower cannot be faked: the low warning once each
// time, and the hibernate before a battery that runs out early, with its
// notice and its wait, once a discharge, never with a charger in, and the
// wait begun again after a wake.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Battery.Service { id: battery }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }

  function calls() {
    callsFile.reload()
    return callsFile.text().trim()
  }

  function lines() {
    var text = calls()
    return text === "" ? [] : text.split("\n")
  }

  function count(line) { return lines().filter(each => each === line).length }

  readonly property string soon: "nova-battery-critical soon 1"
  readonly property string now: "nova-battery-critical now"

  property int step: 0
  property int tries: 0
  // When a step began, for what must not come within a wait; and when the
  // charge came down to where it hibernates.
  property real since: 0
  property real armed: 0

  // A wake within the wait (400 ms) begins it again, from then: the
  // service's countdown, started again, ends 400 ms after the wake, after
  // this one, started just before it; left as it was, it was due 150 ms
  // after the wake at most (the wake is 250 ms into it), before this one.
  // Qt ends timers in the order they are due, but those that one late tick
  // finds due together, on a loaded machine whose event loop stalled, in
  // the order they were started; either way the one due first here was
  // also started first, so no time is measured.
  Timer {
    id: yardstick
    interval: 250
  }
  // Whether the countdown ended after the yardstick, once heard.
  property var afterYardstick: null
  Connections {
    id: countdownHeard
    target: null
    function onTriggered() {
      if (test.afterYardstick === null) test.afterYardstick = !yardstick.running
    }
  }

  // Each step waits up to 5 s for what it asked to land.
  Timer {
    id: poll
    interval: 50
    repeat: true
    running: true
    onTriggered: test.go()
  }

  function waitFor(ok) {
    if (ok || ++tries >= 100) {
      tries = 0
      return true
    }
    return false
  }

  // Waited <ms> since the step began.
  function waited(ms) { return Date.now() - since >= ms }

  function next() {
    step++
    since = Date.now()
  }

  function go() {
    // The calls file is read a turn behind what is written to it: read on
    // every tick, a check after a quiet wait sees what came within it.
    calls()
    if (step === 0) {
      if (!waitFor(calls() !== "")) return
      if (!waited(300)) return
      test.check(calls() === "nova-power-profile restore", "the start puts the power mode back, once, and warns of nothing")
      battery.look()
      test.check(calls() === "nova-power-profile restore", "no battery: a look warns of nothing")
      test.check(!battery.data.some(child => String(child).startsWith("QQmlTimer") && child.running), "no clock running of its own")
      battery.grace = 400
      battery.percent = 9
      battery.low = true
      next()
    } else if (step === 1) {
      if (!waitFor(count("nova-battery-low 9") >= 1)) return
      battery.look()
      battery.low = false
      battery.low = true
      next()
    } else if (step === 2) {
      if (!waitFor(count("nova-battery-low 9") >= 2)) return
      test.check(count("nova-battery-low 9") === 2, "low: warned once each time it comes")
      test.armed = Date.now()
      battery.critical = true
      next()
    } else if (step === 3) {
      if (!waitFor(count(test.soon) >= 1)) return
      test.check(count(test.soon) === 1 && count(test.now) === 0, "down to where it hibernates: first the notice, nothing done yet")
      next()
    } else if (step === 4) {
      if (!waitFor(count(test.now) >= 1)) return
      test.check(Date.now() - test.armed >= 380, "  then the wait")
      test.check(count(test.now) === 1, "  then the root unit, once")
      // Still down there, as after a hibernate that came back, or a start
      // on battery after it: no second try in this discharge.
      battery.critical = false
      battery.critical = true
      Wake.woke()
      battery.look()
      next()
    } else if (step === 5) {
      if (!waited(700)) return
      test.check(count(test.soon) === 1 && count(test.now) === 1, "once a discharge: back still down there, no second try, nor after a wake")
      // A charger in ends the discharge; unplugged again, the next one may.
      battery.critical = false
      battery.plugged = true
      battery.plugged = false
      battery.critical = true
      next()
    } else if (step === 6) {
      if (!waitFor(count(test.soon) >= 2)) return
      test.check(count(test.soon) === 2, "a charger in and out: a new discharge, a new notice")
      // The charger in within the wait: nothing done.
      battery.plugged = true
      battery.critical = false
      next()
    } else if (step === 7) {
      if (!waited(700)) return
      test.check(count(test.now) === 1, "plugged in within the wait: it does nothing")
      battery.plugged = false
      battery.critical = true
      next()
    } else if (step === 8) {
      if (!waitFor(count(test.soon) >= 3)) return
      if (!waited(250)) return
      // A wake within the wait: it begins again, from then.
      countdownHeard.target = battery.data.find(child => String(child).startsWith("QQmlTimer") && child.began !== undefined) || null
      test.afterYardstick = null
      yardstick.restart()
      Wake.woke()
      next()
    } else if (step === 9) {
      if (!waitFor(count(test.soon) >= 4)) return
      test.check(count(test.soon) === 4, "woken within the wait: the notice again")
      next()
    } else if (step === 10) {
      if (!waitFor(test.afterYardstick !== null)) return
      test.check(countdownHeard.target !== null && test.afterYardstick === true, "  and the wait from the wake, not from before")
      next()
    } else if (step === 11) {
      if (!waitFor(count(test.now) >= 2)) return
      test.check(count(test.now) === 2, "  then the root unit")
      test.check(lines().filter(each => each.startsWith("nova-battery-critical") && each !== test.soon && each !== test.now).length === 0,
        "it gives the root half no number: only now")
      poll.stop()
      console.log("DONE")
      Qt.quit()
    }
  }
}
