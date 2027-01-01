import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// The battery as the session minds it: a warning as it runs low, sleep
// before it is empty, the power mode of each power source, and the readings
// behind Settings' Battery page. All of it follows UPower; nothing here runs
// on a clock.
Item {
  id: battery

  // Charge's, as properties of its own that a test can set: UPower cannot be
  // faked.
  property bool low: Charge.low
  property int percent: Charge.percent
  property bool draining: Charge.draining
  property int charging: Charge.present ? Charge.device.state : 0
  property real energy: Charge.present ? Charge.device.energy : 0

  // Where the computer sleeps or hibernates, in percent. nova-battery counts
  // the time left to here (RESERVE in src/battery/src/figures.rs).
  readonly property int actAt: 3
  readonly property bool critical: draining && percent <= actAt
  // How long its notice gives to plug in, in ms. At 2% UPower turns the
  // computer off 20 seconds after it sees it: Nova is before that.
  property int grace: percent > 2 ? 30000 : 10000

  onLowChanged: warn()
  onCriticalChanged: critical ? countdown.begin() : countdown.end()
  onChargingChanged: sample()
  onEnergyChanged: if (Math.abs(Date.now() - sampled) >= 60000) sample()
  Component.onCompleted: {
    warn()
    sample()
    powerMode.restore()
  }

  // Kept through a reload of the shell, so that it warns once.
  PersistentProperties {
    id: memory
    reloadableId: "nova-battery"
    property bool warned: false
  }

  function warn() {
    if (low && !memory.warned) {
      warning.command = ["nova-battery-low", String(percent)]
      warning.running = true
    }
    memory.warned = low
  }

  Process { id: warning }

  Timer {
    id: countdown
    interval: battery.grace
    // The charge fell to where there is less time.
    onIntervalChanged: if (running) begin()

    function begin() {
      notice.running = true
      restart()
    }

    function end() {
      stop()
      notice.takeAway()
    }

    onTriggered: action.running = true
  }

  Process {
    id: notice
    // Its id: each notice replaces the one before, and goes once the charger
    // is in.
    property string shown: "0"

    function takeAway() {
      if (shown === "0" || running || action.running) return
      withdrawal.command = ["nova-battery-critical", "over", shown]
      withdrawal.running = true
      shown = "0"
    }

    function take(text) {
      if (/^[1-9][0-9]*$/.test(text.trim())) shown = text.trim()
    }

    command: ["nova-battery-critical", "soon", String(Math.ceil(battery.grace / 1000)), shown]
    stdout: StdioCollector { onStreamFinished: notice.take(text) }
    onExited: if (!battery.critical) Qt.callLater(takeAway)
  }
  Process { id: withdrawal }

  Process {
    id: action
    command: ["nova-battery-critical", "now", notice.shown]
    stdout: StdioCollector { onStreamFinished: notice.take(text) }
    // Still awake and draining a while after: once more. One refused has said
    // so, and would be again.
    onExited: code => {
      if (!battery.critical) Qt.callLater(notice.takeAway)
      else if (code === 0) countdown.restart()
    }
  }

  property real sampled: 0

  function sample() {
    if (energy <= 0) return
    sampled = Date.now()
    sampler.running = true
  }

  Process {
    id: sampler
    command: ["nova-battery", "sample"]
  }

  // Woken with the battery still nearly empty, it gives the notice again.
  Connections {
    target: Wake

    function onWoke() {
      battery.sample()
      if (battery.critical) countdown.begin()
    }
  }

  Connections {
    target: PowerSource

    function onBatteryChanged() { powerMode.restore() }
  }

  // Asked again while it runs, it runs once more: a quick unplug and plug
  // ends on the right side.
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
}
