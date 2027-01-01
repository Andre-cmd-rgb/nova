import QtQuick
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.UPower
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The weather the bar's widget shows and its panel tells the rest of: one
// service for every screen's copy, asking only while a copy holds it, no
// screen is locked and there is a network.
//
// What leaves the computer: the coordinates of the place, to Open-Meteo,
// every <minutes> (twice that on battery). The place is the one set, else the
// time zone's city, which the computer knows by itself. Only when the time
// zone is to follow the computer and no place is set is anyone asked where it
// is: KDE's geoip.kde.org, for the time zone of the internet address.
BarWidgetService {
  id: forecast

  readonly property int minutes: Math.max(5, parseInt(setting("refreshMinutes", 15), 10) || 15)

  // ------------------------------------------------------------- the place

  // { name, latitude, longitude, country, set }, or null for none.
  property var place: null
  // The place has been looked for, and none is none.
  property bool located: false
  // A property for the tests, which have no such command.
  property var locator: ["nova-nightlight-place"]
  readonly property string url: Model.weatherUrl(place)

  function locate() {
    if (wanted && !finder.running) finder.running = true
  }

  // As the panel opens: what is a few minutes old will do.
  function look() {
    locate()
    if (Date.now() - answeredAt > 5 * 60000) refresh()
  }

  onWantedChanged: locate()

  Process {
    id: finder
    command: forecast.locator
    stdout: StdioCollector {
      onStreamFinished: {
        const found = Model.readPlace(text)
        if (JSON.stringify(found) !== JSON.stringify(forecast.place)) forecast.place = found
        forecast.located = true
      }
    }
  }

  Commons.WatchedFile {
    path: forecast.wanted ? Commons.Color.stateHome + "/nova/settings/weather.json" : ""
    onLoaded: forecast.locate()
    onLoadFailed: forecast.locate()
  }

  // A new time zone may be a new city.
  Connections {
    target: Commons.Wake
    function onWoke() { forecast.locate() }
  }

  // Set here at once, and kept for the next time; null goes back to the time
  // zone's city.
  function choose(chosen) {
    if (chosen) place = Object.assign({ country: place ? place.country : "" }, chosen, { set: true })
    keeper.command = chosen ? ["nova-weather-location", "--set", chosen.name, chosen.latitude + "," + chosen.longitude] : ["nova-weather-location", "--clear"]
    keeper.running = true
  }

  Process {
    id: keeper
    onExited: forecast.locate()
  }

  // ------------------------------------------------------------ the weather

  // The last answer, and the address it came from.
  property var answer: null
  property string answered: ""
  property double answeredAt: 0

  readonly property bool fresh: answer !== null && answered === url
  readonly property var now: fresh ? Model.now(answer) : null
  readonly property var days: fresh ? Model.daysAhead(answer, Qt.formatDate(new Date(), "yyyy-MM-dd")) : []
  // The last weather's, until the next place's comes; with no place to ask
  // about, a pin that opens the panel to set one.
  readonly property string glyph: located && !place ? Model.PIN : Model.glyph(Model.now(answer))

  // The tries of a round are spent, or there was no network to try.
  property bool spent: false
  property int tries: 0
  property int retryAfter: 2500
  property var networking: Networking
  readonly property bool offline: networking.connectivity === NetworkConnectivity.None

  function refresh() {
    rounds.ran()
    spent = false
    tries = 0
    ask()
    askZone()
  }

  onUrlChanged: if (url !== "") Qt.callLater(refresh)

  function ask() {
    again.stop()
    if (url === "") return
    if (offline) {
      missed()
      return
    }
    if (call.running) return
    call.about = url
    call.command = ["curl", "-fsS", "--max-time", "5", url]
    call.running = true
  }

  function take(text) {
    const reading = Model.parsed(text)
    if (call.about !== url) return
    if (!Model.now(reading)) {
      missed()
    } else {
      answer = reading
      answered = url
      answeredAt = Date.now()
      if (place.set) followZone(Model.zone(reading.timezone), true)
    }
  }

  // Weather of hours ago is none: better no picture than a wrong one.
  function missed() {
    if (!offline && ++tries < 4) {
      again.restart()
      return
    }
    spent = true
    if (Date.now() - answeredAt > 3 * 3600000) answer = null
  }

  Process {
    id: call
    property string about: ""
    stdout: StdioCollector { onStreamFinished: forecast.take(text) }
    // Another place was chosen meanwhile.
    onRunningChanged: if (!running && about !== forecast.url) forecast.ask()
  }

  Timer {
    id: again
    interval: forecast.retryAfter
    onTriggered: forecast.ask()
  }

  // Back online, a round that failed is done again at once, or as the lock
  // goes.
  Connections {
    target: forecast.networking
    function onConnectivityChanged() {
      if (!forecast.spent || !forecast.wanted || forecast.networking.connectivity !== NetworkConnectivity.Full) return
      if (forecast.rounds.away) forecast.rounds.missed()
      else forecast.refresh()
    }
  }

  property bool onBattery: UPower.onBattery

  property Commons.Rounds rounds: Commons.Rounds {
    period: forecast.minutes * (forecast.onBattery ? 2 : 1) * 60000
    wanted: forecast.wanted
    lock: typeof forecast.shell?.serviceFor === "function" ? forecast.shell.serviceFor("nova.lock") : null
    onDue: forecast.refresh()
  }

  // ------------------------------------------------------- the time zone

  // Settings → Date & time can have the computer's time zone follow where it
  // is: the place set, whose zone counts at once, else the internet
  // address's. That one is a guess which a VPN moves, so it counts once two
  // rounds in a row agree, or at once as the setting is turned on.
  readonly property bool zoneFollows: shell?.shellConfig?.timeZone?.automatic === true
  property string zoneHeard: ""
  property string zoneSent: ""
  property bool zoneNow: false

  onZoneFollowsChanged: {
    zoneHeard = ""
    zoneSent = ""
    zoneNow = answer !== null
    if (zoneFollows && rounds.going) refresh()
  }

  function askZone() {
    if (!zoneFollows || !located || place?.set || offline || zoneCall.running) return
    zoneCall.running = true
  }

  function followZone(zone, sure) {
    const agreed = sure || zoneNow || zone === zoneHeard
    zoneHeard = zone
    if (!zoneFollows || !agreed || zone === "" || zone === zoneSent || zoneSetter.running) return
    zoneNow = false
    zoneSent = zone
    zoneSetter.command = ["nova-time", "zone", "--automatic", zone]
    zoneSetter.running = true
  }

  property var zoneAsker: ["curl", "-fsS", "--max-time", "5", "https://geoip.kde.org/v1/timezone"]

  Process {
    id: zoneCall
    command: forecast.zoneAsker
    stdout: StdioCollector { onStreamFinished: if (!forecast.place?.set) forecast.followZone(Model.zone(Model.parsed(text)?.time_zone), false) }
  }

  // 75 is "not now": tried again at the next round.
  Process {
    id: zoneSetter
    onExited: code => { if (code === 75) forecast.zoneSent = "" }
  }
}
