// stub: home/mobile/bin/mobile-data mobile-data
// stub: bin/rfkill rfkill-then
// stub: bin/gdbus gdbus
import QtQuick
import Quickshell
import Quickshell.Io

// What the mobile data service asks while connected with no panel open, by
// the lines its helper's stub writes for each call ($HOME/mobile-asked):
// nothing at rest but samples of the data counter (`meter wwan0`), every 2 s
// here (the entry's interval, the least there is), and no ping, which is
// the open panel's. It looks at the modem (`info`) when ModemManager says
// something changed, the stub of gdbus saying what the test writes to
// $HOME/gdbus-says, and when the helper says a step of its is due. A change
// that is no change of state is looked at ten seconds after the last look
// (two and a half here), a change of state a second on, and a state that
// keeps changing four seconds after the last look for one (two here). The
// samples are what the test waits for while it checks that nothing else was
// asked: the poll this replaces looked every 2 s. What else the service
// hears (messages, what is no look, the panel's latency, mobile data off,
// ModemManager gone, gdbus ended) is tests/qml/mobile-data-listen-test.qml's:
// the two were one test until it took most of the minute tests/qml/run gives
// a test. The service is a copy of the real one beside the stub, which it
// finds by its own path.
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
    check("what is no change of state waits ten seconds from the last look", service.lookEvery, 10000)
    service.lookEvery = 2500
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

  // Two samples, and past the moment a look spaced from the last would come.
  function stepDone() {
    mark = asked().length
    when(() => count("meter wwan0", mark) >= 2 && Date.now() - service.lastLook > service.lookEvery + 250, "two samples of the counter after the step", () => {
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

  // The helper's `info` running: a look begun, not yet answered. The next
  // step writes the next answer, which a look still running would read as
  // its own (CI: the clock set back seemed looked at 50 ms on, and its own
  // look came in the step after, "got 1, want 0").
  function looking() {
    return service.data.some(child => child.command !== undefined && child.command.length === 2 && child.command[1] === "info" && child.running)
  }

  function flapping() {
    mark = asked().length
    lookTimes = []
    flaps = 0
    flapFirst = Date.now()
    flap()
    flapper.start()
    when(() => flaps >= 16 && service.lastLook > flapLast && !looking(), "a state said again and again is looked at, after the last change too", () => {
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
      letGo()
    })
  }

  // The first gdbus monitor has listened all along: one that ended by
  // itself would be started again, and its look for what went unheard
  // would be one too many for the checks above.
  function letGo() {
    check("one gdbus monitor all along, " + Math.round((Date.now() - service.listenSince) / 1000) + " s: none ended by itself", [ran("monitor"), service.monitor.running], [1, true])
    service.release(holder)
    check("let go, the service rests", service.wanted, false)
    when(() => !service.monitor.running, "and gdbus with it", finish)
  }
}
