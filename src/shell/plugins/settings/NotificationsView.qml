import QtQuick
import qs.Ui
import "../../Commons/ClockFormat.js" as ClockFormat

// Do Not Disturb: its switch, and when it holds by itself.
// The shell's notifications do the switching, and a switch by hand holds
// until the schedule's next turn.
Section {
  id: root

  property var info: ({})
  property var run: null
  property var shell: null

  readonly property var service: shell ? shell.serviceFor("nova.notifications") : null
  readonly property bool off: shell !== null && !service
  readonly property string schedule: info.schedule === "hours" ? "hours" : "off"

  title: "DO NOT DISTURB"

  ListRow {
    visible: root.off
    label: "Notifications are switched off"
    Button {
      text: "Turn On"
      bordered: true
      tabStop: true
      onClicked: root.run(["nova-shell", "shell", "setPluginEnabled", "nova.notifications", "true"], null)
    }
  }
  Toggle {
    visible: !root.off
    width: parent.width
    label: "Do Not Disturb"
    detail: "Notifications wait in the list. Urgent ones still show."
    checked: !!root.service && root.service.doNotDisturb
    onClicked: if (root.service) root.service.setDoNotDisturb(!root.service.doNotDisturb)
  }

  ListRow {
    visible: !root.off
    label: "Every day"
    ButtonGroup {
      options: [{ value: "off", label: "Off" }, { value: "hours", label: "Set Hours" }]
      value: root.schedule
      onChanged: value => { if (value !== root.schedule) root.run(["nova-notification-schedule", value], { schedule: value }) }
    }
  }

  HoursLine {
    visible: !root.off && root.schedule === "hours"
    twentyFour: ClockFormat.twentyFourIn(root.shell ? root.shell.shellConfig : null)
    from: root.info.from || "22:00"
    to: root.info.to || "07:00"
    onPicked: (end, time) => root.run(["nova-notification-schedule", end, time], { [end]: time })
  }

  Toggle {
    visible: !root.off
    width: parent.width
    label: "While the screen is shared"
    detail: "And while a game, a film or a presentation has all of it"
    checked: root.info.automatic !== false
    onClicked: root.run(["nova-notification-schedule", "automatic", checked ? "off" : "on"], { automatic: !checked })
  }
}
