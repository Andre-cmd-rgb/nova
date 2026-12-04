// stub: bin/curl record
// stub: bin/nova-time record
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/panels/weather" as Weather
import "plugins/panels/weather/Model.js" as Model

// The time zone set from the weather's place (Settings → Date & Time): the
// zone Open-Meteo answers in goes to nova time while shell.json's
// timeZone.automatic is on, once for each new zone, and never while it is
// off; for a place guessed from the internet address, once two answers in
// a row agree on it, and for a place set, at once. curl is a stub, so no
// request leaves the machine; nova time one that notes what it was asked.
ShellRoot {
  id: test

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({ timeZone: { automatic: false } })
  }
  property Weather.Forecast forecast: Weather.Forecast { shell: test.fakeShell }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  FileView {
    id: calls
    path: Quickshell.env("HOME") + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }

  function asked() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.indexOf("nova-time") === 0)
  }

  // Each step: { want, then }: once asked() has <want> lines (or 3 s on,
  // and 300 ms on where it is to stay as it is), <then>.
  property var steps: []
  property real since: 0
  Timer {
    id: next
    interval: 50
    repeat: true
    onTriggered: {
      const step = test.steps[0]
      const waited = Date.now() - test.since
      if (asked().length < step.want && waited < 3000) return
      if (waited < 300) return
      test.steps.shift()
      test.since = Date.now()
      step.then()
      if (test.steps.length === 0) next.stop()
    }
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("the zone of Open-Meteo's answer", [Model.meteoZone({ timezone: "Europe/Rome" }), Model.meteoZone({ timezone: "America/Argentina/Buenos_Aires" }),
      Model.meteoZone({ timezone: "GMT" }), Model.meteoZone({ timezone: "../etc" }), Model.meteoZone({ timezone: 3 }), Model.meteoZone(null)],
      ["Europe/Rome", "America/Argentina/Buenos_Aires", "", "", "", ""])

    forecast.meteo = { timezone: "Europe/Rome" }
    steps = [
      { want: 0, then: () => {
        check("with the automatic zone off, nothing is set", asked(), [])
        fakeShell.shellConfig = { timeZone: { automatic: true } }
      } },
      { want: 1, then: () => {
        check("turned on, the answer's zone is set at once", asked(), ["nova-time zone --automatic Europe/Rome"])
        forecast.meteo = { timezone: "Europe/Rome", current: {} }
      } },
      { want: 1, then: () => {
        check("the same zone again is not", asked().length, 1)
        forecast.meteo = { timezone: "Europe/Lisbon" }
      } },
      { want: 2, then: () => {
        check("a guessed place's new zone, said once, is not yet", asked().length, 1)
        forecast.meteo = { timezone: "Europe/Rome" }
      } },
      { want: 2, then: () => {
        check("nor one that answers from one town and then another", asked().length, 1)
        forecast.meteo = { timezone: "Europe/Lisbon" }
        forecast.meteo = { timezone: "Europe/Lisbon", current: {} }
      } },
      { want: 2, then: () => {
        check("two answers in a row that agree are", asked(), ["nova-time zone --automatic Europe/Rome", "nova-time zone --automatic Europe/Lisbon"])
        forecast.place = { name: "Tokyo", latitude: 35.68, longitude: 139.69 }
        forecast.meteo = { timezone: "Asia/Tokyo" }
      } },
      { want: 3, then: () => {
        check("a place set counts at once", asked().slice(2), ["nova-time zone --automatic Asia/Tokyo"])
        fakeShell.shellConfig = {}
        forecast.meteo = { timezone: "Asia/Seoul" }
      } },
      { want: 3, then: () => {
        check("and off again, none", asked().length, 3)
        console.log("DONE")
        Qt.quit()
      } }
    ]
    since = Date.now()
    next.start()
  }
}
