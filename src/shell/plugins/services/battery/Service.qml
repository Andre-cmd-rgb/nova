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

  // Whether it was low, and down to where Nova hibernates, at the last look,
  // so that each is acted on once each time it comes; kept through a reload
  // of the shell.
  PersistentProperties {
    id: memory
    reloadableId: "nova-battery"
    property bool wasLow: false
    property bool wasCritical: false
  }

  // A look as the charge changes, and as the power source does. Both are
  // Charge's, on the scale from where the battery runs out: low draining at
  // 10% or under, the warning; critical draining at where Nova hibernates,
  // which is only where that has been learned (UPower's own action, at its
  // 2% of the gauge, stays as it is for a gauge that is right).
  function look() {
    var low = Charge.low
    var warn = low && !memory.wasLow
    memory.wasLow = low
    if (warn && !warning.running) {
      warning.command = ["nova-battery-low", String(Charge.percent)]
      warning.running = true
    }
    var critical = Charge.critical
    var act = critical && !memory.wasCritical
    memory.wasCritical = critical
    if (act && !action.running) action.running = true
  }

  Process { id: warning }

  // Hibernate, or shut down where the computer cannot, as UPower would.
  Process {
    id: action
    command: ["nova-battery-critical"]
  }

  // The power mode last chosen for the source in use, put back at login and
  // whenever the power policy changes sides (PowerSource: on a P1 a USB-C
  // charger leaves it the battery's). Asked again while it runs, it runs once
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
  // UPower and Battery Life's file, so nothing here asks on a clock.
  Connections {
    target: Charge

    function onLowChanged() { battery.look() }
    function onCriticalChanged() { battery.look() }
  }

  // Woken still down to it (put to sleep, or hibernated and started again on
  // battery): it hibernates again rather than run out.
  Connections {
    target: Wake

    function onWoke() {
      memory.wasCritical = false
      battery.look()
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
