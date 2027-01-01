// stub: bin/curl weather-places
// stub: bin/nova-time refusing
// stub: bin/nova-weather-location record
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "lib"
import "plugins/panels/weather" as Weather
import "plugins/panels/weather/Model.js" as Model

// The weather's service: whom it asks, and about what. The place comes from
// this computer, Open-Meteo is asked once a round whoever looks, and not at
// all without a place or a network; weather of hours ago is not shown. The
// time zone follows a place set at once, and the internet address's once two
// rounds agree, and nobody is asked for that one unless it is to follow.
// curl, nova time and nova weather location are stubs that note their calls.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string rome: JSON.stringify({ name: "Rome", latitude: 41.9, longitude: 12.5, country: "IT", set: false })
  readonly property string lisbon: JSON.stringify({ name: "Lisbon", latitude: 38.7, longitude: -9.1, country: "IT", set: true })

  property QtObject fakeShell: QtObject {
    property var shellConfig: ({ timeZone: { automatic: false } })
  }

  QtObject {
    id: network
    property int connectivity: NetworkConnectivity.Full
  }

  property Weather.Forecast forecast: Weather.Forecast {
    shell: test.fakeShell
    networking: network
    retryAfter: 50
    locator: ["cat", test.home + "/place"]
    zoneAsker: ["sh", "-c", "echo zone-asked >>\"$HOME/stub-calls\"; cat \"$HOME/zone\""]
  }

  component Copy: QtObject {
    property bool opened: false
    function setting(name, fallback) { return fallback }
  }
  property Copy left: Copy {}
  property Copy right: Copy {}

  Waiter { id: waiter }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  FileView {
    id: noted
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function calls(name) {
    noted.reload()
    return String(noted.text() || "").split("\n").filter(line => line !== "" && line.startsWith(name))
  }

  // What the stubs answer from, written before what follows runs.
  Process {
    id: writer
    property var then: null
    onExited: then()
  }
  function write(file, text, then) {
    writer.then = then
    writer.command = ["sh", "-c", 'printf "%s\\n" "$2" >"$HOME/$1"', "sh", file, text]
    writer.running = true
  }

  function automatic(on) {
    fakeShell.shellConfig = { timeZone: { automatic: on } }
  }

  Component.onCompleted: Qt.callLater(() => write("place", rome, held))

  function held() {
    check("nothing is asked until a widget is there", [forecast.glyph, calls("")], ["", []])
    forecast.hold(left)
    forecast.hold(right)
    waiter.when(() => forecast.now !== null, "the weather comes", () => {
      check("asked once for both screens, about the time zone's city", calls(""), ["meteo Europe/Rome"])
      check("and shown", [forecast.place.name, forecast.now.temperature, forecast.glyph], ["Rome", 11, Model.glyph({ code: 3 })])
      forecast.look()
      waiter.stays(() => calls("meteo").length === 1, "opened a moment later, nothing more is asked", () => write("place", lisbon, chosen))
    })
  }

  function chosen() {
    forecast.choose({ name: "Lisbon", region: "Portugal", latitude: 38.7, longitude: -9.1 })
    check("another place chosen: its name at once, no old weather under it, and the bar's picture kept",
      [forecast.place.name, forecast.now, forecast.glyph !== ""], ["Lisbon", null, true])
    waiter.when(() => forecast.now !== null && calls("nova-weather-location").length === 1, "its weather comes, and it is kept", () => {
      check("asked about it, and kept by its name and coordinates", [calls("meteo"), calls("nova-weather-location")],
        [["meteo Europe/Rome", "meteo Europe/Lisbon"], ["nova-weather-location --set Lisbon 38.7,-9.1"]])
      check("the time zone is left alone, and nobody asked for it", [calls("nova-time"), calls("zone-asked")], [[], []])
      write("refusals", "1", () => write("refusal-status", "75", following))
    })
  }

  function following() {
    automatic(true)
    waiter.when(() => calls("nova-time").length === 1, "to follow: a place set passes its zone on at once", () => {
      check("  with nobody asked where the computer is", [calls("nova-time"), calls("zone-asked")], [["nova-time zone --automatic Europe/Lisbon"], []])
      waiter.when(() => forecast.zoneSent === "", "refused for now", () => {
        forecast.refresh()
        waiter.when(() => calls("nova-time").length === 2, "refused for now, it is passed on again a round later", () => {
          automatic(false)
          write("place", rome, () => write("zone", '{"time_zone":"Europe/Rome"}', guessed))
        })
      })
    })
  }

  function guessed() {
    forecast.choose(null)
    waiter.when(() => forecast.place.name === "Rome" && forecast.now !== null, "back to the time zone's city", () => {
      check("the place is forgotten", calls("nova-weather-location").slice(1), ["nova-weather-location --clear"])
      automatic(true)
      waiter.when(() => calls("nova-time").length === 3, "turned on with no place set: the address's zone, at once", () => {
        check("  asked for once", [calls("nova-time")[2], calls("zone-asked").length], ["nova-time zone --automatic Europe/Rome", 1])
        write("zone", '{"time_zone":"Asia/Tokyo"}', moved)
      })
    })
  }

  function moved() {
    forecast.refresh()
    waiter.when(() => forecast.zoneHeard === "Asia/Tokyo", "another zone heard of", () => {
      check("heard once, as from a VPN, it changes nothing", calls("nova-time").length, 3)
      forecast.refresh()
      waiter.when(() => calls("nova-time").length === 4, "heard twice running, it is passed on", () => {
        check("  the new one", calls("nova-time")[3], "nova-time zone --automatic Asia/Tokyo")
        automatic(false)
        waiter.stays(() => forecast.now !== null, "the weather stays all the while", offline)
      })
    })
  }

  function offline() {
    const before = calls("").length
    network.connectivity = NetworkConnectivity.None
    forecast.refresh()
    check("offline: the last weather stays", [forecast.spent, forecast.now !== null], [true, true])
    forecast.answeredAt = Date.now() - 4 * 3600000
    forecast.refresh()
    check("but not for hours", [forecast.now, forecast.glyph], [null, ""])
    waiter.stays(() => calls("").length === before, "and nothing is asked", () => write("place", "", () => {
      network.connectivity = NetworkConnectivity.Full
      waiter.when(() => forecast.now !== null, "back online, the weather comes back by itself", nowhere)
    }))
  }

  // A time zone that is no city (UTC), and no place set.
  function nowhere() {
    const before = calls("").length
    forecast.locate()
    waiter.when(() => forecast.place === null, "no place", () => {
      check("no place: a pin to set one by", forecast.glyph, Model.PIN)
      forecast.refresh()
      waiter.stays(() => calls("").length === before, "and nobody is asked where this computer is", () => {
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
