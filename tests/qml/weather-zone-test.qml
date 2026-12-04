// stub: bin/curl weather-places
// stub: bin/nova-time refusing
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/panels/weather" as Weather
import "plugins/panels/weather/Model.js" as Model

// The time zone set from the weather's place (Settings → Date & Time),
// through the weather's own refresh: the zone Open-Meteo answers in goes to
// nova time while shell.json's timeZone.automatic is on, once for each new
// zone, and never while it is off; for a place guessed from the internet
// address, once two of wttr.in's guesses in a row agree on it, and for a
// place set, at once. curl is a stub, so no request leaves the machine
// (wttr.in guesses the town the test names); nova time one that notes what
// it was asked.
ShellRoot {
  id: test

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({ timeZone: { automatic: false } })
  }
  property Weather.Forecast forecast: Weather.Forecast { shell: test.fakeShell }

  readonly property var zones: ({ Rome: "Europe/Rome", Lisbon: "Europe/Lisbon", Tokyo: "Asia/Tokyo" })

  Waiter { id: waiter }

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

  FileView {
    id: refusals
    path: Quickshell.env("HOME") + "/refusals"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: refusalStatus
    path: Quickshell.env("HOME") + "/refusal-status"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: wttrDelay
    path: Quickshell.env("HOME") + "/wttr-delay"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: meteoDelay
    path: Quickshell.env("HOME") + "/meteo-delay"
    blockWrites: true
    printErrors: false
  }

  FileView {
    id: townFile
    path: Quickshell.env("HOME") + "/wttr-town"
    blockWrites: true
    printErrors: false
  }

  // nova time fails its next call, with <status>: a line of the test's own
  // under each, as a FileView does not write the same text again.
  property int refusalsWritten: 0
  function refuseNext(status) {
    refusalsWritten++
    refusalStatus.setText(status + "\n# " + refusalsWritten + "\n")
    refusals.setText("1\n# " + refusalsWritten + "\n")
  }

  // What nova time was asked.
  function sets() {
    calls.reload()
    return calls.text().split("\n").filter(line => line.indexOf("nova-time") === 0)
  }

  // wttr.in's guesses as they come, and whether Open-Meteo has answered
  // since the last.
  property int guesses: 0
  property bool answeredSince: false
  Connections {
    target: test.forecast
    function onWttrChanged() {
      test.guesses++
      test.answeredSince = false
    }
    function onMeteoChanged() {
      test.answeredSince = true
    }
  }

  // A refresh, with wttr.in guessing <town>; <then> once its guess and
  // Open-Meteo's answer about it are in.
  function guess(town, then) {
    townFile.setText(town + "\n")
    const want = guesses + 1
    forecast.refresh()
    waiter.when(() => guesses >= want && answeredSince && forecast.meteoZone === zones[town],
      "a refresh guessing " + town + " ends", then)
  }

  // Refreshes guessing <towns> in turn, none of which sets a zone.
  function guessesSetNothing(towns, what, then) {
    if (towns.length === 0) {
      then()
      return
    }
    const count = sets().length
    guess(towns[0], () => waiter.stays(() => sets().length === count, what + ": " + towns[0],
      () => guessesSetNothing(towns.slice(1), what, then)))
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check("the zone of Open-Meteo's answer", [Model.meteoZone({ timezone: "Europe/Rome" }), Model.meteoZone({ timezone: "America/Argentina/Buenos_Aires" }),
      Model.meteoZone({ timezone: "GMT" }), Model.meteoZone({ timezone: "../etc" }), Model.meteoZone({ timezone: 3 }), Model.meteoZone(null)],
      ["Europe/Rome", "America/Argentina/Buenos_Aires", "", "", "", ""])

    guessesSetNothing(["Rome", "Rome"], "with the automatic zone off, nothing is set", turnOn)
  }

  function turnOn() {
    fakeShell.shellConfig = { timeZone: { automatic: true } }
    waiter.when(() => sets().length === 1, "turned on, a zone is set", () => {
      check("turned on, the zone of the answer there is set at once", sets(), ["nova-time zone --automatic Europe/Rome"])
      guessesSetNothing(["Rome"], "the same zone again is not set again", flip)
    })
  }

  // A VPN, or a network that answers from one town and then another, at
  // each refresh.
  function flip() {
    guessesSetNothing(["Lisbon", "Rome", "Lisbon", "Rome", "Lisbon", "Rome", "Lisbon"],
      "a guess that flips between two towns moves no zone", slowFlip)
  }

  // The same with Open-Meteo slower than wttr.in: the answer each refresh
  // asks for first, about the guess before, comes after the new guess.
  function slowFlip() {
    wttrDelay.setText("0.05\n")
    meteoDelay.setText("0.6\n")
    guessesSetNothing(["Rome", "Lisbon", "Rome", "Lisbon"], "with Open-Meteo slower than wttr.in too", () => {
      wttrDelay.setText("0.3\n")
      meteoDelay.setText("0\n")
      agree()
    })
  }

  function agree() {
    guess("Lisbon", () => waiter.when(() => sets().length === 2, "two guesses in a row that agree set their zone", () => {
      check("two guesses in a row that agree set their zone", sets().slice(1), ["nova-time zone --automatic Europe/Lisbon"])
      refused()
    }))
  }

  // nova time refuses once for now (75: an administrator's session not the
  // one in front): a vote for another zone does not try it again, the next
  // vote for it does.
  function refused() {
    refuseNext(75)
    guess("Rome", () => guess("Rome", () => waiter.when(() => sets().length === 3, "a zone agreed on is tried", () => {
      guessesSetNothing(["Lisbon"], "a vote for another zone does not try the refused one again", () => {
        guess("Rome", () => waiter.when(() => sets().length === 4, "the next vote for it tries it again", () => {
          check("a zone refused for now is tried again at the next vote for it", sets().slice(2),
            ["nova-time zone --automatic Europe/Rome", "nova-time zone --automatic Europe/Rome"])
          guessesSetNothing(["Rome"], "and once through, not again", failed)
        }))
      })
    })))
  }

  // nova time fails otherwise (1: a zone this computer's tzdata lacks): it
  // is not tried again at every refresh that agrees.
  function failed() {
    refuseNext(1)
    guess("Lisbon", () => guess("Lisbon", () => waiter.when(() => sets().length === 5, "a zone agreed on is tried", () => {
      guessesSetNothing(["Lisbon", "Lisbon"], "a zone that failed for good is not tried at every refresh", pin)
    })))
  }

  // A place set: every answer about it is a vote for its zone, refused or
  // not; a place given up leaves its zone behind.
  function pin() {
    refuseNext(75)
    townFile.setText("Rome\n")
    forecast.place = { name: "Tokyo", latitude: 35.68, longitude: 139.69 }
    // Its try over (refused, so none sent), the next answer.
    waiter.when(() => sets().length === 6 && forecast.zoneSent === "", "a place set sets its zone", () => {
      forecast.refresh()
      waiter.when(() => sets().length === 7, "and its next answer, the try refused, again", () => {
        check("a place set counts at once, and at each answer while refused", sets().slice(5),
          ["nova-time zone --automatic Asia/Tokyo", "nova-time zone --automatic Asia/Tokyo"])
        giveUp()
      })
    })
  }

  function giveUp() {
    refuseNext(75)
    forecast.place = { name: "Lisbon", latitude: 38.7, longitude: -9.1 }
    waiter.when(() => sets().length === 8, "another place set sets its zone, refused", () => {
      const want = guesses + 1
      forecast.place = Model.readPlace("")
      // Its zone forgotten: a single vote for it later is one vote, not
      // the second of two.
      check("a place given up forgets the zone agreed for it", forecast.zoneAgreed, "")
      waiter.when(() => !forecast.pinned && guesses >= want && answeredSince && forecast.meteoZone === "Europe/Rome",
        "the place given up, a guess", () => {
          // Guesses that agree set their own zone; Lisbon's, refused, is
          // not tried again.
          waiter.stays(() => sets().slice(8).indexOf("nova-time zone --automatic Europe/Lisbon") < 0,
            "a place given up is not tried again at the guesses' votes", () => turnOff(sets().length))
        })
    })
  }

  function turnOff(count) {
    fakeShell.shellConfig = {}
    forecast.place = { name: "Lisbon", latitude: 38.7, longitude: -9.1 }
    waiter.when(() => forecast.meteoZone === "Europe/Lisbon", "Open-Meteo answers about the new place", () => {
      waiter.stays(() => sets().length === count, "and off again, none is set", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
