import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// Night light's switch, its schedule and its warmth, which are `nova
// nightlight`'s; the shell's night light service does the switching, and one
// by hand holds until the schedule's next turn.
Section {
  id: root

  readonly property string section: "nightlight"
  property var info: ({})
  property var run: null
  property var shell: null

  readonly property var service: shell ? shell.serviceFor("nova.nightlight") || null : null
  readonly property string schedule: info.schedule === "sunset" || info.schedule === "hours" ? info.schedule : "off"
  readonly property int night: {
    const kelvin = Math.round(Number(info.temperature))
    return kelvin >= 2500 && kelvin <= 5500 ? kelvin : 4000
  }
  readonly property var place: service ? service.place : null
  readonly property var sun: place ? service.sun(Date.now()) : null

  readonly property bool twentyFour: ClockFormat.twentyFourIn(shell ? shell.shellConfig : null)

  function clock(time) {
    return ClockFormat.timeOf(time, twentyFour)
  }

  title: "NIGHT LIGHT"
  visible: service !== null
  // The weather's place may have been set since the shell last looked.
  onServiceChanged: if (service) service.locate()

  Toggle {
    width: parent.width
    label: "Night light"
    checked: root.service !== null && root.service.enabled
    onClicked: root.service.setNightlight(!root.service.enabled)
  }

  ListRow {
    label: "Schedule"
    detail: root.schedule !== "sunset" ? ""
      : !root.place ? "Needs a place. Set your town in the weather on the bar."
      : !root.sun ? "No sunset or sunrise in " + root.place.name + " today"
      : root.clock(root.sun.set) + " to " + root.clock(root.sun.rise) + " in " + root.place.name
    ButtonGroup {
      options: [{ value: "off", label: "Off" }, { value: "sunset", label: "Sunset to sunrise" }, { value: "hours", label: "Set hours" }]
      value: root.schedule
      onChanged: value => { if (value !== root.schedule) root.run(["nova-nightlight-schedule", value], { schedule: value }) }
    }
  }

  HoursLine {
    visible: root.schedule === "hours"
    twentyFour: root.twentyFour
    from: root.info.from || "22:00"
    to: root.info.to || "07:00"
    onPicked: (end, time) => root.run(["nova-nightlight-schedule", end, time], { [end]: time })
  }

  ListRow {
    label: "Warmth"
    detail: 5500 - Math.round(warmth.knobAt) * 100 + " K"
    // From 5500 K on the left to 2500 K, the warmest.
    LevelSlider {
      id: warmth
      width: Style.space(220)
      from: 0
      to: 30
      wheelStep: 1
      whole: true
      value: (5500 - root.night) / 100
      onLetGo: at => root.run(["nova-nightlight-warmth", String(5500 - Math.round(at) * 100)], { temperature: 5500 - Math.round(at) * 100 })
    }
  }
}
