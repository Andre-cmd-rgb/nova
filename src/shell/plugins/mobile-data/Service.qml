import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui

// What the mobile data widget (BarWidget.qml) shows, asked once for every
// screen's copy of it, while a copy holds it: the modem's state from the
// sibling CLI, looked at when ModemManager says something changed and every
// 1.5 s while a panel is open; its text messages, read out when ModemManager
// says one came; the data counter, sampled while connected; and, while there
// is nothing to look at (no SIM, mobile data off, no modem, no ModemManager),
// the radio, ModemManager or /dev listened to instead. Nothing is polled at
// rest: one gdbus waits for ModemManager's signals, as Rfkill's one rfkill
// waits for the radios'. The switch's toggle runs here too, so that it is
// made once, whichever copy is clicked.
BarWidgetService {
  id: modem

  // Absolute path to the sibling CLI, resolved from this file's own location
  // so nothing has to be symlinked onto PATH and the plugin keeps working if
  // the directory is renamed. Decoded, because resolvedUrl percent-encodes
  // anything unusual in the path.
  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("bin/mobile-data")).replace(/^file:\/\//, ""))

  // Seconds between samples of the data counter while connected with the
  // panel shut: the bar entry's "interval", else 10, and never under 2.
  readonly property int pollInterval: {
    var seconds = Number(setting("interval", 10))
    return isFinite(seconds) && seconds > 0 ? Math.max(2, Math.round(seconds)) : 10
  }

  // Keep the throughput worked out while the panel is shut, from the data
  // counter's samples, so that it opens on numbers already there rather than
  // an empty window filling up in front of you; off unless the bar entry
  // says so. The ping is the open panel's alone: an echo bound to the modem
  // wakes its radio each time, and asked every ten seconds it kept a laptop's
  // modem out of its low-power state all day.
  readonly property bool backgroundStats: {
    var value = setting("backgroundStats", false)
    return value === true || value === "true" || value === 1 || value === "1"
  }

  // Text messages sit in the modem's own storage until something reads them
  // out. `sms poll` is that something — it files what has arrived, says so,
  // and clears it off the modem — and this service is what runs it, as
  // ModemManager says one came, because the plugin has no daemon and nothing
  // else would.
  readonly property bool smsNotifications: {
    var value = setting("smsNotifications", true)
    return value !== false && value !== "false" && value !== 0 && value !== "0"
  }

  property var info: ({})
  readonly property string wwanState: info.state || "absent"
  readonly property bool hwPresent: info.hw === "yes"
  // Switched off for want of a SIM, so out of the bar altogether, until a SIM
  // is seen in the slot (or mobile-data check, from Settings, finds one).
  readonly property bool parked: wwanState === "parked"
  readonly property bool shown: hwPresent && !parked
  readonly property bool connected: wwanState === "connected"
  // The radio is on and something is under way: the modem is booting after a
  // suspend, or a connection is being set up. Mobile data is not off, and a
  // switch sitting in the off position says it is — which is what makes
  // people flip it.
  readonly property bool pending: wwanState === "starting" || wwanState === "connecting"
  readonly property bool live: connected || pending
  // A computer without a modem is hidden from the bar.
  readonly property bool noModem: info.hw === "no" && wwanState === "absent"
  // Mobile data off at the radio, as the helper reads rfkill: by the switch,
  // or because the modem could not be turned on. Only an rfkill change
  // brings it back. ModemManager's own disabled or failed with the radio on
  // (the moment after the radio comes on, a SIM it could not read) is not
  // this, and ModemManager says when it changes.
  readonly property bool off: info.radio === "blocked" && (wwanState === "disabled" || wwanState === "failed")
  // ModemManager not running: nothing says anything of the modem until it
  // starts, which gdbus says (ownerWait, monitor).
  readonly property bool noService: wwanState === "noservice"
  // Parked, off, with no modem or no ModemManager, nothing changes until a
  // radio does, a SIM goes in a parked modem, a modem comes or ModemManager
  // starts: the service listens for those.
  readonly property bool quiet: parked || off || noModem || noService
  readonly property bool busy: actionProc.running

  // Why the last toggle failed, straight from the CLI. Cleared when one
  // succeeds, and when the link comes up by any other route.
  property string lastError: ""

  // The switch throws on click and shows where we are heading while the CLI
  // call is still in flight, rather than sitting on the stale value.
  property bool desired: false

  // Throughput is the delta between successive --verbose samples; ping keeps a
  // short rolling average so the number does not jitter every 1.5 s.
  property real prevRx: 0
  property real prevTx: 0
  property real prevAt: 0
  property string prevIface: ""
  property real downRate: 0
  property real upRate: 0
  property var pings: []
  property real ping: -1

  // A look asked for while one is under way is taken after it: what it was
  // asked for may have come after that one read the modem.
  property bool lookAgain: false

  function refresh() {
    lastLook = Date.now()
    lookLater.stop()
    if (statusProc.running) lookAgain = true
    else statusProc.running = true
  }

  function refreshDetails() {
    if (!detailsProc.running) detailsProc.running = true
  }

  // The helper's key=value lines.
  function parse(raw) {
    var read = {}
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var eq = lines[i].indexOf("=")
      if (eq > 0) read[lines[i].slice(0, eq)] = lines[i].slice(eq + 1)
    }
    return read
  }

  function updateInfo(raw) {
    var next = parse(raw)
    // A transient empty read must not blink the widget out of the bar.
    if (Object.keys(next).length === 0) return
    // A plain look, connected on the same interface, has no counters: the
    // rates stay as the last samples left them.
    if (next.rx_bytes !== undefined || next.state !== "connected" || (next.iface || "") !== prevIface) updateRates(next)
    info = next
    // A step of the helper's that waits (a SIM set up again a minute after
    // it failed, a modem given its minute to come up) says when it is due,
    // again=<seconds>: looked at then, as ModemManager need say nothing
    // meanwhile, and a twentieth later, as a Timer may come that much early.
    const again = Number(next.again)
    if (again > 0) {
      stepDue.interval = Math.ceil(again * 1050) + 250
      stepDue.restart()
    } else {
      stepDue.stop()
    }
  }

  // The data counter's sample: what the bar shows of it, should it have
  // moved, and with backgroundStats the throughput from its byte counters.
  function updateMeter(raw) {
    var read = parse(raw)
    if (backgroundStats && connected && read.rx_bytes !== undefined)
      updateRates({ state: info.state, iface: info.iface, rx_bytes: read.rx_bytes, tx_bytes: read.tx_bytes })
    var shown = {}
    var moved = false
    for (var key in read) {
      if (key === "rx_bytes" || key === "tx_bytes") continue
      shown[key] = read[key]
      if (info[key] !== read[key]) moved = true
    }
    if (moved) info = Object.assign({}, info, shown)
  }

  function updateRates(next) {
    var iface = next.iface || ""
    var now = Date.now() / 1000
    var rx = parseFloat(next.rx_bytes)
    var tx = parseFloat(next.tx_bytes)
    var haveCounters = isFinite(rx) && isFinite(tx)

    // Nothing to measure without a link, and a window carried across an outage
    // would open the panel on a latency from before it.
    if ((next.state || "") !== "connected") {
      resetStats()
      prevIface = iface
      return
    }

    if (!haveCounters || iface !== prevIface || prevAt === 0) {
      // First sample after open, or the modem moved interface — a delta
      // against the old counters would manufacture a spike.
      downRate = 0
      upRate = 0
    } else {
      var dt = now - prevAt
      if (dt > 0) {
        downRate = Math.max(0, (rx - prevRx) / dt)
        upRate = Math.max(0, (tx - prevTx) / dt)
      }
    }
    prevIface = iface
    prevRx = haveCounters ? rx : 0
    prevTx = haveCounters ? tx : 0
    prevAt = haveCounters ? now : 0

    // A ping answered after the panel shut is no sample: it would be on
    // show as the panel opens next.
    if (next.ping_ms === undefined || !panelOpen) return
    var v = parseFloat(next.ping_ms)
    var samples = pings.slice()
    samples.push(isFinite(v) && v >= 0 ? v : null)
    while (samples.length > 5) samples.shift()
    pings = samples

    // Median, not mean. One slow sample — a retransmit at low signal, a
    // radio waking up — would otherwise drag the average for the next five
    // ticks, which reads as latency slowly settling rather than as a single
    // outlier passing through the window.
    var seen = []
    for (var j = 0; j < samples.length; j++) {
      if (typeof samples[j] === "number") seen.push(samples[j])
    }
    seen.sort(function (a, b) { return a - b })
    var mid = seen.length / 2
    ping = seen.length === 0 ? -1
      : seen.length % 2 === 1 ? seen[(seen.length - 1) / 2]
      : (seen[mid - 1] + seen[mid]) / 2
  }

  function resetStats() {
    prevAt = 0
    prevIface = ""
    downRate = 0
    upRate = 0
    clearPings()
  }

  function clearPings() {
    pings = []
    ping = -1
  }

  function toggleData() {
    if (busy) return
    lastError = ""
    desired = !live
    actionProc.running = true
  }

  onConnectedChanged: if (connected) lastError = ""

  // Shut, the panel's numbers go. With backgroundStats the throughput is
  // kept, from the counter's samples, but not the latency: nothing pings
  // with the panel shut, and the panel opened later would show the last
  // one, from minutes before, until five new samples had come.
  onPanelOpenChanged: {
    if (panelOpen) return
    if (backgroundStats) clearPings()
    else resetStats()
  }

  Process {
    id: statusProc
    command: [modem.helper, "info"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: modem.updateInfo(text)
    }
    onExited: {
      if (!modem.lookAgain) return
      modem.lookAgain = false
      if (modem.wanted) modem.refresh()
    }
  }

  // The verbose feed adds byte counters and an interface-bound ping; the ping
  // can burn its full 1 s timeout, and wakes the modem's radio, so it is
  // asked for only when someone is watching: an open panel.
  Process {
    id: detailsProc
    command: [modem.helper, "info", "--verbose"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: modem.updateInfo(text)
    }
  }

  // Turning the radio back on re-enumerates the modem, so this can take
  // fifteen seconds or so; `busy` holds the switch in place meanwhile. Kept
  // as a property: tests/qml/mobile-data-test.qml reads its running, true as
  // soon as it is set, where busy follows once it has started.
  property Process actionProc: Process {
    command: [modem.helper, "toggle"]
    stderr: StdioCollector {
      id: actionErrors
      waitForEnd: true
    }
    // The CLI explains its refusals — no SIM, not registered yet, the modem
    // wants a power cycle. Dropping that on the floor left the switch flicking
    // back with no reason given anywhere but a terminal.
    onExited: function (code) {
      modem.lastError = code === 0 ? "" : Util.failureText(actionErrors.text, "")
      modem.panelOpen ? modem.refreshDetails() : modem.refresh()
    }
  }

  // ------------------------------------------------------ ModemManager, heard

  // Each change ModemManager makes to a modem (its state, signal, operator,
  // technology, bearers), a modem come or gone (InterfacesAdded and
  // InterfacesRemoved, on its object manager), a text message received
  // (Messaging.Added), and ModemManager itself started or stopped, which
  // gdbus says in lines of its own: "The name … is owned by …" and "… does
  // not have an owner", one of them as it starts. Its signals are the lines
  // that begin with the object's path. One gdbus, while a copy holds the
  // widget and there is a modem whose radio is on (listen), waits for them
  // and wakes only when ModemManager says something; the look every ten
  // seconds it replaces ran a dozen programs each time whether anything had
  // changed or not. Off is not watched: `info` says off whatever ModemManager
  // says, until the radio is on again (Rfkill). In English whatever the
  // session's language, as its own lines are read by their words.
  //
  // gdbus monitor asks the bus to start ModemManager as it starts, should
  // its name have no owner (D-Bus activation): one stopped by hand, or kept
  // from starting, would be started by the bar. So `gdbus wait`, which starts
  // nothing, waits for the name first (and ends at once when it has an
  // owner), and gdbus monitor starts only then; from then on it follows the
  // name itself, saying when ModemManager goes and when it comes back, and
  // starts nothing. A listener that ends by itself (gdbus killed, the bus
  // restarted) is started again after a wait (Backoff), gdbus wait first.
  // Kept as properties: tests/qml/mobile-data-poll-test.qml and
  // mobile-data-listen-test.qml read their running.
  readonly property bool listen: wanted && !off && !noModem
  onListenChanged: keepListening()

  // Whether the listener was asked to run. One asked to stop ends a moment
  // later, and its end is no news: a listener wanted again meanwhile starts
  // as it ends.
  property bool listenAsked: false
  // When gdbus monitor last started, by the wall clock.
  property double listenSince: 0
  // The listener ended by itself: what ModemManager said until it listens
  // again went unheard, and gdbus's first line is a look, and a read of the
  // messages.
  property bool missed: false

  function keepListening() {
    if (!listen) {
      listenBackoff.reset()
      listenAsked = false
      missed = false
      ownerWait.running = false
      monitor.running = false
      return
    }
    if (listenAsked || listenBackoff.running || ownerWait.running || monitor.running) return
    listenAsked = true
    ownerWait.running = true
  }

  function listenEnded(since) {
    listenAsked = false
    missed = true
    listenBackoff.failed(since)
  }

  property Backoff listenBackoff: Backoff {
    onTriggered: modem.keepListening()
  }

  property Process ownerWait: Process {
    command: ["gdbus", "wait", "--system", "org.freedesktop.ModemManager1"]
    environment: ({ LC_ALL: "C" })
    onExited: function (code) {
      if (!modem.listenAsked) modem.keepListening()
      else if (code === 0) modem.monitor.running = true
      else modem.listenEnded(0)
    }
  }

  property Process monitor: Process {
    command: ["gdbus", "monitor", "--system", "--dest", "org.freedesktop.ModemManager1"]
    environment: ({ LC_ALL: "C" })
    onRunningChanged: {
      if (!running) return
      modem.named = false
      modem.listenSince = Date.now()
    }
    onExited: {
      if (!modem.listenAsked) modem.keepListening()
      else modem.listenEnded(modem.listenSince)
    }
    stdout: SplitParser {
      onRead: function (line) { modem.heard(String(line)) }
    }
  }

  // Whether gdbus has said whose ModemManager's name is, as it does first.
  // That line is news only when it differs from the last look (ModemManager
  // come while gdbus wait waited, after a look that found it not running),
  // or when the listener ended and what came meanwhile went unheard.
  property bool named: false

  readonly property string smsPath: "/org/freedesktop/ModemManager1/SMS/"
  readonly property string bearerPath: "/org/freedesktop/ModemManager1/Bearer/"
  readonly property string callPath: "/org/freedesktop/ModemManager1/Call/"
  // What ModemManager says every few seconds while something asks for it,
  // of nothing the bar shows: where the modem is (Location), the signal's
  // readings in detail (Signal), the network's time (Time), calls (Voice,
  // and the calls' own objects) and the firmware (Firmware). A look at
  // each kept the modem looked at about once a second.
  readonly property var unshown: /ModemManager1\.Modem\.(Location|Signal|Time|Voice|Firmware)['.]/
  // A change of state: the modem's (StateChanged, and its State property),
  // a modem or a connection come or gone (the object manager's
  // InterfacesAdded and InterfacesRemoved), ModemManager come or gone.
  readonly property var stateSaid: /\.StateChanged |'State': |\.ObjectManager\.Interfaces(Added|Removed) /

  function heard(line) {
    const signal = line.charAt(0) === "/"
    if (!signal) {
      if (line.indexOf("org.freedesktop.ModemManager1") < 0) return
      const there = line.indexOf(" is owned by ") > 0
      if (!there && line.indexOf(" does not have an owner") < 0) return
      if (!named) {
        named = true
        const news = missed || there === noService
        // A message that came while nothing listened went unheard too: the
        // messages are read, as a watch that begins reads them.
        if (missed && there && smsWatched) readSms()
        missed = false
        if (!news) return
      }
    }
    if (signal && (unshown.test(line) || line.indexOf(callPath) === 0)) return
    if (parked) {
      if (signal) plugged()
      return
    }
    // A message, come or coming in parts: read out a moment later. What
    // ModemManager says of its message store changes nothing the bar shows.
    if (signal && (line.indexOf(".Messaging.") > 0 || line.indexOf(smsPath) === 0 || line.indexOf("'" + smsPath) > 0)) {
      if ((line.indexOf(".Messaging.Added ") > 0 || line.indexOf(smsPath) === 0) && smsWatched) smsSoon.restart()
      return
    }
    // A connection's own object: its byte counts (Stats), which ModemManager
    // updates every half minute while connected, and its addresses. What the
    // bar shows of a connection comes with the modem's state, said apart, and
    // the data counter is sampled from the interface.
    if (signal && line.indexOf(bearerPath) === 0) return
    if (!signal || stateSaid.test(line)) {
      lookForState()
      return
    }
    lookSpaced()
  }

  // A change of state is looked at a second after ModemManager says it: a
  // modem going from one state to the next says several things at once, and
  // they are one look. One that keeps changing (a modem at a weak signal,
  // between searching and registered, every second or so) is looked at
  // <stateEvery> after the last look for a change of state, not a second
  // after each, which came about once a second, ten times as often as the
  // poll this replaced. Any other change (signal, operator, technology,
  // registration, the SIM) waits until <lookEvery> after the last look, a
  // second at least, as the look every ten seconds did: the signal's
  // quality can change every second or two. With the panel open, its own
  // looks come every 1.5 s.
  Timer {
    id: lookSoon
    onTriggered: {
      if (modem.panelOpen) return
      modem.lastStateLook = Date.now()
      modem.refresh()
    }
  }

  // A last look ahead of the clock (a clock set back) waits <stateEvery>.
  function lookForState() {
    if (lookSoon.running) return
    lookSoon.interval = Math.min(stateEvery, Math.max(1000, lastStateLook + stateEvery - Date.now()))
    lookSoon.start()
  }

  // When the last look began, by the wall clock, and the last for a change
  // of state; the least time between two looks for what is no change of
  // state, and between two for a change of state. Properties, so that the
  // test can wait less.
  property double lastLook: 0
  property double lastStateLook: 0
  property int lookEvery: 10000
  property int stateEvery: 4000

  function lookSpaced() {
    if (lookSoon.running || lookLater.running) return
    lookLater.interval = Math.min(lookEvery, Math.max(1000, lastLook + lookEvery - Date.now()))
    lookLater.start()
  }

  Timer {
    id: lookLater
    onTriggered: if (!modem.panelOpen) modem.refresh()
  }

  Timer {
    id: stepDue
    onTriggered: if (!modem.panelOpen) modem.refresh()
  }

  // Coming up (a modem re-enumerates about half a minute after a sleep) or
  // connecting: looked at every half minute besides, should ModemManager say
  // nothing of how it ends, as it says nothing of a modem it has not found.
  Timer {
    interval: 30000
    running: modem.wanted && modem.pending && !modem.panelOpen
    repeat: true
    onTriggered: modem.refresh()
  }

  Timer {
    interval: 1500
    running: modem.panelOpen
    repeat: true
    triggeredOnStart: true
    onTriggered: modem.refreshDetails()
  }

  // ------------------------------------------------------------- text messages

  // Watched for while the modem could take one: not with the radio blocked
  // or the modem disabled, as messages arrive at the modem, and with mobile
  // data off there is nothing to find; nor without ModemManager, which is
  // what would read them. Read out once each time the watch begins, so that
  // one that came while the shell was down, or while nothing watched, is
  // announced then; and after that as ModemManager says one came.
  readonly property bool smsWatched: wanted && smsNotifications && shown && !off && wwanState !== "disabled" && !noService
  onSmsWatchedChanged: if (smsWatched) readSms()

  property bool smsAgain: false

  function readSms() {
    if (smsProc.running) smsAgain = true
    else smsProc.running = true
  }

  // A message comes in parts, each said: it is read once they have stopped
  // coming for a second.
  Timer {
    id: smsSoon
    interval: 1000
    onTriggered: modem.readSms()
  }

  Process {
    id: smsProc
    command: [modem.helper, "sms", "poll"]
    onExited: {
      if (!modem.smsAgain) return
      modem.smsAgain = false
      if (modem.smsWatched) running = true
    }
  }

  // ---------------------------------------------------------- the data counter

  // Connected with the panel shut, the data counter is sampled every
  // <pollInterval> seconds: the interface's byte counters, added up by the
  // helper (`meter`, one bash, which asks ModemManager and NetworkManager
  // nothing). Nothing says when they move, and the interface's counters start
  // again from nothing when the modem goes (a sleep): what moved after the
  // last sample is not counted then, so the samples are what keeps the
  // count. With backgroundStats the throughput is worked out from them too.
  Timer {
    interval: modem.pollInterval * 1000
    running: modem.wanted && modem.connected && !modem.panelOpen
    repeat: true
    onTriggered: modem.sample()
  }

  function sample() {
    if (meterProc.running) return
    meterProc.command = [helper, "meter", info.iface || ""]
    meterProc.running = true
  }

  Process {
    id: meterProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: modem.updateMeter(text)
    }
  }

  // ------------------------------------------------------------ quiet, waiting

  // Quiet, a look is taken when the WWAN radio changes: unblocked, which is
  // the switch or `nova mobile-data on` turning mobile data on, `mobile-data
  // check` from Settings bringing a parked modem back, or airplane mode going
  // off, after which `info` blocks a parked one again; or one appearing where
  // there was no modem. The shell's one rfkill watch (Rfkill) is held
  // meanwhile; it says the radios as they are when it starts, and when it
  // already runs they are taken from it, as a blocked one is what is known.
  // Not for ModemManager not running: what ends that is ModemManager
  // starting, which the monitor hears, and the radio says nothing of it.
  readonly property bool listening: wanted && quiet && !noService

  // A modem that goes, its switch with it (op 1), is looked at too: one
  // taken out, or one coming back after a sleep.
  function heardRadio(change) {
    if (change.type !== Rfkill.wwan) return
    if (noModem || !change.soft || change.op === 1) refresh()
  }

  onListeningChanged: {
    if (!listening) {
      Rfkill.release()
      return
    }
    Rfkill.hold()
    const known = Rfkill.switches
    for (const idx in known) heardRadio({ idx: idx, type: known[idx].type, op: 0, soft: known[idx].soft, hard: known[idx].hard })
  }

  Component.onDestruction: if (listening) Rfkill.release()

  Connections {
    target: Rfkill
    enabled: modem.listening
    function onHeard(change) { modem.heardRadio(change) }
  }

  // Parked, the modem is in low power and ModemManager still reads its slot;
  // a SIM put in while the computer runs has it probe the modem afresh, which
  // the monitor hears, and `info` looks at the slot a few seconds later, once
  // the probe has settled, and half a minute later. A SIM there brings the
  // modem back. ModemManager says nothing more of a modem in low power, so
  // this costs nothing while the slot stays empty.
  function plugged() {
    plugSoon.restart()
    if (!plugLater.running) plugLater.start()
  }

  // A modem with no radio switch of its own, plugged in where there was none,
  // shows as character devices (cdc-wdm0, wwan0mbim0, ttyUSB0): in /dev, and
  // linked in /dev/char once udev has them. FileView watches a path and its
  // folder, so /dev/char is both. ModemManager takes a few seconds to some
  // tens of seconds to probe a modem: it is looked at then, and half a
  // minute later.
  FileView {
    path: modem.wanted && modem.noModem ? "/dev/char" : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: {
      plugSoon.restart()
      plugLater.restart()
    }
  }

  Timer {
    id: plugSoon
    interval: 3000
    onTriggered: modem.refresh()
  }

  Timer {
    id: plugLater
    interval: 30000
    onTriggered: modem.refresh()
  }

  // Held again after a rest, the modem is looked at afresh: quiet, nothing
  // else would look, and it may have changed meanwhile. Let go, the looks
  // still to come are dropped.
  onWantedChanged: {
    if (wanted) {
      refresh()
      return
    }
    lookAgain = false
    smsAgain = false
    lookSoon.stop()
    lookLater.stop()
    stepDue.stop()
    smsSoon.stop()
    plugSoon.stop()
    plugLater.stop()
  }
}
