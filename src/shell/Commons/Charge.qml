pragma Singleton
import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import "ChargeRule.js" as ChargeRule

// The battery's charge as every widget shows it: UPower's display device, read
// through ChargeRule. Whether a charge limit is on is `nova battery limit`'s to
// say, asked at each plug and when it sets one.
QtObject {
  id: charge

  readonly property var device: UPower.displayDevice
  readonly property bool present: !!(device && device.isPresent)
  readonly property bool plugged: present && !UPower.onBattery
  readonly property bool draining: present && UPower.onBattery && device.state === UPowerDeviceState.Discharging
  property bool limited: false

  // 0 with no battery.
  readonly property real level: present ? ChargeRule.level(device.percentage, plugged,
    device.state === UPowerDeviceState.FullyCharged, limited) : 0
  readonly property int percent: Math.round(level * 100)
  readonly property bool low: present && ChargeRule.low(percent, draining)

  // Asked again while a read runs, it reads once more after it.
  property bool askedAgain: false

  function readLimit() {
    if (limitRead.running) askedAgain = true
    else limitRead.running = true
  }

  property Process limitRead: Process {
    command: ["nova-battery-limit", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: charge.limited = ChargeRule.limited(text)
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

  onPresentChanged: if (present) readLimit()
  Component.onCompleted: if (present) readLimit()
}
