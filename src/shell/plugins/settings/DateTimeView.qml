import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat
import "DateTimeModel.js" as Model

// Date & Time's page in Settings: the clock set over the network or by
// hand, the time zone picked from a list or following the weather's place
// (`nova time`), and the menu bar clock's hours and date, which are its
// format in shell.json (`nova bar set nova.clock format`), and its `hours`
// for a format without any: the hours every time of day in Nova follows
// (ClockFormat.js).
//
// The clock's own switch is here as well as in Settings → Menu Bar: with
// it off, the page has nothing else for the clock.
//
// Searched for (menu.jsonc's settings.date-time aliases), beside its name:
// time zone, timezone, clock, 24-hour, 12-hour, network time, ntp.
Column {
  id: root
  spacing: Style.space(22)

  // `nova time --json`, as `nova-settings state` reads it.
  property var time: ({})
  // The bar clock's entry in shell.json, {format, formatAlt, hours}, on the
  // bar or off it: hidden, it keeps the hours every time of day follows,
  // and its switches stay. {} where shell.json has no clock at all.
  property var clock: ({})
  // The widgets the menu bar shows (`nova settings state`'s bar.shown):
  // whether the clock is one, and the weather, whose place the automatic
  // time zone follows, and has none without.
  property var barShown: []
  property bool weatherShown: barShown.indexOf("nova.weather") >= 0
  readonly property bool clockShown: barShown.indexOf("nova.clock") >= 0
  // Where the sheets open: the window.
  property Item overlayParent: null
  // A command, which the window runs and then reads the state. <changes>:
  // what it sets, by its path in the whole state; null for none.
  signal command(var argv, var changes)

  // The minute shown.
  property date now: wallClock.date

  // `nova time zones --json`, read as the page is made.
  property var zones: []
  property bool zonesRead: false

  readonly property bool hasClock: clock.format !== undefined

  // The clock on the menu bar or off it, where it keeps its place and its
  // format for when it is back (`nova bar put|remove`).
  function showClock(on) {
    const shown = barShown.filter(id => id !== "nova.clock")
    command(["nova", "bar", on ? "put" : "remove", "nova.clock"], { "bar.shown": on ? shown.concat(["nova.clock"]) : shown })
  }
  readonly property string format: clock.format || ClockFormat.DEFAULT
  readonly property bool twentyFour: ClockFormat.twentyFourHour(format, clock.hours)

  // The bar clock's hours, its format and its alternate where they show a
  // time of day, on 24 or 12 hours: a command each.
  function setHours(twentyFour) {
    const kept = ClockFormat.keptHours(twentyFour)
    command(["nova", "bar", "set", "nova.clock", "hours", String(kept), "--json"], { "clock.hours": kept })
    const next = ClockFormat.withTwentyFourHour(format, twentyFour)
    if (next !== format) command(["nova", "bar", "set", "nova.clock", "format", next], { "clock.format": next })
    const alternate = clock.formatAlt || ""
    if (ClockFormat.hours(alternate) !== 0) {
      const other = ClockFormat.withTwentyFourHour(alternate, twentyFour)
      command(["nova", "bar", "set", "nova.clock", "formatAlt", other], { "clock.formatAlt": other })
    }
  }

  function setDate(shown) {
    const next = ClockFormat.withDate(format, shown, clock.hours)
    command(["nova", "bar", "set", "nova.clock", "format", next], { "clock.format": next })
  }

  function setZone(zone) {
    const place = zones.filter(z => z.zone === zone)[0] || { city: zone, country: "" }
    command(["nova-time", "zone", zone],
      { "time.zone": zone, "time.city": place.city, "time.country": place.country, "time.automaticZone": false })
  }

  SystemClock {
    id: wallClock
    precision: SystemClock.Minutes
  }

  Process {
    running: true
    command: ["nova-time", "zones", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          root.zones = JSON.parse(text) || []
        } catch (e) {
          root.zones = []
        }
        root.zonesRead = true
      }
    }
    onExited: function (code) { if (code !== 0) root.zonesRead = true }
  }

  Section {
    title: "DATE AND TIME"

    Toggle {
      width: parent.width
      label: "Set time and date automatically"
      detail: Model.networkText(root.time)
      checked: root.time.ntp === true
      enabled: root.time.canNtp !== false
      opacity: enabled ? 1 : 0.4
      onClicked: root.command(["nova-time", "network", checked ? "off" : "on"], { "time.ntp": !checked })
    }

    Line {
      label: "Date and time"
      detail: Model.nowText(root.now, root.twentyFour)
      Button {
        text: "Set…"
        bordered: true
        enabled: root.time.ntp !== true
        opacity: enabled ? 1 : 0.4
        tooltipText: enabled ? "" : "Turn off setting the time automatically first"
        onClicked: clockSheet.open()
      }
    }
  }

  Section {
    title: "TIME ZONE"

    Toggle {
      width: parent.width
      label: "Set time zone automatically"
      detail: Model.automaticZoneText(checked, root.weatherShown, root.time.canAutomaticZone)
      checked: root.time.automaticZone === true
      // Without the weather in the menu bar there is no place to follow,
      // and an account that is not an administrator's may not set the zone
      // with no password asked: it can only be turned off.
      enabled: checked || (root.weatherShown && root.time.canAutomaticZone !== false)
      opacity: enabled ? 1 : 0.4
      onClicked: root.command(["nova-time", "zone", "automatic", checked ? "off" : "on"], { "time.automaticZone": !checked })
    }

    Line {
      label: "Time zone"
      detail: Model.placeText(root.time)
      Button {
        text: "Change…"
        bordered: true
        onClicked: zoneSheet.open(root.time.zone)
      }
    }
  }

  Section {
    title: "MENU BAR CLOCK"

    Toggle {
      width: parent.width
      label: "Show in the menu bar"
      checked: root.clockShown
      onClicked: root.showClock(!checked)
    }

    Toggle {
      width: parent.width
      visible: root.hasClock
      label: "24-hour time"
      checked: root.twentyFour
      onClicked: root.setHours(!checked)
    }

    Toggle {
      width: parent.width
      visible: root.hasClock
      label: "Show the date"
      checked: ClockFormat.showsDate(root.format)
      onClicked: root.setDate(!checked)
    }
  }

  PickSheet {
    id: zoneSheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Time Zone"
    choices: Model.zoneChoices(root.zones)
    emptyText: root.zonesRead ? "Could not read the time zones." : "Reading the time zones…"
    onPicked: value => root.setZone(value)
  }

  // The clock set by hand: a day, as nova time takes it, and a time of day
  // on the bar clock's hours, filled in with the minute it opens on.
  SettingsSheet {
    id: clockSheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100

    readonly property string problem: Model.clockProblem(day.text, hour.text, root.twentyFour)

    function open() {
      day.text = Qt.formatDateTime(root.now, "yyyy-MM-dd")
      hour.text = ClockFormat.timeOf(root.now, root.twentyFour)
      opened = true
      day.forceActiveFocus()
    }

    function set() {
      if (problem !== "") return
      opened = false
      root.command(["nova-time", "set", day.text.trim(), ClockFormat.written(ClockFormat.typedMinutes(hour.text, root.twentyFour))], null)
    }

    onCanceled: opened = false

    Text {
      width: parent.width
      text: "Set Date and Time"
      textFormat: Text.PlainText
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }

    Section {
      width: parent.width

      Line {
        label: "Date"
        detail: "Year, month and day"
        TextField {
          id: day
          width: Style.space(140)
          placeholderText: "2026-12-03"
          onAccepted: clockSheet.set()
        }
      }

      Line {
        label: "Time"
        detail: root.twentyFour ? "Hours and minutes, on a 24-hour clock" : "Hours, minutes and AM or PM"
        TextField {
          id: hour
          width: Style.space(140)
          placeholderText: ClockFormat.timeOf(new Date(2026, 11, 3, 22, 40), root.twentyFour)
          onAccepted: clockSheet.set()
        }
      }
    }

    Caption {
      width: parent.width
      visible: text !== ""
      text: clockSheet.problem
    }

    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: clockSheet.opened = false }
      Button {
        text: "Set"
        bordered: true
        tabStop: true
        enabled: clockSheet.problem === ""
        opacity: enabled ? 1 : 0.4
        onClicked: clockSheet.set()
      }
    }
  }
}
