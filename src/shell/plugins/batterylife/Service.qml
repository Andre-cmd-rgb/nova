import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons

// The part that keeps the record. It asks the CLI for a sample on a cadence,
// and again whenever the power source changes, so the boundary between one
// discharge run and the next is written down at the moment it happens rather
// than up to a minute late.
//
// Deliberately thin: nothing is aggregated here. A shell restart costs one
// sample, and every question about the data is answered by the CLI instead;
// its last answer is kept for the bar on every screen and for Settings, which
// would otherwise each ask it the same question. That answer walks the whole
// history, so it is asked after a sample only while something shows it: the
// bar's widget and the Settings page hold() the service while they are
// there, and release() it as they go. The widget is not on the bar unless
// put there, and the page is made only while it is shown, so most of the
// time the samples are written and nothing reads them. The power modes the
// bar's panel offers are Commons.PowerModes's, which the panel holds while it
// is open.
Item {
  id: root

  // Injected by nova-shell.
  property var shell: null
  property var manifest: null

  // A test gives a stub in its place.
  property string helper: decodeURIComponent(String(Qt.resolvedUrl("bin/batterylife")).replace(/^file:\/\//, ""))

  // Settings live in the CLI's config file — one place to change them, and no
  // second copy in shell.json that could disagree with it.
  property int batteryInterval: 60
  property int acInterval: 300

  // A test sets it in UPower's place.
  property bool onBattery: UPower.onBattery
  readonly property int interval: (onBattery ? batteryInterval : acInterval) * 1000

  signal sampled()

  // The CLI's `json`, as the bar and Settings show it.
  property var info: ({})
  property real readAt: 0

  // How many of the widget and the page show the record now. The first to
  // come reads it at once.
  property int holds: 0

  function hold() {
    if (holds++ > 0) return
    refresh(5000)
  }

  function release() {
    if (holds > 0) holds--
  }

  // A read walks the whole history, and a sample, a percent and a charge
  // state tend to move at once, with every screen's widget asking: they share
  // one read. A <maxAge> in ms is a read only if the last is older.
  function refresh(maxAge) {
    if (maxAge !== undefined && Date.now() - readAt < maxAge) return
    if (!readSettle.running) readSettle.start()
  }

  // Kept as properties, the timer and the two processes:
  // tests/qml/batterylife-service-test.qml sees a read settle, run and end,
  // and a sample end with none of them begun.
  property Timer readSettle: Timer {
    interval: 200
    onTriggered: root.read()
  }

  // Asked while a read runs, it reads again once that one ends: the first may
  // have missed what moved.
  property bool readStale: false

  function read() {
    if (reader.running) readStale = true
    else reader.running = true
  }

  property Process reader: Process {
    command: [root.helper, "json", "--days", "7", "--sessions", "12"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(String(text))
          if (parsed && typeof parsed === "object") {
            root.info = parsed
            root.readAt = Date.now()
          }
        } catch (e) {
          // A truncated read is not worth blanking the widgets over.
        }
      }
    }
    onExited: {
      if (!root.readStale) return
      root.readStale = false
      root.read()
    }
  }

  function sample() {
    // A sample still in flight is a sample: asking twice writes two rows a
    // few milliseconds apart, which is noise in every average downstream.
    if (sampler.running) return
    sampler.said = false
    sampler.running = true
  }

  Component.onCompleted: sample()

  property Process sampler: Process {
    command: [root.helper, "sample"]
    // A sample that could not be recorded (a full disk, a folder it cannot
    // write) says why on its error output, which goes to the shell's log,
    // the journal: its first line, one a sample, so that a record that
    // stops shows there.
    property bool said: false
    stderr: SplitParser {
      onRead: line => {
        if (root.sampler.said) return
        root.sampler.said = true
        console.warn("Battery Life: " + line)
      }
    }
    onExited: {
      root.sampled()
      if (root.holds > 0) root.refresh()
    }
  }

  // ---- settings

  // The CLI's config file, KEY=value a line, the last of a key counting, as
  // bin/batterylife's get_cfg reads it; a whole number of seconds, ten at
  // least, or the default. Read as it changes (nova battery set, or by
  // hand), with no process and no clock; its folder is made first, for the
  // file to be seen when it is made.
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"
  readonly property string configFolder: configHome + "/nova-batterylife"
  property bool configWatched: false

  function setting(text, key, otherwise) {
    var value = ""
    var pattern = new RegExp("^\\s*" + key + "\\s*=\\s*(.*)$")
    String(text || "").split("\n").forEach(function (line) {
      var found = pattern.exec(line.replace(/\r/g, ""))
      if (found) value = found[1]
    })
    var number = parseInt(value, 10)
    return isFinite(number) && number >= 10 ? number : otherwise
  }

  function takeSettings(text) {
    batteryInterval = setting(text, "SAMPLE_INTERVAL", 60)
    acInterval = setting(text, "AC_INTERVAL", 300)
  }

  Process {
    running: true
    command: ["mkdir", "-p", root.configFolder]
    onExited: root.configWatched = true
  }

  WatchedFile {
    id: configFile
    path: root.configWatched ? root.configFolder + "/config" : ""
    onLoaded: root.takeSettings(text())
    onLoadFailed: root.takeSettings("")
  }

  // Plugging in or pulling the plug ends one run and starts another. Both
  // sides want a reading: the one that closes the run, and the one that opens
  // the next at a known charge.
  Connections {
    target: UPower
    function onOnBatteryChanged() { root.sample() }
  }

  Timer {
    interval: root.interval
    running: true
    repeat: true
    onTriggered: root.sample()
  }

  // ---- live draw

  // The battery's own reading of the draw, every two seconds, for watching
  // what a change costs as it happens (`nova battery live on`): the record's
  // figures move once a sample, a minute apart. Read while a bar entry with
  // live on holds liveDraw (its ServiceHold) and the computer is on battery;
  // plugged in, the battery's reading is the charge going in, not the
  // computer's draw. A measuring tool, off unless asked for: its read and the
  // bar's redraw every two seconds cost a little power themselves.
  property QtObject liveDraw: QtObject {
    property int holds: 0
    function hold() { holds++ }
    function release() { if (holds > 0) holds-- }
  }

  // The battery's folder in <powerSupplies>, as UPower names it (BAT0); a
  // test gives a folder of its own and a name.
  property string powerSupplies: "/sys/class/power_supply"
  property string liveBattery: {
    var devices = UPower.devices ? UPower.devices.values : []
    for (var i = 0; i < devices.length; i++)
      if (devices[i] && devices[i].isLaptopBattery && devices[i].nativePath) return String(devices[i].nativePath)
    return ""
  }
  readonly property bool liveOn: liveDraw.holds > 0 && onBattery && liveBattery !== ""

  // In watts; 0 with no reading.
  property real liveWatts: 0
  onLiveOnChanged: if (!liveOn) liveWatts = 0

  // power_now, in µW: a battery that has none (it reports current and
  // voltage instead) shows no live draw.
  FileView {
    id: liveFile
    path: root.liveOn ? root.powerSupplies + "/" + root.liveBattery + "/power_now" : ""
    printErrors: false
    onLoaded: {
      // Some firmware gives a discharge as a negative number.
      var microwatts = Math.abs(parseInt(String(text()).trim(), 10))
      root.liveWatts = root.liveOn && isFinite(microwatts) ? microwatts / 1e6 : 0
    }
    onLoadFailed: root.liveWatts = 0
  }

  Timer {
    interval: 2000
    running: root.liveOn
    repeat: true
    onTriggered: liveFile.reload()
  }

  // A resume is the one moment a sample is worth more than usual: the charge
  // reading either side of a suspend is the only evidence of what it cost,
  // and the timer above cannot have fired while the machine was down.
  // nova-sessiond hears of the wake from logind and tells the shell (Wake).
  Connections {
    target: Wake
    function onWoke() { root.sample() }
  }
}
