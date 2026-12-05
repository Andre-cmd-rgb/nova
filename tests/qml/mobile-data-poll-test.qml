// stub: home/mobile/bin/mobile-data mobile-data
// stub: bin/rfkill rfkill-then
// stub: bin/gdbus gdbus
import QtQuick
import Quickshell
import Quickshell.Io

// What the mobile data service asks while no panel is open, by the lines its
// helper's stub writes for each call ($HOME/mobile-asked): nothing at rest.
// It looks at the modem (`info`) when ModemManager says something changed,
// the stub of gdbus saying what the test writes to $HOME/gdbus-says, and it
// reads the text messages (`sms poll`) when ModemManager says one came.
// Connected, it samples the data counter (`meter wwan0`), every 2 s here
// (the entry's interval, the least there is), and pings nothing: that is the
// open panel's. Off at the radio, nothing is asked and gdbus is not run: the
// radio is listened for, and turned on again it is heard and looked at.
// ModemManager not running is quiet too: its name taken is heard, and
// looked at, and the radio is not listened to for it. gdbus monitor would
// start ModemManager were its name not taken: with none there it is not
// run, and `gdbus wait` waits for the name (the stub of gdbus waits while
// $HOME/mm-owner says "none"). gdbus killed is started again a second on,
// the modem looked at for what went unheard meanwhile, and the messages
// read, as one may have come. What ModemManager
// says of nothing the bar shows (location, the signal's readings, the time,
// calls, firmware) is no look; a change that is no change of state is looked
// at ten seconds after the last look (four here), a change of state a
// second on, and a state that keeps changing four seconds after the last
// look for one (two here). The samples, and the
// reads of messages, are what the test waits for while it checks that
// nothing else was asked: the poll this replaces looked every 2 s. The service is a copy of the real one beside
// the stub, which it finds by its own path.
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

  // <then> once <ready> holds, looked at every 50 ms; <what> fails after 8 s,
  // or after <seconds>.
  function when(ready, what, then, seconds) {
    waiter.ready = ready
    waiter.what = what
    waiter.then = then
    waiter.left = (seconds || 8) * 20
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
    check("what is no change of state waits ten seconds from the last look", service.lookEvery, 10000)
    service.lookEvery = 4000
    check("a state that keeps changing waits four seconds from the last look for one", service.stateEvery, 4000)
    service.stateEvery = 2000
    service.hold(holder)
    // gdbus started, and has said whose ModemManager's name is (named): what
    // the test says from then on, it says.
    when(() => count("meter wwan0") >= 2 && service.named, "connected, the data counter is sampled, and gdbus listens", connected)
  }

  property int mark: 0

  function connected() {
    check("the service reads the modem connected, and gdbus waits for ModemManager", [service.connected, service.monitor.running], [true, true])
    check("connected, two samples of the counter: one look, as the copy took hold, no ping, and the messages read once",
      [count("info"), count("info --verbose"), count("sms poll")], [1, 0, 1])
    check("the counter's sample is what the bar shows", service.info.used_bytes, "2048")
    check("no throughput is worked out with the panel shut, unless backgroundStats says so", [service.backgroundStats, service.downRate, service.pings.length], [false, 0, 0])
    mark = asked().length
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=LTE\nsignal=40\n"), () => changed("'SignalQuality': <(uint32 40, true)>"))
    when(() => service.info.signal === "40", "a change ModemManager says is looked at", signalled)
  }

  function signalled() {
    check("one look for it, plain", [count("info", mark), count("info --verbose", mark)], [1, 0])
    mark = asked().length
    // The helper says a step of its is due in a second (again=1): looked at
    // then, once, as ModemManager need say nothing meanwhile.
    // Each answer is waited for (its signal) before the next is written: the
    // stub reads the file a moment after it notes the call.
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=LTE\nsignal=41\nagain=1\n"), () => changed("'State': <11>"))
    when(() => service.info.signal === "41", "a change ModemManager says is looked at", () => {
      answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=LTE\nsignal=45\n"), () => {})
      when(() => service.info.signal === "45", "looked at again when the helper said a step was due", () => {
        check("two looks: the change's, and the step's", count("info", mark), 2)
        spaced()
      })
    })
  }

  // Right after a look, the signal's quality and the technology change: one
  // look for both, <lookEvery> after the last, not a second on. A change of
  // state just after it is looked at a second on all the same.
  function spaced() {
    const before = service.lastLook
    const saidAt = Date.now()
    mark = asked().length
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=55\n"), () => {
      changed("'SignalQuality': <(uint32 55, true)>")
      changed("'AccessTechnologies': <uint32 32768>")
    })
    when(() => service.info.signal === "55", "a change of signal and technology is looked at", () => {
      check("once, " + service.lookEvery + " ms after the last look, not a second after the change: " + (service.lastLook - saidAt) + " ms after",
        [count("info", mark), service.lastLook - before >= service.lookEvery - 100, service.lastLook - saidAt >= 2000], [1, true, true])
      const stateAt = Date.now()
      mark = asked().length
      answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=60\n"), () => changed("'State': <11>"))
      when(() => service.info.signal === "60", "a change of state just after is looked at", () => {
        const took = Date.now() - stateAt
        check("a second on, not spaced: " + took + " ms", [count("info", mark), took < 3000], [1, true])
        stepDone()
      })
    })
  }

  function stepDone() {
    mark = asked().length
    when(() => count("meter wwan0", mark) >= 2, "two samples of the counter after the step", () => {
      check("the step done, nothing more is due: no look", count("info", mark), 0)
      flapping()
    })
  }

  // A modem at a weak signal, between searching and registered: its state
  // said every 0.3 s, sixteen times. One look a second after the first,
  // then each <stateEvery> after the last (2 s here), the last after the
  // last change: three, where a look a second after each was five.
  property var lookTimes: []
  property Connections looks: Connections {
    target: test.service
    function onLastLookChanged() { test.lookTimes = test.lookTimes.concat([Date.now()]) }
  }

  property int flaps: 0
  property double flapFirst: 0
  property double flapLast: 0

  function flap() {
    flapLast = Date.now()
    changed("'State': <" + (flaps % 2 === 0 ? 7 : 8) + ">")
    if (++flaps >= 16) flapper.stop()
  }

  Timer {
    id: flapper
    interval: 300
    repeat: true
    onTriggered: test.flap()
  }

  function flapping() {
    mark = asked().length
    lookTimes = []
    flaps = 0
    flapFirst = Date.now()
    flap()
    flapper.start()
    when(() => flaps >= 16 && service.lastLook > flapLast, "a state said again and again is looked at, after the last change too", () => {
      const gaps = lookTimes.map((at, i) => at - (i === 0 ? flapFirst : lookTimes[i - 1]))
      check("said sixteen times in " + (flapLast - flapFirst) + " ms: looked at " + count("info", mark) + " times, " + JSON.stringify(gaps) + " ms apart",
        [count("info", mark) <= 3, gaps[0] >= 900 && gaps[0] < 2000, gaps.slice(1).every(gap => gap >= service.stateEvery - 150)], [true, true, true])
      clockBack()
    })
  }

  // The clock set back an hour: the last look for a state is an hour ahead
  // of it, and the next waits <stateEvery>, not the hour.
  function clockBack() {
    service.lastStateLook = Date.now() + 3600000
    const at = Date.now()
    answer(info("connected", "iface=wwan0\noperator=Smoke\ntech=5G\nsignal=62\n"), () => changed("'State': <11>"))
    when(() => service.info.signal === "62", "after the clock went back, a change of state is looked at", () => {
      const took = Date.now() - at
      check("after the clock went back, " + service.stateEvery + " ms on at most: " + took + " ms", took < service.stateEvery + 1000, true)
      receive()
    })
  }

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
    when(() => count("meter wwan0", mark) >= 2, "two samples of the counter after the connection's byte counts are said", bearerSaid)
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

  // The first gdbus monitor has listened for half a minute or so by now: it
  // runs until it is stopped, as the real one does, and the stub's too. One
  // that ended by itself would be started again, and the look for what went
  // unheard would be one too many for the checks above. The stub's monitor
  // once ended by itself after some 30.5 s: 34 s on, it would be gone.
  function turnOff() {
    when(() => Date.now() - service.listenSince > 34000, "34 s of gdbus monitor", () => {
      check("one gdbus monitor all along, for 34 s: none ended by itself", [ran("monitor"), service.monitor.running], [1, true])
      answer(info("disabled", "radio=blocked\n"), () => changed("'State': <8>"))
      when(() => service.wwanState === "disabled" && !service.monitor.running, "mobile data turned off is read, and gdbus ends", off)
    }, 15)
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

  function letGo() {
    service.release(holder)
    check("let go, the service rests", service.wanted, false)
    when(() => !service.monitor.running, "and gdbus with it", finish)
  }
}
