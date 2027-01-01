// platform: wayland
// stub: bin/hyprctl hyprctl
// stub: bin/curl record
// stub: bin/nova-battery-info record
// stub: bin/nova-battery-limit nova-battery-limit
// stub: bin/nova-power-profile power-modes
// stub: bin/nova-display-text-size refusing
// stub: bin/nova-hyprland-monitor-scaling record
// stub: bin/nova-audio-sink-availability record
// warns: HYPRLAND_INSTANCE_SIGNATURE is unset
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons as Commons
import "lib"
import "plugins/panels/audio" as Audio
import "plugins/panels/clock" as Clock
import "plugins/panels/monitor" as Monitor
import "plugins/panels/power" as Power
import "plugins/panels/weather" as Weather
import "plugins/panels/weather/Model.js" as Forecasts
import "plugins/services/media" as Media

// The bar's quick menus with something to show: sound, battery, displays,
// clock, weather and music, the real ones on a fake bar with made-up devices.
// Each is opened and driven by its keys. Then, with text at its usual size
// and at twice it, in a dark theme and a light one, no words in it lie over
// others, leave the card, are cut short without an ellipsis or stand off the
// line of those beside them, and its picture goes to /tmp/nova-shots/panels.
// So do the menus with nothing there: no sound card, one display with no light
// to set, no weather, no place.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string shots: "/tmp/nova-shots/panels"

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Waiter { id: waiter; seconds: 5 }

  FileView {
    id: noted
    path: test.home + "/stub-calls"
    blockAllReads: true
    printErrors: false
  }
  function calls(name) {
    noted.reload()
    return String(noted.text() || "").split("\n").filter(line => line.startsWith(name))
  }

  // --------------------------------------------------------------- the bar

  property QtObject bar: QtObject {
    readonly property int thickness: 30
    readonly property string fontFamily: "monospace"
    readonly property color foreground: Commons.Color.foreground
    readonly property color background: Commons.Color.background
    readonly property color textColour: Commons.Color.foreground
    readonly property color urgent: "red"
    readonly property bool textFades: false
    readonly property bool peek: false
    readonly property bool tucked: false
    property var popup: null
    property var buttons: []
    property var summoned: []
    property QtObject tip: QtObject {
      function ask(button, text) {}
      function withdraw(button) {}
    }
    property QtObject shell: QtObject {
      function serviceFor(id) { return test.services[id] || null }
      function summon(id, argument) { test.bar.summoned = test.bar.summoned.concat([argument]) }
      function updateEntryInline(id, entry) {}
    }
    function listButton(button, on) {}
    function copiesOf(id) { return [] }
    function claimPopup(key, open) { popup = open ? key : null }
    function inWindow(item, window) { return false }
    function nextPanel(owner, step) { return false }
    function run(command) {}
  }

  readonly property var services: ({ "nova.keys": keysService, "nova.weather": weatherService, "nova.calendar": calendarService, "nova.media": mediaService })

  // -------------------------------------------------- what the menus show

  component Node: QtObject {
    property string name
    property string description
    property string nickname: ""
    property string type: ""
    property bool isSink: false
    property bool isStream: false
    property bool ready: true
    property var properties: ({})
    property real volume: 0.5
    readonly property QtObject audio: QtObject {
      property real volume: 0.5
      property bool muted: false
    }
    Component.onCompleted: audio.volume = volume
  }

  Node { id: speakers; name: "alsa_output.pci"; description: "Family 17h/19h HD Audio Controller Analog Stereo"; nickname: "Speakers"; isSink: true; volume: 0.45 }
  Node { id: headset; name: "bluez_output.1"; description: "A headset with a name far too long for one line of the menu"; isSink: true }
  Node { id: microphone; name: "alsa_input.pci"; description: "Digital Microphone"; volume: 0.8 }
  Node { id: webcam; name: "alsa_input.usb-webcam"; description: "C920 Webcam" }
  Node { id: firefox; name: "Firefox"; isSink: true; isStream: true; volume: 1; properties: ({ "application.name": "Firefox" }) }
  Node { id: spotify; name: "spotify"; isSink: true; isStream: true; volume: 0.3; properties: ({ "application.name": "spotify" }) }

  QtObject {
    id: lamp
    property bool reachable: true
    property int level: 60
    property int reads: 0
    function read() { reads++ }
    function set(percent) { level = percent }
  }

  property QtObject keysService: QtObject {
    readonly property var volumeSink: null
    property var steps: []
    property var turns: []
    function stepVolume(delta) { turns = turns.concat([delta]) }
    function light(name) { return name === "eDP-1" ? lamp : null }
    function target() { return "eDP-1" }
    function stepBrightness(key) { steps = steps.concat([key]) }
  }

  readonly property string displays: JSON.stringify([
    { name: "eDP-1", focused: true, width: 1920, height: 1200, scale: 1.25 },
    { name: "DP-3", model: "DELL U2723QE", focused: false, width: 3840, height: 2160, scale: 1.5 }])

  QtObject {
    id: battery
    property bool isPresent: true
    property int state: UPowerDeviceState.Discharging
    property real percentage: 0.62
    property real changeRate: 8.4
    property real timeToEmpty: 14000
    property real timeToFull: 0
  }

  property QtObject weatherService: QtObject {
    property var report: ({
      current: { temperature_2m: -11.6, apparent_temperature: -19.4, relative_humidity_2m: 100, wind_speed_10m: 114, weather_code: 56, is_day: 0 },
      daily: { time: ["2026-11-14", "2026-11-16", "2026-11-17", "2026-11-18"], temperature_2m_max: [1, -10.5, 9, 24], temperature_2m_min: [1, -16, 4, 14.5], weather_code: [0, 3, 95, 0] } })
    property var place: ({ name: "Llanfairpwllgwyngyllgogerychwyrndrobwll", latitude: 53.2, longitude: -4.2, country: "GB", set: true })
    property var now: Forecasts.now(report)
    property var days: Forecasts.daysAhead(report, "2026-11-14")
    property string glyph: Forecasts.glyph(now)
    property bool located: true
    property bool offline: false
    property bool spent: false
    property var chosen: undefined
    function hold(holder) {}
    function release(holder) {}
    function look() {}
    function refresh() {}
    function choose(place) { chosen = place }
  }

  property QtObject calendarService: QtObject {
    property var opened: 0
    readonly property var store: ({ list: [{}, {}] })
    readonly property var items: []
    function dayStart(key, after) { return new Date(key + "T00:00:00").getTime() + (after || 0) * 86400000 }
    function busyDays(from, to) { const busy = {}; for (let at = from; at < to; at += 3 * 86400000) busy[Qt.formatDate(new Date(at), "yyyy-MM-dd")] = true; return busy }
    function agenda(day) {
      return [
        { uid: "1", start: day, end: day + 86400000, item: { kind: "event", title: "Somebody's birthday", allDay: true, calendar: "a", location: "" } },
        { uid: "2", start: day + 36000000, end: day + 39600000, item: { kind: "event", title: "A meeting about the next meeting, and the one after it", allDay: false, calendar: "b", location: "Room 4" } },
        { uid: "3", start: day, end: day, item: { kind: "task", title: "Water the plants", dueTime: "", done: false, calendar: "a", location: "" } }]
    }
    function clock(time) { return Qt.formatTime(new Date(time), "HH:mm") }
    function colorOf(id) { return id === "a" ? "#e06c75" : "#61afef" }
    function toggleTask(uid, calendar) {}
    function show(day) { opened = day }
  }

  property QtObject mediaService: QtObject {
    readonly property var first: ({
      trackTitle: "A title much longer than the line there is for it on the card", trackArtist: "An artist", trackAlbum: "An album", trackArtUrl: "",
      isPlaying: true, identity: "Spotify", dbusName: "org.mpris.MediaPlayer2.one", canGoNext: true, canGoPrevious: false, canPlay: true, canPause: true })
    readonly property var second: ({
      trackTitle: "Another track", trackArtist: "", trackAlbum: "", trackArtUrl: "",
      isPlaying: false, identity: "Mozilla Firefox", dbusName: "org.mpris.MediaPlayer2.two", canPlay: true })
    property var activePlayer: first
    readonly property var listed: [first, second]
    property var pressed: []
    function press(action, quiet, key) { pressed = pressed.concat([action]) }
    function choose(player) { activePlayer = player }
  }

  // --------------------------------------------------------------- the menus

  property Item stage: Item {}

  Component { id: audio; Audio.Panel { bar: test.bar; sink: speakers; source: microphone; nodes: [speakers, headset, microphone, webcam, firefox, spotify]; players: [] } }
  // No UPower here, so a charger is in, one too weak: the battery drains.
  Component { id: power; Power.Panel { bar: test.bar; device: battery; level: 0.62; Component.onCompleted: Commons.Charge.device = ({ isPresent: true, state: battery.state, percentage: 0.62, energy: 28 }) } }
  Component { id: monitor; Monitor.Panel { bar: test.bar } }
  Component { id: clock; Clock.BarWidget { bar: test.bar } }
  Component { id: weather; Weather.BarWidget { bar: test.bar } }
  Component { id: media; Media.BarWidget { bar: test.bar } }

  readonly property var menus: [
    { name: "sound", made: audio, ready: panel => panel.outputs.length === 2, drive: driveSound },
    { name: "battery", made: power, ready: panel => panel.modes.length === 3 && panel.limit !== null, drive: driveBattery,
      before: panel => { panel.facts = { state: "discharging", time: "3h 52m", rate: "8.4 W", size: "46.2 Wh", cycles: "212" } } },
    { name: "displays", made: monitor, ready: panel => panel.scales.length > 1, drive: driveDisplays, before: panel => panel.take(displays) },
    { name: "clock", made: clock, drive: driveClock, large: driveLargeClock },
    { name: "weather", made: weather, drive: driveWeather },
    { name: "weather-place", made: weather, before: panel => {
      panel.edit()
      panel.answer(springfields)
    }, drive: drivePlace },
    { name: "music", made: media, drive: driveMusic },
    { name: "sound-none", made: audio, ready: panel => panel.streams.length === 0, before: panel => { panel.nodes = []; panel.sink = null; panel.source = null }, drive: driveSilence },
    { name: "displays-one", made: monitor, ready: panel => panel.scales.length > 1, before: panel => {
      panel.take(JSON.stringify([{ name: "HDMI-A-1", model: "DELL U2723QE", focused: true, width: 3840, height: 2160, scale: 1 }]))
    }, drive: driveOneDisplay },
    { name: "weather-offline", made: weather, before: () => forecastGone(true), after: () => forecastGone(false), drive: driveNoWeather }
  ]

  function forecastGone(gone) {
    weatherService.offline = gone
    weatherService.now = gone ? null : Forecasts.now(weatherService.report)
    weatherService.days = gone ? [] : Forecasts.daysAhead(weatherService.report, "2026-11-14")
    weatherService.glyph = gone ? "" : Forecasts.glyph(weatherService.now)
  }

  readonly property string palette: Quickshell.env("TEST_PLUGINS") + "/../../themes/catppuccin-latte/colors.toml"
  FileView { id: light; path: test.palette; blockLoading: true }

  // How the menus are looked at, one round after another.
  readonly property var rounds: [
    { name: "", file: "", size: "12" },
    { name: " at 200%", file: "-200", size: "24" },
    { name: " in a light theme", file: "-light", size: "12", light: true },
    { name: " at 200% in a light theme", file: "-light-200", size: "24", light: true }
  ]

  // <host>'s PanelSurface, which a panel keeps among its data, and its card.
  function surfaceOf(host) {
    return Array.from(host.data).find(child => child.keys !== undefined && child.host !== undefined)
  }
  function cardIn(surface) {
    return Array.from(surface.contentItem.children).find(child => child.contentShown !== undefined)
  }

  // ------------------------------------------------------------- the keys

  function driveSound(panel, keys) {
    keys.stepped(1, 0)
    check("sound: the first key only shows the cursor, on the output", [speakers.audio.volume, panel.here().kind], [0.45, "output"])
    keys.stepped(1, 0)
    check("sound: right turns the output up", Math.round(speakers.audio.volume * 100), 50)
    keys.activated(Qt.Key_Return)
    check("sound: Return mutes it", speakers.audio.muted, true)
    keys.struck("m")
    check("sound: and m brings it back", speakers.audio.muted, false)
    keys.stepped(0, 1)
    keys.stepped(0, 1)
    check("sound: down goes to the outputs, the one in use first", panel.here().device === headset, true)
    for (let i = 0; i < 5; i++) keys.stepped(0, 1)
    keys.stepped(-1, 0)
    check("sound: and on to the apps, each at a volume of its own", [Math.round(spotify.audio.volume * 100), firefox.audio.volume], [25, 1])
    for (let i = 0; i < 20; i++) keys.stepped(0, -1)
    keys.activated(Qt.Key_Return)
    check("sound: the switch at the top mutes everything", [speakers.audio.muted, microphone.audio.muted], [true, true])
    keys.activated(Qt.Key_Return)
    check("sound: and brings it all back", [speakers.audio.muted, microphone.audio.muted], [false, false])
    microphone.audio.muted = true
    keys.activated(Qt.Key_Return)
    keys.activated(Qt.Key_Return)
    check("sound: but not a microphone that was muted before", [speakers.audio.muted, microphone.audio.muted], [false, true])
    microphone.audio.muted = false
    speakers.audio.muted = true
    check("sound: the switch is off once the output is muted, whatever the microphone", panel.audible, false)
    keys.activated(Qt.Key_Return)
    check("sound: and one press brings the sound back, the microphone as it was", [speakers.audio.muted, microphone.audio.muted], [false, false])
    panel.wheeled(120)
    panel.wheeled(-60)
    panel.wheeled(-60)
    check("sound: the wheel on the bar is the volume keys", keysService.turns, [5, -5])
  }

  function driveBattery(panel, keys) {
    const facts = panel.facts
    panel.facts = {}
    check("battery: no time of Nova's own yet, and none of UPower's in its place", panel.figures, [["Time left", "Not known yet"]])
    panel.facts = facts
    check("battery: what it is doing, and its figures", [panel.flow, panel.figures.map(pair => pair[0])], ["spending", ["Time left", "Using", "Battery size", "Charge cycles"]])
    const limit = under(cardIn(surfaceOf(panel)), item => item.pressable === false && item.checked !== undefined)
    check("battery: the charge limit is a switch, off", [limit.visible, limit.checked], [true, false])
    check("battery: the modes are side by side", under(cardIn(surfaceOf(panel)), item => item.across > 0).across, panel.modes.length)
    keys.stepped(0, 0)
    keys.stepped(1, 0)
    keys.activated(Qt.Key_Return)
    check("battery: right and Return choose the next mode", Commons.PowerModes.active, "performance")
    keys.stepped(0, 1)
    keys.activated(Qt.Key_Return)
    waiter.when(() => calls("nova-battery-limit").includes("nova-battery-limit 80"), "battery: Return on the limit stops charging at 80%", () => {
      check("battery: Return on the limit stops charging at 80%", true, true)
      shoot()
    })
    return true
  }

  function driveDisplays(panel, keys) {
    const grid = under(cardIn(surfaceOf(panel)), item => item.across > 1)
    const last = Array.from(grid.children).filter(button => button.lit !== undefined).pop()
    check("displays: the scales fill their row", last.x + last.width, grid.width)
    check("displays: written as in Settings", grid.choices.slice(0, 2).map(choice => choice.text), ["100%", "125%"])
    keys.stepped(0, 0)
    keys.stepped(-1, 0)
    check("displays: left turns the brightness down", lamp.level, 55)
    panel.light = { level: 20, reachable: true, set: () => check("displays: a level from a terminal is the focused display's", false, true) }
    panel.brightnessIpc("55")
    check("displays: a level from a terminal is the focused display's", [panel.light === lamp, lamp.level], [true, 55])
    const size = text => Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": text })
    panel.setSize(3)
    size("16")
    check("displays: the size of text is the one Settings chose since", panel.size, 16)
    size("12")
    keys.stepped(0, 1)
    keys.stepped(0, 1)
    keys.stepped(1, 0)
    keys.activated(Qt.Key_Return)
    panel.wheeled(-120)
    check("displays: the wheel on the bar is the brightness key", keysService.steps, ["down"])
    waiter.when(() => calls("nova-hyprland-monitor-scaling").length === 1, "displays: a scale chosen", () => {
      check("displays: right and Return choose the next scale", calls("nova-hyprland-monitor-scaling"), ["nova-hyprland-monitor-scaling 1.5"])
      keys.stepped(0, 1)
      keys.stepped(0, 1)
      waiter.when(() => { keys.activated(Qt.Key_Return); return calls("hyprctl eval").length > 0 }, "displays: Return turns the other one off", () => {
        check("displays: Return turns the other one off", calls("hyprctl eval")[0].includes('"DP-3", false'), true)
        const reads = lamp.reads
        lamp.level = -1
        waiter.when(() => lamp.reads > reads, "displays: a monitor that lost a change is asked where it is", () => {
          check("displays: a monitor that lost a change is asked where it is", true, true)
          lamp.level = 55
          refuse.running = true
        })
      })
    })
    return true
  }

  function driveClock(panel, keys) {
    const today = keys.chosen
    keys.stepped(1, 0)
    keys.stepped(0, 1)
    check("clock: the arrows move a day and a week", (keys.dayStart(keys.chosen) - keys.dayStart(today)) / 86400000 > 7.9, true)
    keys.struck("t")
    check("clock: t comes back to today", keys.chosen, today)
  }

  // No room on the disk, say: nova-display-text-size fails.
  Process {
    id: refuse
    command: ["sh", "-c", 'echo 1 >"$HOME/refusals"']
    onExited: {
      panel.setSize(6)
      check("displays: a size asked for shows at once", panel.size, 20)
      waiter.when(() => panel.size === 12, "displays: and one that could not be set does not stay", () => {
        check("displays: and one that could not be set does not stay", true, true)
        shoot()
      })
    }
  }

  // Taller than the screen, at twice the text: the month's last day, under the
  // card's edge at first, comes into view as the keys choose it.
  function driveLargeClock(panel, keys) {
    const card = cardIn(surfaceOf(panel))
    keys.choose(Qt.formatDate(new Date(keys.day.getFullYear(), keys.day.getMonth() + 1, -1), "yyyy-MM-dd"))
    keys.stepped(1, 0)
    const inView = () => {
      const cell = under(card, item => item.key === keys.chosen && item.modelData !== undefined)
      const top = cell ? cell.mapToItem(card, 0, 0).y : -1
      return top > 0 && top + cell.height <= card.height - Commons.Style.spacing.popupPadding
    }
    waiter.when(inView, "clock at 200%: the day chosen by the keys comes into view", () => {
      check("clock at 200%: the day chosen by the keys comes into view", true, true)
      shoot()
    })
    return true
  }

  function under(item, fits) {
    for (const child of Array.from(item.children)) {
      const found = fits(child) ? child : under(child, fits)
      if (found) return found
    }
    return null
  }

  function driveWeather(panel, keys) {
    keys.stepped(0, 0)
    keys.activated(Qt.Key_Return)
    check("weather: Return asks for another place", panel.editing, true)
    panel.leave()
    check("weather: and leaving it keeps the one there is", [panel.editing, weatherService.chosen], [false, undefined])
  }

  readonly property string springfields: JSON.stringify({ results: [
    { name: "Springfield", admin1: "Illinois", country: "United States", latitude: 39.8, longitude: -89.6 },
    { name: "Springfield", admin1: "Massachusetts", country: "United States", latitude: 42.1, longitude: -72.6 }] })

  // Each search's answer is given by hand; curl's own is none.
  function drivePlace(panel) {
    const field = under(cardIn(surfaceOf(panel)), item => item.placeholderText === "Your town")
    const kept = () => [weatherService.chosen, panel.editing]
    field.text = "Rome"
    panel.entered()
    check("weather: Return before a town is found keeps the place there is", kept(), [undefined, true])
    waiter.when(() => panel.unanswered, "weather: a search with no answer says so", () => {
      check("weather: a search with no answer says so", under(cardIn(surfaceOf(panel)), item => item.visible && /does not answer/.test(item.text)) !== null, true)
      panel.entered()
      check("weather: and Return asks again", kept(), [undefined, true])
      waiter.when(() => panel.unanswered, "weather: asked again", () => {
        panel.answer(springfields)
        panel.searched = "Spring"
        panel.entered()
        check("weather: nor does Return take a town found for other words", kept(), [undefined, true])
        waiter.when(() => panel.unanswered, "weather: the towns of the new words are asked for", () => {
          field.text = "Springfield"
          panel.answer(springfields)
          panel.searched = "Springfield"
          panel.entered()
          check("weather: Return in the field takes the first town found", [weatherService.chosen.latitude, panel.editing], [39.8, false])
          panel.edit()
          panel.answer(springfields)
          shoot()
        })
      })
    })
    return true
  }

  function driveMusic(panel, keys) {
    keys.stepped(0, 0)
    keys.activated(Qt.Key_Space)
    keys.stepped(1, 0)
    check("music: Space pauses, and right skips", mediaService.pressed, ["playPause", "next"])
    mediaService.pressed = []
    panel.wheeled(-120)
    panel.wheeled(-120)
    check("music: a notch of the wheel over the title skips a track", mediaService.pressed, ["next", "next"])
    mediaService.pressed = []
    for (let i = 0; i < 40; i++) panel.wheeled(30)
    check("music: and a touchpad's whole swipe skips one", mediaService.pressed, ["previous"])
    keys.stepped(0, 1)
    keys.stepped(0, 1)
    keys.activated(Qt.Key_Return)
    check("music: Return on another player takes it", mediaService.activePlayer.identity, "Mozilla Firefox")
    mediaService.activePlayer = null
    check("music: the menu stays where it is as the player goes", [panel.visible, panel.implicitWidth > 0], [true, true])
    mediaService.activePlayer = mediaService.first
  }

  function driveSilence(panel, keys) {
    for (let i = 0; i < 3; i++) keys.stepped(0, 1)
    keys.stepped(1, 0)
    keys.activated(Qt.Key_Return)
    keys.struck("m")
    check("sound: with no sound card the keys have nothing to do", [panel.here().kind, panel.audible], ["", false])
  }

  function driveOneDisplay(panel, keys) {
    check("displays: one alone has no switch, and no brightness where there is no light", [panel.dimmable, panel.outputs.length], [false, 1])
  }

  function driveNoWeather(panel, keys) {
    check("weather: with none, it is on the bar while its menu is open", panel.visible, true)
  }

  // ------------------------------------------------------------- the looks

  function textsUnder(item, found) {
    for (const child of Array.from(item.children)) {
      if (!child.visible || child.opacity === 0) continue
      if (child.truncated !== undefined && String(child.text).trim() !== "") found.push(child)
      textsUnder(child, found)
    }
    return found
  }

  // Where the words themselves are on <card>.
  function inkOf(text, card) {
    const at = text.mapToItem(card, 0, 0)
    const wide = Math.min(text.contentWidth, text.width), high = text.contentHeight
    const left = text.horizontalAlignment === Text.AlignRight ? text.width - wide : text.horizontalAlignment === Text.AlignHCenter ? (text.width - wide) / 2 : 0
    return { x: at.x + left, y: at.y + (text.height - high) / 2, width: wide, height: high, text: text, foot: at.y + text.baselineOffset }
  }

  function looksRight(name, card) {
    const inks = textsUnder(card, []).map(text => inkOf(text, card))
    const said = ink => JSON.stringify(String(ink.text.text).slice(0, 24))
    const wrong = []
    for (const ink of inks) {
      if (ink.x < 0 || ink.x + ink.width > card.width) wrong.push(said(ink) + " leaves the card")
      if (!ink.text.truncated && ink.text.contentWidth > ink.text.width + 1) wrong.push(said(ink) + " is cut short")
      if (ink.text.truncated && ink.text.contentWidth < ink.text.font.pixelSize * 2) wrong.push(said(ink) + " has no room")
    }
    for (let i = 0; i < inks.length; i++) for (let j = i + 1; j < inks.length; j++) {
      const a = inks[i], b = inks[j]
      const level = a.y + a.height > b.y + 2 && b.y + b.height > a.y + 2
      if (level && a.x + a.width > b.x + 1 && b.x + b.width > a.x + 1) wrong.push(said(a) + " lies over " + said(b))
      const words = [a, b].every(ink => /[A-Za-z0-9]/.test(ink.text.text)) && a.text.font.pixelSize === b.text.font.pixelSize
      if (level && words && Math.abs(a.foot - b.foot) > 0.5) wrong.push(said(a) + " does not stand on one line with " + said(b))
    }
    check(name + ": " + inks.length + " texts, none cut, lost, over another or off its line", wrong, [])
  }

  // ------------------------------------------------------------- one by one

  property int at: -1
  property int round: 0
  property var panel: null
  property var drive: null
  // Goes on to the picture once the keys' checks are done.
  property var shoot: null

  function next() {
    if (panel) {
      panel.close()
      panel.destroy()
      panel = null
      if (menus[at].after) menus[at].after()
    }
    if (++at === menus.length) {
      if (++round === rounds.length) {
        console.log("DONE")
        Qt.quit()
        return
      }
      at = 0
      if (rounds[round].light) Commons.Color.loadColors(light.text())
      Commons.Color.shellValues = Object.assign({}, Commons.Color.shellValues, { "font.base-size": rounds[round].size })
    }
    const menu = menus[at]
    const look = rounds[round]
    const name = menu.name + look.name
    panel = menu.made.createObject(stage)
    if (round === 0 && menu.made !== media) {
      const icon = under(panel, item => item.pressable !== undefined)
      check(name + ": a screen reader says what its place on the bar is, not a picture's character", /^[A-Z][a-z]+/.test(icon.Accessible.name), true)
    }
    panel.open()
    if (menu.before) menu.before(panel)
    const surface = surfaceOf(panel)
    const card = cardIn(surface)
    let high = 0
    const still = () => {
      const was = high
      high = card.height
      return surface.backingWindowVisible && card.opacity === 1 && was === high && high > 0 && (!menu.ready || menu.ready(panel))
    }
    waiter.when(still, name + " opens", () => {
      shoot = () => waiter.stays(() => surface.open, name + " stays open", () => {
        looksRight(name, card)
        card.grabToImage(grabbed => {
          check(name + ": its picture", grabbed.saveToFile(shots + "/" + menu.name + look.file + ".png"), true)
          Qt.callLater(next)
        })
      })
      const drive = round === 0 ? menu.drive : round === 1 ? menu.large : null
      if (!drive || !drive(panel, surface.keys)) shoot()
    })
  }

  Process {
    id: folder
    command: ["mkdir", "-p", test.shots]
    onExited: test.next()
  }

  Component.onCompleted: Qt.callLater(() => { folder.running = true })
}
