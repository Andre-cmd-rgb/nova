import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat
import "DateTimeModel.js" as Model

// Date & Time: the clock, set over the network or by hand, and the time
// zone, picked or following the weather's place (`nova time`); and the menu
// bar's clock, whose hours every time of day in Nova follows.
Column {
  id: root
  spacing: Style.space(22)

  property var info: ({})
  // `clock`, the bar clock's settings, kept while it is off the bar too; and
  // `bar`, for the widgets it shows.
  property var sections: ({})
  property var run: null
  property Item overlayParent: null
  // The state is older than the clock: Settings reads it again.
  signal finished()

  // The minute shown.
  property date now: wallClock.date
  // `nova time zones --json`.
  property var zones: []
  property bool zonesRead: false

  readonly property var barClock: sections.clock || ({})
  readonly property var widgets: (sections.bar || {}).shown || []
  readonly property bool weatherShown: widgets.indexOf("nova.weather") >= 0
  readonly property bool clockShown: widgets.indexOf("nova.clock") >= 0
  readonly property bool hasClock: barClock.format !== undefined
  readonly property string format: barClock.format || ClockFormat.DEFAULT
  readonly property bool twentyFour: ClockFormat.twentyFourHour(format, barClock.hours)

  function showClock(on) {
    const shown = widgets.filter(id => id !== "nova.clock")
    run(["nova-bar", on ? "put" : "remove", "nova.clock"], { "/bar.shown": on ? shown.concat(["nova.clock"]) : shown })
  }

  function setClock(key, value) {
    run(["nova-bar", "set", "nova.clock", key, String(value)].concat(key === "hours" ? ["--json"] : []), { ["/clock." + key]: value })
  }

  // The hours are kept apart too, for a format that shows none.
  function setHours(twentyFour) {
    setClock("hours", ClockFormat.keptHours(twentyFour))
    const next = ClockFormat.withTwentyFourHour(format, twentyFour)
    if (next !== format) setClock("format", next)
    const other = barClock.formatAlt || ""
    if (ClockFormat.hours(other) !== 0) setClock("formatAlt", ClockFormat.withTwentyFourHour(other, twentyFour))
  }

  function setZone(zone) {
    const place = zones.find(one => one.zone === zone) || { city: zone, country: "" }
    run(["nova-time", "zone", zone], { zone: zone, city: place.city, country: place.country, automaticZone: false })
  }

  SystemClock {
    id: wallClock
    precision: SystemClock.Minutes
  }

  // The clock was set or the zone changed, here or by something else: the
  // minute shown is no longer the one.
  Connections {
    target: Wake
    function onWoke() {
      wallClock.enabled = false
      wallClock.enabled = true
      root.finished()
    }
  }

  // A time server's first answer comes without a word; it is looked for less
  // and less often.
  Timer {
    id: waiting
    interval: 2000
    repeat: true
    running: root.info.ntp === true && root.info.synced === false
    onRunningChanged: if (!running) interval = 2000
    onTriggered: {
      interval = Math.min(60000, interval * 2)
      root.finished()
    }
  }

  Process {
    running: true
    command: ["nova-time", "zones", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.zones = JSON.parse(text)
        } catch (none) {}
        root.zonesRead = true
      }
    }
  }

  Section {
    title: "DATE AND TIME"

    Toggle {
      width: parent.width
      label: "Set time and date automatically"
      detail: Model.networkText(root.info)
      checked: root.info.ntp === true
      enabled: root.info.canNtp !== false
      opacity: enabled ? 1 : 0.5
      onClicked: root.run(["nova-time", "network", checked ? "off" : "on"], { ntp: !checked })
    }

    Line {
      label: "Date and time"
      // Written anew for each state read: a new zone has the same moment.
      detail: root.info ? Model.nowText(root.now, root.twentyFour) : ""
      Button {
        text: "Set…"
        bordered: true
        tabStop: true
        visible: root.info.ntp === false
        onClicked: clockSheet.open()
      }
    }
  }

  Section {
    title: "TIME ZONE"

    Toggle {
      width: parent.width
      label: "Set time zone automatically"
      detail: Model.automaticZoneText(checked, root.weatherShown)
      checked: root.info.automaticZone === true
      // Without the weather there is no place to follow.
      enabled: checked || root.weatherShown
      opacity: enabled ? 1 : 0.5
      onClicked: root.run(["nova-time", "zone", "automatic", checked ? "off" : "on"], { automaticZone: !checked })
    }

    Line {
      label: "Time zone"
      detail: Model.placeText(root.info)
      Button {
        text: "Change…"
        bordered: true
        tabStop: true
        onClicked: zoneSheet.open(root.info.zone)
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
      onClicked: root.setClock("format", ClockFormat.withDate(root.format, !checked, root.barClock.hours))
    }
  }

  PickSheet {
    id: zoneSheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    title: "Time Zone"
    choices: Model.zoneChoices(root.zones)
    emptyText: root.zonesRead ? "The time zones could not be read." : "Reading the time zones…"
    onPicked: value => root.setZone(value)
  }

  // The clock set by hand, filled in with the minute it opens on.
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
      root.run(["nova-time", "set", day.text.trim(), ClockFormat.written(ClockFormat.typedMinutes(hour.text, root.twentyFour))], null)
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
          Accessible.name: "Date"
          placeholderText: "2026-12-03"
          onAccepted: clockSheet.set()
        }
      }

      Line {
        label: "Time"
        detail: root.twentyFour ? "Hours and minutes" : "Hours, minutes, AM or PM"
        TextField {
          id: hour
          width: Style.space(140)
          Accessible.name: "Time"
          placeholderText: ClockFormat.timeOf(new Date(2026, 11, 3, 22, 40), root.twentyFour)
          onAccepted: clockSheet.set()
        }
      }
    }

    Failure { text: clockSheet.problem }

    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { text: "Cancel"; bordered: true; tabStop: true; onClicked: clockSheet.opened = false }
      Button {
        text: "Set"
        bordered: true
        selected: true
        tabStop: true
        enabled: clockSheet.problem === ""
        opacity: enabled ? 1 : 0.5
        onClicked: clockSheet.set()
      }
    }
  }
}
