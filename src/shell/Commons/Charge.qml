pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import "ChargeRule.js" as ChargeRule

// The battery's charge as every widget shows it: UPower's display device, read
// through ChargeRule. The charge limit is `nova battery limit`'s to say, asked at
// each plug and when it sets one; where the battery runs out is Battery Life's,
// asked through `nova battery empty`, which checks it is this battery's.
QtObject {
  id: charge

  readonly property var device: UPower.displayDevice
  readonly property bool present: !!(device && device.isPresent)
  readonly property bool plugged: present && !UPower.onBattery
  readonly property bool draining: present && UPower.onBattery && device.state === UPowerDeviceState.Discharging
  // A charge limit, and where it stops; 0 for a firmware's own, which says none.
  property bool limited: false
  property real limit: 0

  // Fractions of the gauge, 0 where nothing is learned.
  property real empty: 0
  property real hibernateAt: 0

  readonly property bool resting: present && ChargeRule.resting(device.percentage, plugged,
    device.state === UPowerDeviceState.FullyCharged, limited)
  // 0 with no battery.
  readonly property real level: present ? ChargeRule.level(device.percentage, plugged,
    device.state === UPowerDeviceState.FullyCharged, limited, empty, limit) : 0
  readonly property int percent: Math.round(level * 100)
  readonly property bool low: present && ChargeRule.low(percent, draining)
  readonly property bool critical: present && ChargeRule.critical(device.percentage, draining, hibernateAt)

  function takeLearned(text) {
    var found = ChargeRule.learned(text)
    empty = found.empty
    hibernateAt = found.hibernate
  }

  // Battery Life's folder, made first, as a file is heard of only in a folder
  // that is there.
  readonly property string learnedFolder: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/nova-batterylife"
  property bool learnedWatched: false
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

  // Asked again while a read runs, it reads once more after it.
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
      // Forgotten while it ran, what it read is gone too.
      onStreamFinished: if (charge.learnedThere) charge.takeLearned(text)
    }
    onExited: {
      if (!charge.learnedAskedAgain) return
      charge.learnedAskedAgain = false
      Qt.callLater(charge.readLearned)
    }
  }

  // Another battery, or its size relearned.
  property Connections size: Connections {
    target: charge.device
    function onEnergyCapacityChanged() { charge.readLearned() }
  }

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
