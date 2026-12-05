// stub: home/mobile/bin/mobile-data mobile-data
// stub: bin/rfkill rfkill-then
// stub: bin/gdbus gdbus
import QtQuick
import Quickshell
import Quickshell.Io

// What the mobile data service hears while no panel is open, and what it
// asks for it, by the lines its helper's stub writes for each call
// ($HOME/mobile-asked); how its looks are spaced while connected is
// tests/qml/mobile-data-poll-test.qml's. The two were one test until it took
// most of the minute tests/qml/run gives a test. The stub of gdbus says
// what the test writes to $HOME/gdbus-says. The text messages are read
// (`sms poll`) when ModemManager says one came, which is no look at the
// modem (`info`), and nor is what ModemManager says of nothing the bar shows
// (location, the signal's readings, the time, calls, firmware). Connected,
// the data counter is sampled (`meter wwan0`) every 2 s here (the entry's
// interval, the least there is), and nothing pings with the panel shut:
// with backgroundStats the throughput is kept, not the latency, and a ping
// answered after the panel shut is no sample. Off at the radio, nothing is
// asked and gdbus is not run: the radio is listened for, and turned on again
// it is heard and looked at. ModemManager not running is quiet too: its name
// taken is heard, and looked at, and the radio is not listened to for it.
// gdbus monitor would start ModemManager were its name not taken: with none
// there it is not run, and `gdbus wait` waits for the name (the stub of
// gdbus waits while $HOME/mm-owner says "none"). gdbus killed is started
// again a second on, the modem looked at for what went unheard meanwhile,
// and the messages read, as one may have come. No gdbus monitor ends by
// itself: one that did would be started again, and its look for what went
// unheard would be one too many for the checks that count none. The
// samples, and the reads of messages, are what the test waits for while it
// checks that nothing else was asked. This test checks what is looked at,
// not when, so a change of state is looked at a second on here. The service
// is a copy of the real one beside the stub, which it finds by its own path.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string serviceCopy: home + "/mobile/Service.qml"
  readonly property string modemPath: "/org/freedesktop/ModemManager1/Modem/0"
  property var service: null
  property Item stage: Item {}

  // A copy of the widget, as the service sees one: its entry samples every
  // 2 s, and its panel is shut.
  property QtObject holder: QtObject {
    property bool opened: false
    property bool stats: false
    function setting(name, fallback) { return name === "interval" ? 2 : name === "backgroundStats" ? stats : fallback }
  }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  function info(state, more) {
    return "hw=yes\nstate=" + state + "\nmanaged=yes\nprofile=home\n" + (more || "")
  }

  FileView {
    id: installed
    path: Quickshell.env("TEST_PLUGINS") + "/mobile-data/Service.qml"
    blockLoading: true
  }

  FileView {
    id: copyFile
    path: test.serviceCopy
    printErrors: false
    onSaved: meterFile.setText("used_bytes=2048\nnext_reset=2026-12-01\nrx_bytes=100\ntx_bytes=50\n")
  }

  FileView {
    id: meterFile
    path: test.home + "/mobile-meter"
    printErrors: false
    // The WWAN radio as the watch says it when it starts: soft-blocked.
    onSaved: radioFile.setText("idx 3 type 5 op 0 soft 1 hard 0\n")
  }

  FileView {
    id: radioFile
    path: test.home + "/rfkill-event"
    printErrors: false
    onSaved: infoFile.setText(test.info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=70\nused_bytes=1024\n"))
  }

  // What to do once the helper's next answer is written, so that nothing
  // the test does next can find the last one.
  property var afterInfo: null

  FileView {
    id: infoFile
    path: test.home + "/mobile-info"
    printErrors: false
    onSaved: {
      if (!test.service) return test.begin()
      const next = test.afterInfo
      test.afterInfo = null
      if (next) next()
    }
  }

  // <text> as the helper's next answer, then <then>.
  function answer(text, then) {
    afterInfo = then
    infoFile.setText(text)
  }

  FileView {
    id: nextFile
    path: test.home + "/rfkill-next"
    blockWrites: true
    printErrors: false
  }

  // What ModemManager has said, all of it, as the stub of gdbus reads it.
  property var said: []

  FileView {
    id: saysFile
    path: test.home + "/gdbus-says"
    blockWrites: true
    printErrors: false
  }

  function say(line) {
    said = said.concat([line])
    saysFile.setText(said.join("\n") + "\n")
  }

  function changed(what) {
    say(modemPath + ": org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Modem', {" + what + "}, @as [])")
  }

  FileView {
    id: holdFile
    path: test.home + "/mobile-hold"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: ownerFile
    path: test.home + "/mm-owner"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: gdbusCalls
    path: test.home + "/gdbus-calls"
    blockAllReads: true
    printErrors: false
  }

  // How many times gdbus was run as <what> ("wait", "monitor").
  function ran(what) {
    gdbusCalls.reload()
    return String(gdbusCalls.text()).split("\n").filter(line => line === what).length
  }

  function messaged(n) {
    say(modemPath + ": org.freedesktop.ModemManager1.Modem.Messaging.Added (objectpath '/org/freedesktop/ModemManager1/SMS/" + n + "', true)")
  }

  FileView {
    id: askedFile
    path: test.home + "/mobile-asked"
    blockAllReads: true
    printErrors: false
  }

  function asked() {
    askedFile.reload()
    return String(askedFile.text()).split("\n").filter(line => line !== "")
  }

  // How many of what was asked since <from> are <line>.
  function count(line, from) {
    return asked().slice(from || 0).filter(one => one === line).length
  }

  Component.onCompleted: copyFile.setText(installed.text())

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 8 s.
  function when(ready, what, then) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = 160
    waiter.restart()
  }

  Timer {
    id: waiter
    property var ready: null
    property var then: null
    property string what: ""
    property int left: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (ready()) {
        stop()
        then()
      } else if (--left <= 0) {
        stop()
        test.check(what, false, true)
        test.finish()
      }
    }
  }

  function begin() {
    const made = Qt.createComponent("file://" + serviceCopy)
    if (made.status !== Component.Ready) {
      check("the service loads: " + made.errorString(), false, true)
      return finish()
    }
    service = made.createObject(stage)
    // A look spaced from the last comes two and a half seconds after it,
    // within the two samples a check that nothing was asked waits for; a
    // look for a change of state, a second on.
    service.lookEvery = 2500
    service.stateEvery = 1000
    service.hold(holder)
    // gdbus started, and has said whose ModemManager's name is (named): what
    // the test says from then on, it says.
    when(() => service.connected && service.named && count("sms poll") === 1, "connected, the messages read, and gdbus listens", receive)
  }

  property int mark: 0

  function receive() {
    mark = asked().length
    messaged(3)
    when(() => count("sms poll", mark) === 1, "a message ModemManager says came is read", messageRead)
  }

  function messageRead() {
    check("a message is no look at the modem", count("info", mark), 0)
    mark = asked().length
    say("/org/freedesktop/ModemManager1/Bearer/1: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Bearer', {'Stats': <{'rx-bytes': <uint64 4096>, 'tx-bytes': <uint64 512>, 'duration': <uint32 60>}>}, @as [])")
    // As gdbus says them (checked against the real one on a private bus).
    say(modemPath + ": org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Modem.Location', {'Location': <{uint32 1: <'x'>}>}, @as [])")
    say(modemPath + ": org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Modem.Signal', {'Lte': <{'rssi': <-70.0>}>}, @as [])")
    say(modemPath + ": org.freedesktop.ModemManager1.Modem.Time.NetworkTimeChanged ('2026-12-05T10:00:00+01',)")
    say(modemPath + ": org.freedesktop.ModemManager1.Modem.Voice.CallAdded (objectpath '/org/freedesktop/ModemManager1/Call/1',)")
    say("/org/freedesktop/ModemManager1/Call/1: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Call', {'State': <3>}, @as [])")
    say(modemPath + ": org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.ModemManager1.Modem.Firmware', {'UpdateSettings': <(uint32 0, @a{sv} {})>}, @as [])")
    // Past the moment a look spaced from the last would come, too.
    when(() => count("meter wwan0", mark) >= 2 && Date.now() - service.lastLook > service.lookEvery + 250,
      "two samples of the counter after the connection's byte counts are said", bearerSaid)
  }

  // ModemManager says a connection's byte counts every half minute; the
  // bar shows nothing of them, and the counter is sampled from the
  // interface.
  function bearerSaid() {
    check("the connection's byte counts, the location, the signal's readings, the time, a call and the firmware are no look at the modem", count("info", mark), 0)
    // With backgroundStats on, the panel opened pings, and shut keeps the
    // throughput but not the latency, which would be on show, minutes old,
    // as it opens next.
    holder.stats = true
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=60\nrx_bytes=1000\ntx_bytes=500\nping_ms=40\n"), () => holder.opened = true)
    when(() => service.ping === 40, "the panel open, the latency is measured", () => {
      holder.opened = false
      mark = asked().length
      when(() => count("meter wwan0", mark) >= 2, "shut, two samples of the counter", () => {
        check("shut, with backgroundStats: no latency kept", [service.pings, service.ping], [[], -1])
        holder.stats = false
        lateAnswer()
      })
    })
  }

  // The panel opened, the helper asked for the latency answers only after
  // it has shut (the stub holds its answer until told): a ping answered
  // after the panel shut is no sample, which the panel would show, minutes
  // old, as it opens next.
  function lateAnswer() {
    holdFile.setText("hold")
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=61\nrx_bytes=2000\ntx_bytes=900\nping_ms=50\n"), () => {
      mark = asked().length
      holder.opened = true
    })
    when(() => count("info --verbose", mark) >= 1, "the panel open, the helper is asked for the latency", () => {
      holder.opened = false
      holdFile.setText("go")
      when(() => service.info.signal === "61", "its answer, after the panel shut, is read", () => {
        check("a ping answered after the panel shut is no sample", [service.pings, service.ping], [[], -1])
        turnOff()
      })
    })
  }

  function turnOff() {
    check("one gdbus monitor all along, " + Math.round((Date.now() - service.listenSince) / 1000) + " s: none ended by itself", [ran("monitor"), service.monitor.running], [1, true])
    answer(info("disabled", "radio=blocked\n"), () => changed("'State': <8>"))
    when(() => service.wwanState === "disabled" && !service.monitor.running, "mobile data turned off is read, and gdbus ends", off)
  }

  property int markOn: 0
  property int monitors: 0

  function off() {
    check("off, the service listens to the radio", [service.quiet, service.listening], [true, true])
    mark = asked().length
    monitors = ran("monitor")
    // Turned on again, with ModemManager not running. The radio's change
    // comes once that answer is there.
    ownerFile.setText("none")
    answer(info("noservice"), () => {
      markOn = asked().length
      nextFile.setText("idx 3 type 5 op 2 soft 0 hard 0\n")
    })
    when(() => service.wwanState === "noservice" && service.ownerWait.running, "the radio turned on is heard, and the modem looked at", turnedOn)
  }

  function turnedOn() {
    check("off, nothing was asked until the radio came on", asked().slice(mark, markOn), [])
    check("on, ModemManager not running: gdbus waits for its name, and gdbus monitor, which would start it, is not run",
      [service.listening, service.ownerWait.running, service.monitor.running, ran("monitor") - monitors], [false, true, false, 0])
    // ModemManager starts, and the SIM wants its PIN, which is no
    // connection either.
    answer(info("locked", "unlock=sim-pin\npin_tries=3\n"), () => ownerFile.setText("here"))
    when(() => service.wwanState === "locked" && service.named, "ModemManager started: gdbus monitors it, and the modem is looked at", () => {
      check("gdbus wait ended, gdbus monitor runs", [service.ownerWait.running, service.monitor.running], [false, true])
      answer(info("noservice"), () => say("The name org.freedesktop.ModemManager1 does not have an owner"))
      when(() => service.wwanState === "noservice", "ModemManager gone is heard, and looked at", noService)
    })
  }

  property int readBefore: 0

  function noService() {
    check("ModemManager gone: quiet, and gdbus monitor follows its name, which starts nothing, not the radio",
      [service.quiet, service.listening, service.monitor.running], [true, false, true])
    readBefore = count("sms poll")
    answer(info("searching"), () => say("The name org.freedesktop.ModemManager1 is owned by :1.9"))
    when(() => service.wwanState === "searching" && count("sms poll") === readBefore + 1,
      "ModemManager started is heard, the modem looked at, and the messages read as they can come again", searching)
  }

  // Searching, a message comes, and another: each is read, and nothing more
  // is asked meanwhile, the second a good second after the first.
  function searching() {
    check("searching: neither quiet nor connected", [service.quiet, service.connected], [false, false])
    mark = asked().length
    messaged(4)
    when(() => count("sms poll", mark) === 1, "a message is read", () => {
      messaged(5)
      when(() => count("sms poll", mark) === 2, "and the next", atRest)
    })
  }

  function atRest() {
    check("searching, at rest: the messages read, the modem not looked at, the counter not sampled",
      asked().slice(mark), ["sms poll", "sms poll"])
    mark = asked().length
    const waits = ran("wait")
    const at = Date.now()
    service.monitor.signal(15)
    when(() => !service.monitor.running, "gdbus killed ends", () => {
      when(() => service.monitor.running && service.named && count("info", mark) === 1,
        "ended by itself, gdbus is started again, and the modem looked at for what went unheard", () => {
          const took = Date.now() - at
          check("started again a second on, gdbus wait first: " + took + " ms", [took >= 900, ran("wait") - waits], [true, 1])
          when(() => count("sms poll", mark) >= 1, "and the messages read, as one may have come unheard", () => {
            check("the messages read once", count("sms poll", mark), 1)
            letGo()
          })
        })
    })
  }

  // Three gdbus monitors in all: the first, the one ModemManager's start
  // began, and the one after the kill.
  function letGo() {
    check("every gdbus monitor began for a reason of the test's: none ended by itself", ran("monitor"), 3)
    service.release(holder)
    check("let go, the service rests", service.wanted, false)
    when(() => !service.monitor.running, "and gdbus with it", finish)
  }
}
