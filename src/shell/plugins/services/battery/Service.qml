import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// The battery as the shell minds it: a warning when it runs low, the
// computer hibernated before it runs out where the battery has been seen to
// run out before its gauge's zero, and the power mode that goes with the
// power source.
Item {
  id: battery

  // What it goes by, Charge's, on the scale from where the battery runs out:
  // low draining at 10% or under, the warning; critical draining down to
  // where Nova hibernates, which is only where Battery Life learned one
  // (UPower's own action, at its 2% of the gauge, stays as it is for a gauge
  // that is right); plugged, a charger in, which ends a discharge. Properties
  // of their own so that a test can set them, as UPower cannot be faked.
  property bool low: Charge.low
  property int percent: Charge.percent
  property bool critical: Charge.critical
  property bool plugged: Charge.plugged
  // How long the notice gives to plug in before it hibernates, as UPower
  // waits 20 s before its own action; a test's is shorter.
  property int grace: 20000

  // Whether it was low at the last look, so that the warning comes once each
  // time; and whether it has tried to hibernate in this discharge: once only,
  // until a charger goes in. A hibernate that comes back with the battery
  // still down there (one that failed, or a start on battery after it) is
  // not tried again; the warning, the bar and UPower's own action remain.
  // Kept through a reload of the shell.
  PersistentProperties {
    id: memory
    reloadableId: "nova-battery"
    property bool wasLow: false
    property bool tried: false
  }

  function look() {
    var warn = low && !memory.wasLow
    memory.wasLow = low
    if (warn && !warning.running) {
      warning.command = ["nova-battery-low", String(percent)]
      warning.running = true
    }
    if (!critical) countdown.stop()
    else if (!memory.tried && !countdown.running) countdown.begin()
  }

  Process { id: warning }

  // The notice, then the wait. When it is up the charge is looked at again
  // as it is then, never as it was: a sleep in between (the monotonic clock
  // a Timer runs on stands still in one, the wall clock does not) begins the
  // wait again, and so does a wake, so that nothing is done on what UPower
  // said before the computer slept, with a charger put in while it did. The
  // root half checks the battery once more itself before it acts
  // (nova-battery-critical-apply).
  Timer {
    id: countdown
    interval: battery.grace
    property real began: 0

    function begin() {
      began = Date.now()
      notice.command = ["nova-battery-critical", "soon", String(Math.ceil(battery.grace / 1000))]
      if (!notice.running) notice.running = true
      restart()
    }

    onTriggered: {
      if (!battery.critical || memory.tried) return
      if (Date.now() - began > battery.grace + 10000) return begin()
      memory.tried = true
      if (!action.running) action.running = true
    }
  }

  Process { id: notice }

  // Hibernate, past any program holding sleep off: the root unit does,
  // having checked, and where the computer cannot hibernate now does
  // nothing, never a power-off (the notice has said to plug in).
  Process {
    id: action
    command: ["nova-battery-critical", "now"]
  }

  // The power mode of the source in use, put back at login and whenever the
  // power policy changes sides (PowerSource: on a P1 a USB-C charger leaves
  // it the battery's): the one chosen plugged in, performance unless another
  // is; on battery the one chosen since the unplug, or power-saver
  // (nova-power-profile). Asked again while it runs, it runs once
  // more after, so a quick unplug and plug ends on the right side. Once it is
  // back, the modes on offer and the one in use are read again for whatever
  // shows them (PowerModes).
  Process {
    id: powerMode
    property bool askedAgain: false
    command: ["nova-power-profile", "restore"]

    function restore() {
      if (running) askedAgain = true
      else running = true
    }

    onExited: {
      if (!askedAgain) return PowerModes.refresh()
      askedAgain = false
      Qt.callLater(() => powerMode.running = true)
    }
  }

  // The charge, draining or not, a battery put in or taken out, a plug or an
  // unplug, and the point learned: Charge says each as it changes, from
  // UPower and Battery Life's file, so nothing here asks on a clock. A
  // charger in ends the discharge: the next may try again.
  onLowChanged: look()
  onCriticalChanged: look()
  onPluggedChanged: {
    if (plugged) memory.tried = false
    look()
  }

  // Woken, or the clock set: a wait under way begins again, from what is
  // true now.
  Connections {
    target: Wake

    function onWoke() {
      if (countdown.running) countdown.begin()
    }
  }

  // The power policy changing sides, which on a plug or an unplug can come
  // a moment after UPower's word (nova-power applies it first).
  Connections {
    target: PowerSource

    function onBatteryChanged() { powerMode.restore() }
  }

  Component.onCompleted: {
    look()
    powerMode.restore()
  }
}
