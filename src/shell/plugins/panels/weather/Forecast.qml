import QtQuick
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Services.UPower
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The weather the bar widget (BarWidget.qml) shows the glyph of and its
// panel (Panel.qml) the rest of: for the place set, else for the town
// wttr.in places the address in. The weather plugin's service: one for every
// screen's copy of the widget, asking only while a copy holds it.
//
// The place is weather.json, which nova-weather-location writes, watched so
// that an edit by hand counts. wttr.in gives the weather now, the place's
// area and the days ahead; Open-Meteo answers sooner, about coordinates
// (the place's, else its area's), and knows night from day. Both are asked
// every <minutes> (the widget's refreshMinutes, 15 by default), twice that on
// battery, and not while the lock is up or the screens are dark: after the
// unlock or a wake from sleep, at once if the last answers are that old by
// then (Commons/Rounds.qml). A round whose tries all failed (the network
// not back yet as the screen unlocks, a modem some thirty seconds behind) is
// done again once NetworkManager says the computer is online. The last
// answers stay on show until new ones come. The rules are in Model.js. Open-Meteo's answer names the place's
// time zone, which the computer's follows while Settings → Date & Time says
// so: a place set at once, a place guessed once two of wttr.in's guesses in
// a row agree.
BarWidgetService {
  id: forecast

  readonly property int minutes: Model.refreshMinutes(setting("refreshMinutes", 15))

  // ------------------------------------------------------------- the place

  property var place: Model.readPlace("")
  readonly property bool pinned: Model.hasCoordinates(place)
  readonly property string query: Model.wttrQuery(place)
  // The town wttr.in places the address in, asked while no place is set.
  property string town: ""

  // A new place is asked about at once, from scratch: its zone too, so the
  // old place's is not tried again for it.
  onQueryChanged: {
    if (waiting) asked = true
    voteDue = false
    zoneVoted = ""
    zoneAgreed = ""
    restart()
  }

  Commons.WatchedFile {
    id: placeFile
    path: forecast.wanted ? Commons.Color.stateHome + "/nova/settings/weather.json" : ""
    onLoaded: forecast.place = Model.readPlace(text())
    onLoadFailed: forecast.place = Model.readPlace("")
  }

  // The first read can come too early in the shell's start and miss the
  // file; a second, a moment later, changes nothing when the first was right.
  Timer {
    interval: 1500
    running: forecast.wanted
    onTriggered: placeFile.reload()
  }

  function reread() {
    placeFile.reload()
  }

  // ----------------------------------------------------------- the answers

  // The services' last answers, and what wttr.in's was asked about: its
  // area is the place's only while that is still the place asked about.
  property var wttr: null
  property var meteo: null
  property string wttrFrom: ""
  // The weather now's glyph, the widget's too: Open-Meteo's, and until it
  // comes, for a place without coordinates, wttr.in's first.
  property string glyph: ""

  readonly property var area: Model.areaOf(wttr)
  readonly property string country: Model.named(area ? area.country : null)
  readonly property string name: place.name || town || Model.named(area ? area.areaName : null)
  // With a place's coordinates, Open-Meteo's weather now; else wttr.in's,
  // and Open-Meteo's until wttr.in, the slower, answers.
  readonly property var meteoNow: Model.meteoNow(meteo)
  readonly property var now: (pinned && meteoNow) || Model.wttrNow(wttr) || meteoNow
  readonly property var days: Model.forecastDays(wttr, meteo, Qt.formatDate(new Date(), "yyyy-MM-dd"))

  // A null answer from wttr.in is kept, but for a place without coordinates
  // it is a miss, as one that is not JSON is. For such a place wttr.in's
  // first answer gives the glyph, and its area is what Open-Meteo is asked
  // about, now that it is known.
  function readWttr(reading) {
    wttr = reading
    wttrFrom = wttrFetch.asked
    if (!pinned && reading === null) {
      wttrFetch.missed()
      return
    }
    if (!pinned && !glyph) glyph = Model.nowGlyph(Model.wttrNow(reading), "")
    wttrFetch.took()
    if (pinned) return
    voteDue = true
    meteoFetch.ask()
  }

  // An answer about a place no longer asked about (the area of wttr.in's
  // guess before) is the weather still, but says nothing of the zone.
  function readMeteo(reading) {
    meteo = reading
    glyph = Model.nowGlyph(Model.meteoNow(reading), glyph)
    if (meteoFetch.asked === meteoFetch.url) countZone(Model.meteoZone(reading))
    meteoFetch.took()
  }

  // ------------------------------------------------------------ the asking

  // Each refresh gives both services their tries back, so that a round that
  // spent them (waking with the network still down) leaves the next its
  // own. With the place's coordinates Open-Meteo is asked at once, not after
  // wttr.in.
  function refresh() {
    rounds.ran()
    spent = false
    wttrFetch.tries = 0
    meteoFetch.tries = 0
    wttrFetch.ask()
    if (query === "") townFetch.ask()
    meteoFetch.ask()
  }

  // Retries left from before go, as the refresh asks anew.
  function restart() {
    wttrFetch.stop()
    meteoFetch.stop()
    Qt.callLater(refresh)
  }

  // wttr.in can be slow, above all about a place it has not been asked
  // about before. A place without coordinates waits for it.
  Fetch {
    id: wttrFetch
    url: Model.wttrUrl(forecast.query)
    seconds: 10
    awaited: !forecast.pinned
    onAnswered: reading => forecast.readWttr(reading)
  }

  // With the place's coordinates, Open-Meteo alone sets the glyph, so an
  // answer lost (waking before the network) is asked for again rather than
  // leave an old glyph until the next refresh; such a place waits for it.
  Fetch {
    id: meteoFetch
    url: Model.meteoUrl(Model.meteoPoint(forecast.place, forecast.wttrFrom === wttrFetch.url ? forecast.area : null))
    seconds: 5
    awaited: forecast.pinned
    onAnswered: reading => forecast.readMeteo(reading)
  }

  Fetch {
    id: townFetch
    url: Model.TOWN_URL
    seconds: 4
    json: false
    onAnswered: text => {
      const town = Model.detectedTown(text)
      if (town !== null) forecast.town = town
    }
  }

  // Whether the computer runs on its battery, as UPower says; a property of
  // its own so that a test can set it, as UPower cannot be faked.
  property bool onBattery: UPower.onBattery

  // On battery each round is two or three requests, each waking the Wi-Fi,
  // and the weather seldom turns in a quarter of an hour. Under the lock
  // nobody sees the bar. A property, for tests/qml/rounds-test.qml.
  property Commons.Rounds rounds: Commons.Rounds {
    period: forecast.minutes * (forecast.onBattery ? 2 : 1) * 60000
    wanted: forecast.wanted
    lock: typeof forecast.shell?.serviceFor === "function" ? forecast.shell.serviceFor("nova.lock") : null
    onDue: forecast.refresh()
  }

  // A round that asked a service its last time and had no answer: done
  // again as NetworkManager says the computer is online, rather than a round
  // on, a quarter of an hour or more, with the weather of before the sleep on
  // show. Under the lock, once it goes. A property, so that a test can say
  // the network instead (tests/qml/rounds-test.qml), and so the retries'
  // wait.
  property bool spent: false
  property var networking: Networking
  property int retryAfter: 2500

  Connections {
    target: forecast.networking
    function onConnectivityChanged() {
      if (!forecast.spent || !forecast.wanted || forecast.networking.connectivity !== NetworkConnectivity.Full) return
      if (forecast.rounds.away) forecast.rounds.missed()
      else forecast.refresh()
    }
  }

  // ------------------------------------------------------- its time zone

  // Open-Meteo answers in the time zone of the place it was asked about,
  // and names it. While Settings → Date & Time sets the time zone
  // automatically (shell.json's timeZone.automatic, off unless turned on),
  // a zone other than the one last passed on goes to nova time, which sets
  // it where it is not the computer's already, with no password asked.
  // Nothing more is asked of anyone: the place is the weather's already.
  //
  // A place set (with its coordinates) is the person's word: its zone counts
  // at once. A place guessed from the internet address is not: a VPN or a
  // network that answers from one town and then another would move the
  // clock back and forth every quarter of an hour. Each of wttr.in's guesses
  // has one vote, the zone of Open-Meteo's answer about its area, and a zone
  // counts once two votes in a row agree on it. The answer each refresh
  // asks for first, about the guess before, is the weather's alone: counted
  // too, it made every guess two votes that agree. Turned on, the zone of
  // the answer there is counts at once.
  readonly property bool zoneFollows: shell?.shellConfig?.timeZone?.automatic === true
  readonly property string meteoZone: Model.meteoZone(meteo)
  // A guess whose vote is still to come, the last vote, and the zone to
  // follow.
  property bool voteDue: false
  property string zoneVoted: ""
  property string zoneAgreed: ""
  property string zoneSent: ""

  // A vote for the zone agreed on passes it on again where the last try was
  // refused for now; a vote for another zone does not. A set place's every
  // answer is such a vote.
  function countZone(zone) {
    if (zone === "" && pinned) return
    if (!pinned) {
      if (!voteDue) return
      voteDue = false
      if (zone !== "" && zone === zoneVoted) zoneAgreed = zone
      zoneVoted = zone
    } else {
      zoneAgreed = zone
    }
    if (zone !== "" && zone === zoneAgreed) followZone()
  }
  onZoneAgreedChanged: followZone()
  onZoneFollowsChanged: {
    zoneSent = ""
    if (zoneFollows && meteoZone !== "") zoneAgreed = meteoZone
    followZone()
  }

  function followZone() {
    if (!zoneFollows || zoneAgreed === "" || zoneAgreed === zoneSent || zoneSetter.running) return
    zoneSent = zoneAgreed
    zoneSetter.command = ["nova-time", "zone", "--automatic", zoneAgreed]
    zoneSetter.running = true
  }

  // One at a time: a zone that came while one was being set goes next. One
  // refused for now (75: an administrator's session not the one in front,
  // or timedated not answering) is not taken as sent: the next vote for it
  // tries again, not this moment, which would be refused as fast. One that
  // failed otherwise (a zone this computer's tzdata lacks) stays sent: it
  // is not tried at every refresh, only once another zone has been agreed
  // on and then it again.
  Process {
    id: zoneSetter
    onExited: code => {
      if (code === 75) {
        forecast.zoneSent = ""
        return
      }
      forecast.followZone()
    }
  }

  // ------------------------------------------------------ a place being set

  // A place chosen waits, from choose() until the weather it waits on comes
  // or that service's tries are spent: Open-Meteo's for a place with
  // coordinates, else wttr.in's. <asked> once a fetch for it has started;
  // settled() as the wait ends.
  property bool waiting: false
  property bool asked: false

  signal settled()

  // Set at once, and kept by nova-weather-location.
  function choose(chosen) {
    waiting = true
    asked = false
    place = { name: chosen.name, latitude: chosen.latitude, longitude: chosen.longitude }
    keep(chosen.name, chosen.latitude, chosen.longitude)
  }

  // Back to the address's town.
  function forget() {
    keep("", null, null)
    town = ""
  }

  function abandon() {
    waiting = false
    asked = false
  }

  function settle() {
    if (!waiting || !asked) return
    abandon()
    settled()
  }

  function keep(name, latitude, longitude) {
    keeper.command = ["nova-weather-location"].concat(Model.keepArguments(name, latitude, longitude))
    keeper.running = true
  }

  // The file's watch picks the place up. One set again, the same as before,
  // changes no query, so it is asked about here too, or the wait would not
  // end; so too when keeping it failed, with nothing new in the file.
  Process {
    id: keeper
    onExited: code => {
      if (!forecast.waiting) return
      if (code === 0) placeFile.reload()
      if (forecast.asked) return
      forecast.asked = true
      forecast.restart()
    }
  }

  // One service, asked with curl, one request at a time: about <url> ("" is
  // nothing to ask), for <seconds> at most; asked about something else while
  // a request runs, it asks again as that one ends. An answer that is not
  // JSON (when <json>) is a miss, asked again 2.5 s on, three times at most;
  // an answer taken gives the tries back. A place waiting on the service
  // (<awaited>) is settled by an answer taken, or by the tries spent.
  component Fetch: Item {
    id: fetch

    property string url
    property int seconds
    property bool json: true
    property bool awaited: false
    property int tries: 0
    // What the request last made asked about.
    property string asked: ""
    // A request stopped runs on until its process ends, and no other can
    // start meanwhile: as it ends, it is no miss, and the fetch asks again
    // at once, about what is to be asked now.
    property bool stopped: false
    // Asked about something else while a request ran.
    property bool behind: false

    signal answered(var reading)

    function ask() {
      if (url === "") return
      if (call.running) {
        if (url !== asked) behind = true
        return
      }
      asked = url
      call.command = ["curl", "-fsS", "--max-time", String(seconds), url]
      call.running = true
    }

    function took() {
      tries = 0
      if (awaited) forecast.settle()
    }

    function missed() {
      if (tries < 3) {
        tries++
        again.restart()
        return
      }
      forecast.spent = true
      if (awaited) forecast.settle()
    }

    function stop() {
      tries = 0
      behind = false
      stopped = call.running
      call.running = false
      again.stop()
    }

    Process {
      id: call
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          if (fetch.stopped) {
            fetch.stopped = false
            Qt.callLater(() => fetch.ask())
            return
          }
          const reading = fetch.json ? Model.parsed(text) : text
          if (reading === undefined) fetch.missed()
          else fetch.answered(reading)
          if (!fetch.behind) return
          fetch.behind = false
          Qt.callLater(() => fetch.ask())
        }
      }
    }

    Timer {
      id: again
      interval: forecast.retryAfter
      onTriggered: fetch.ask()
    }
  }
}
