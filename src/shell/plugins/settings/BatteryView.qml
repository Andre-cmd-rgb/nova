import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ChargeLimitModel.js" as ChargeLimit
import "../../Commons/PowerMode.js" as PowerMode

// Settings' Battery, or Power on a computer without one: how long it lasts,
// the power mode, its health and charge limit, and what the lid and the
// power button do.
Column {
  id: root

  property var info: ({})
  property var run: null
  property var args: ({})
  property var shell: null

  readonly property var limit: info.limit || ({})
  readonly property var cycles: info.cycles || []
  readonly property real empty: Number((info.empty || {}).percent || 0)

  spacing: Style.space(22)

  ServiceHold {
    service: Commons.PowerModes
    holder: root
  }

  BatteryLifeView {
    width: root.width
    visible: root.info.present === true
    shell: root.shell
    range: root.args.range === "week" ? "week" : "today"
    onRangePicked: picked => { range = picked }
  }

  Section {
    title: PowerMode.title(Commons.PowerModes.pluggedIn)
    visible: Commons.PowerModes.names.length > 0
    ButtonGroup {
      options: Commons.PowerModes.names.map(name => ({ value: name, label: PowerMode.name(name) }))
      value: Commons.PowerModes.active
      onChanged: value => Commons.PowerModes.set(value)
    }
    footer: Caption { text: PowerMode.lasts(Commons.PowerModes.pluggedIn) }
  }

  Section {
    title: "HEALTH"
    visible: root.info.present === true
    Line {
      label: "Battery health"
      detail: typeof root.info.health !== "number" ? "Not reported"
        : root.info.health + "% of original capacity" + (root.cycles.length ? ", " + root.cycles.join(" and ") + " cycles" : "")
    }
    Line {
      visible: root.empty > 0
      label: "Runs out early"
      detail: "This battery runs out at about " + Math.round(root.empty) + "% on its gauge; Nova counts that as empty."
      Button {
        text: "Forget"
        bordered: true
        tabStop: true
        onClicked: root.run(["nova-battery", "forget", "empty"], { "empty.percent": 0, "empty.hibernate": 0 })
      }
    }
  }

  Section {
    title: "CHARGE LIMIT"
    visible: ChargeLimit.shown(root.limit)
    Toggle {
      width: parent.width
      label: "Limit charging"
      checked: root.limit.on === true
      onClicked: root.run(ChargeLimit.switchCommand(root.limit), { "limit.on": !checked })
    }
    Line {
      visible: root.limit.on === true && root.limit.kind === "threshold"
      label: "Stop charging at"
      detail: (slider.visible ? slider.knobAt : root.limit.limit) + "%"
      LevelSlider {
        id: slider
        visible: ChargeLimit.ranged(root.limit)
        width: Style.space(220)
        from: Number(root.limit.lowest || 50)
        to: 100
        wheelStep: 5
        whole: true
        notches: ChargeLimit.notches(root.limit)
        value: Number(root.limit.limit || 80)
        onLetGo: at => root.run(["nova-battery-limit", String(at)], { "limit.limit": at })
      }
    }
  }

  Section {
    title: root.info.lid ? "LID AND POWER BUTTON" : "POWER BUTTON"
    Line {
      visible: root.info.lid === "sleep" || root.info.lid === "lock"
      label: "Closing the lid, plugged in"
      ButtonGroup {
        options: [{ value: "sleep", label: "Sleep" }, { value: "lock", label: "Lock, Keep Running" }]
        value: root.info.lid || ""
        onChanged: value => root.run(["nova-power-lid", value], { lid: value })
      }
    }
    Line {
      label: "Power button"
      ButtonGroup {
        options: [{ value: "menu", label: "Menu" }, { value: "sleep", label: "Sleep" }, { value: "off", label: "Shut Down" }]
        value: root.info.powerButton || "menu"
        onChanged: value => root.run(["nova-power-button", value], { powerButton: value })
      }
    }
    Line {
      visible: (root.info.hibernate || "") !== ""
      label: "Asleep on battery, hibernate after"
      ButtonGroup {
        options: [{ value: "1h", label: "1 Hour" }, { value: "2h", label: "2 Hours" }, { value: "4h", label: "4 Hours" }, { value: "never", label: "Never" }]
        value: root.info.hibernate || ""
        onChanged: value => root.run(["nova-power-hibernate", value], { hibernate: value })
      }
    }
  }
}
