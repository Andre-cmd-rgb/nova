import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../audio/menu"
import "Model.js" as Model
import "../../../Commons/PowerMode.js" as PowerMode

// The battery on the bar: its charge as an icon, and the percentage beside it
// once a right click (or `nova-shell nova.power togglePercentage`) asks for
// it. A click opens the menu: the charge, the time left and the other figures,
// the power modes, and the charge limit. With no battery there is no widget.
Panel {
  id: power
  widgetId: "nova.power"

  visible: present
  implicitWidth: present ? button.implicitWidth : 0
  implicitHeight: present ? button.implicitHeight : 0

  // ------------------------------------------------------------- the battery

  // UPower's, and the charge as every widget shows it, 0 to 1; a test gives
  // its own. Draining with a charger in, one too weak, is on battery here.
  property var device: UPower.displayDevice
  property bool onBattery: Commons.Charge.draining || UPower.onBattery
  property real level: Commons.Charge.level

  readonly property bool present: !!(device && device.isPresent)
  readonly property string upowerState: !device ? "" : device.state === UPowerDeviceState.Charging ? "charging"
    : device.state === UPowerDeviceState.FullyCharged ? "full" : device.state === UPowerDeviceState.PendingCharge ? "pending" : ""
  readonly property string flow: Model.flow(device, onBattery, upowerState, level, Commons.Charge.limited)
  readonly property string glyph: Model.icon(flow, level)
  readonly property string percent: Math.round(level * 100) + "%"

  readonly property bool percentShown: setting("showPercentage") === true
  // The percentage widens the button past an icon's slot, so the open-menu
  // mark takes the width painted rather than a share of the slot.
  readonly property real markLength: percentShown ? button.inkWidth : 0

  function togglePercentage() {
    const entry = Object.assign({}, settings, { showPercentage: !percentShown })
    settings = entry
    bar?.shell?.updateEntryInline(widgetId, entry)
  }

  // ------------------------------------------- the figures, modes and limit

  // What nova-battery-info printed last, by field: its time left is from
  // Nova's own record of this battery, where UPower's jumps about.
  property var facts: ({})
  readonly property var figures: Model.figures(facts, flow, onBattery ? device?.timeToEmpty : device?.timeToFull)
  readonly property var modes: present ? Commons.PowerModes.names : []
  property var limit: null

  ServiceHold {
    service: power.opened ? Commons.PowerModes : null
    holder: power
  }

  function open() {
    if (opened || !present) return
    opened = true
    battery.ask()
    limits.ask()
    Commons.PowerModes.refresh()
    grid.start()
    cursor.start("mode")
  }

  onPresentChanged: if (!present) close()

  // Read again as UPower says something moved, a moment later, once it has
  // landed.
  readonly property string news: device ? [onBattery, device.state, device.percentage, device.changeRate, device.timeToEmpty, device.timeToFull].join() : ""
  onNewsChanged: if (opened) settle.restart()

  Timer {
    id: settle
    interval: 600
    onTriggered: battery.ask()
  }

  // A command whose whole output is its answer; asked while it runs, it runs
  // once more.
  component Reader: Process {
    id: reader
    property bool again: false
    signal answered(string text)
    function ask() {
      if (running) again = true
      else running = true
    }
    stdout: StdioCollector { onStreamFinished: reader.answered(text) }
    onExited: {
      if (!again) return
      again = false
      Qt.callLater(ask)
    }
  }

  // An empty answer, as one can be around plugging in, keeps what is shown.
  Reader {
    id: battery
    command: ["nova-battery-info", "--shell"]
    onAnswered: text => {
      const read = Model.fields(text)
      if (Object.keys(read).length > 0) power.facts = read
    }
  }

  Reader {
    id: limits
    command: ["nova-battery-limit", "--json"]
    onAnswered: text => power.limit = Model.limit(text)
  }

  Process {
    id: limiter
    onRunningChanged: if (!running) limits.ask()
  }

  function flipLimit() {
    if (limit && !limiter.running) limiter.exec(limit.command)
  }

  MenuCursor {
    id: cursor
    stops: [].concat(power.modes.length > 0 ? "mode" : [], power.limit ? "limit" : [])
  }

  // ----------------------------------------------------------------- the bar

  BarIcon {
    id: button
    anchors.fill: parent
    bar: power.bar
    glyph: power.percentShown ? power.percent + " " + power.glyph : power.glyph
    slot: Style.bar.iconSlot * (power.percentShown ? 2 : 1)
    onClicked: which => which === Qt.RightButton ? power.togglePercentage() : power.toggle()
  }

  // ---------------------------------------------------------------- the menu

  component Words: Text {
    textFormat: Text.PlainText
    color: power.ink
    font { family: Style.font.family; pixelSize: Style.font.body }
  }

  QuickMenu {
    id: card
    widget: button
    host: power
    cursor: cursor
    onMoved: dx => { if (cursor.at === "mode") grid.step(dx) }
    onPressed: {
      if (cursor.at === "mode") grid.picked(grid.at)
      else if (cursor.at === "limit") power.flipLimit()
    }

    PanelHeader {
      glyph: power.glyph
      title: "Battery"
      note: Model.line(power.flow)
      ink: power.ink

      end: Words {
        text: power.percent
        font { pixelSize: Style.font.displayLarge; bold: true }
      }
    }

    Column {
      width: parent.width
      spacing: Style.space(8)

      Rectangle {
        id: track
        width: parent.width
        height: Style.space(8)
        radius: height / 2
        color: Util.alpha(power.ink, 0.12)
        Accessible.role: Accessible.ProgressBar
        Accessible.name: "Battery charge, " + power.percent

        Rectangle {
          width: Math.max(height, track.width * power.level)
          height: parent.height
          radius: parent.radius
          color: power.ink
        }
      }

      Item { width: 1; height: Style.space(1) }

      Repeater {
        model: power.figures

        Item {
          required property var modelData
          width: parent.width
          height: amount.implicitHeight

          Words {
            anchors { left: parent.left; right: amount.left; rightMargin: Style.space(8) }
            text: parent.modelData[0]
            elide: Text.ElideRight
            color: Commons.Color.quieter(power.ink, Commons.Color.popups.background, 0.71)
          }

          Words {
            id: amount
            anchors.right: parent.right
            text: parent.modelData[1]
          }
        }
      }
    }

    // None without power-profiles-daemon.
    MenuSection {
      visible: power.modes.length > 0
      title: PowerMode.title(Commons.PowerModes.pluggedIn)

      ChoiceGrid {
        id: grid
        menu: card
        place: "mode"
        choices: power.modes.map(mode => ({ text: PowerMode.name(mode), icon: PowerMode.icon(mode) }))
        chosen: power.modes.indexOf(Commons.PowerModes.active)
        onPicked: index => Commons.PowerModes.set(power.modes[index])
      }
    }

    MenuSection {
      visible: power.limit !== null
      title: "CHARGE LIMIT"

      ChoiceRow {
        menu: card
        place: "limit"
        several: true
        icon: "󱊣"
        text: power.limit ? power.limit.label : ""
        chosen: !!power.limit && power.limit.on
        onClicked: power.flipLimit()
      }
    }
  }
}
