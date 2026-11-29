pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "ChargeRule.js" as ChargeRule

// The battery's charge as every widget shows it: UPower's display device, read
// through ChargeRule, so that a battery resting full after its charge reads
// 100% on the bar, in its panel and in its notification alike. Whether a charge
// limit holds the battery is nova battery limit's to say; it is read once
// UPower shows a battery (never, on a desktop), at every plug and unplug, and
// when nova battery limit sets one (`nova-shell -q battery limitChanged`, from
// Settings or a terminal).
//
// Where the battery has been seen to run out before its gauge's zero, Battery
// Life says where (src/shell/plugins/batterylife, `nova battery empty
// --json`), and the charge runs from there; so do whether it is low, which
// the battery service warns of and Caffeine ends at, and whether it is time
// to hibernate, which the battery service does. Battery Life's file is
// followed as it changes, with no clock, and read through `nova battery
// empty`, which checks that it is the battery's in now (its serial and size:
// Battery Life may be off, and the battery another since); so it is again as
// a battery comes or goes and as its size changes. Under a charge limit the
// limit reads as itself (ChargeRule.shown).
QtObject {
  id: charge

  readonly property var device: UPower.displayDevice
  readonly property bool present: !!(device && device.isPresent)
  readonly property bool plugged: present && !UPower.onBattery
  // On battery, and the battery emptying.
  readonly property bool draining: present && UPower.onBattery && device.state === UPowerDeviceState.Discharging
  // Whether a charge limit is on, by the last read of it, and where it
  // stops, as a fraction (0 for a firmware's own, which says no number).
  property bool limited: false
  property real limit: 0

  // Where the battery runs out, and where Nova hibernates, as fractions of
  // the gauge; 0 each where nothing is learned. A hibernate can come with no
  // empty point: a battery that ran out once (ChargeRule.learned).
  property real empty: 0
  property real hibernateAt: 0

  readonly property bool resting: present && ChargeRule.resting(device.percentage, plugged,
    device.state === UPowerDeviceState.FullyCharged, limited)
  // The charge, 0 to 1, and in whole percent; 0 with no battery.
  readonly property real level: present ? ChargeRule.level(device.percentage, plugged,
    device.state === UPowerDeviceState.FullyCharged, limited, empty, limit) : 0
  readonly property int percent: Math.round(level * 100)
  // Low, as it is warned of; and down to where Nova hibernates.
  readonly property bool low: present && ChargeRule.low(percent, draining)
  readonly property bool critical: present && ChargeRule.critical(device.percentage, draining, hibernateAt)

  function takeLearned(text) {
    var found = ChargeRule.learned(text)
    empty = found.empty
    hibernateAt = found.hibernate
  }

  // Battery Life's folder, made first: a file is heard of only in a folder
  // there as the watch begins.
  readonly property string learnedFolder: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/nova-batterylife"
  property bool learnedWatched: false
  // Whether the file is there: with none, nothing is learned, and nothing
  // is asked.
  property bool learnedThere: false

  property Process learnedMaker: Process {
    running: true
    command: ["mkdir", "-p", charge.learnedFolder]
    onExited: charge.learnedWatched = true
  }

  property WatchedFile learnedFile: WatchedFile {
    path: charge.learnedWatched ? charge.learnedFolder + "/empty" : ""
    onLoaded: {
      charge.learnedThere = true
      charge.readLearned()
    }
    onLoadFailed: {
      charge.learnedThere = false
      charge.takeLearned("")
    }
  }

  // Asked again while a read runs, it reads once more after, as the limit.
  property bool learnedAskedAgain: false

  function readLearned() {
    if (!learnedThere) return
    if (learnedRead.running) learnedAskedAgain = true
    else learnedRead.running = true
  }

  property Process learnedRead: Process {
    command: ["nova-battery", "empty", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      // The file gone while it ran (Forget): what it read is gone too.
      onStreamFinished: if (charge.learnedThere) charge.takeLearned(text)
    }
    onExited: {
      if (!charge.learnedAskedAgain) return
      charge.learnedAskedAgain = false
      Qt.callLater(charge.readLearned)
    }
  }

  // Another battery, or this one's size by the gauge relearned: the file
  // may no longer be its.
  property Connections size: Connections {
    target: charge.device
    function onEnergyCapacityChanged() { charge.readLearned() }
  }

  // Asked again while a read runs, it reads once more after: the one running
  // may have begun before the change.
  property bool askedAgain: false

  function readLimit() {
    if (limitRead.running) askedAgain = true
    else limitRead.running = true
  }

  function takeLimit(text) {
    var given = null
    try {
      given = JSON.parse(text)
    } catch (e) {
    }
    limited = !!given && given.on === true
    var stop = limited && given.kind === "threshold" ? Number(given.limit) : 0
    limit = isFinite(stop) && stop > 0 && stop < 100 ? stop / 100 : 0
  }

  property Process limitRead: Process {
    command: ["nova-battery-limit", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: charge.takeLimit(text)
    }
    onExited: {
      if (!charge.askedAgain) return
      charge.askedAgain = false
      Qt.callLater(charge.readLimit)
    }
  }

  property Connections plugs: Connections {
    target: UPower
    function onOnBatteryChanged() { if (charge.present) charge.readLimit() }
  }

  property IpcHandler ipc: IpcHandler {
    target: "battery"

    // nova battery limit, once it has set a limit or taken it away.
    function limitChanged(): string {
      charge.readLimit()
      return "ok"
    }
  }

  onPresentChanged: {
    if (present) readLimit()
    readLearned()
  }
  Component.onCompleted: if (present) readLimit()
}
