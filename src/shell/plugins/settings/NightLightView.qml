import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// The night light's part of the Displays page: its switch, the schedule
// that switches it by itself, and how warm it makes the screen. The
// schedule and the warmth are nova nightlight's, kept in shell.json; the
// shell's night light service follows them, and does the switching. A
// switch by hand holds until the schedule's next turn.
Section {
  id: root

  property var shell: null
  // shell.json's nightlight, as Settings' state has it.
  property var settings: ({})
  // A `nova nightlight` command, which the window runs and then reads the
  // state.
  // <changes>: what it sets, by its path in what this view was given, which
  // Settings shows at once (SettingsState); null for none.
  signal command(var argv, var changes)

  readonly property var service: shell ? shell.serviceFor("nova.nightlight") : null
  readonly property string schedule: settings.schedule === "sunset" || settings.schedule === "hours" ? settings.schedule : "off"
  readonly property int night: {
    var kelvin = Math.round(Number(settings.temperature))
    return kelvin >= 2500 && kelvin <= 5500 ? kelvin : 4000
  }
  readonly property var place: service ? service.place : null
  readonly property var sun: place ? service.sun(Date.now()) : null

  // The bar clock's hours, 24 or 12, which every time of day follows.
  readonly property bool twentyFour: ClockFormat.twentyFourIn(shell ? shell.shellConfig : null)

  function clock(time) {
    return ClockFormat.timeOf(time, twentyFour)
  }

  title: "NIGHT LIGHT"
  visible: service !== null
  // The weather's place may have been set since the shell last looked.
  Component.onCompleted: if (service) service.locate()

  Toggle {
    width: parent.width
    label: "Night Light"
    checked: !!root.service && root.service.enabled
    onClicked: if (root.service) root.service.setNightlight(!root.service.enabled)
  }

  Line {
    label: "Schedule"
    // Sunset to Sunrise: today's, where the weather's place is, or the time
    // zone's city.
    detail: root.schedule !== "sunset" ? ""
      : !root.place ? "No location. Set one in the weather card."
      : !root.sun ? "No sunset or sunrise in " + root.place.name + " today"
      : root.clock(root.sun.set) + " to " + root.clock(root.sun.rise) + " in " + root.place.name
    ButtonGroup {
      options: [{ value: "off", label: "Off" }, { value: "sunset", label: "Sunset to Sunrise" }, { value: "hours", label: "Set Hours" }]
      value: root.schedule
      onChanged: function (value) { if (value !== root.schedule) root.command(["nova-nightlight-schedule", value], { schedule: value }) }
    }
  }

  HoursLine {
    visible: root.schedule === "hours"
    twentyFour: root.twentyFour
    from: root.settings.from || "22:00"
    to: root.settings.to || "07:00"
    onPicked: function (end, time) { root.command(["nova-nightlight-schedule", end, time], null) }
  }

  Line {
    label: "Warmth"
    detail: 5500 - Math.round(warmth.knobAt) * 100 + " K"
    // In steps of 100 K, from 5500 K on the left to 2500 K, the warmest.
    LevelSlider {
      id: warmth
      width: Style.space(220)
      from: 0
      to: 30
      wheelStep: 1
      whole: true
      value: (5500 - root.night) / 100
      onLetGo: at => root.command(["nova-nightlight-warmth", String(5500 - Math.round(at) * 100)], { temperature: 5500 - Math.round(at) * 100 })
    }
  }
}
